`include "defines.sv"

// First half of a processing element: the operand pipeline.
//
// Produces the MAC product or the PASS value for the active mode exactly five
// cycles after its inputs, one result per cycle. Every mode shares one array
// of sixteen 9x9 signed multipliers, each multiplying one byte of a by one
// byte of b. Registers sit at fixed points so no stage holds a whole wide
// multiplier:
//   S0: operand registers (a, b, decoded mode/op)
//   S1: the sixteen byte-by-byte products p[i][j] = a_byte_i * b_byte_j
//   S2: diagonal sums s[d] = sum of p[i][j] with i + j = d
//   S3a: per-mode partial assembly (each output a sum of at most 3 terms)
//   S3b: the final result (INT32 adds its three partial sums; INT8/INT16
//        results are already complete after S3a)
//
// A byte is treated as signed only when it is the top byte of its lane
// (INT8: every byte; INT16: bytes 1 and 3; INT32: byte 3), and each mode uses
// only the products inside its own lanes (INT8: i == j; INT16: i and j in the
// same half; INT32: all sixteen), so
//   INT8  lane k = s[2k]
//   INT16 lane 0 = s0 + s1<<8 + s2<<16,  lane 1 = s4 + s5<<8 + s6<<16
//   INT32        = sum of s[d] << 8d
// which are the exact lane products. PASS reuses the array as a x 1 (b is
// replaced by 1 in every lane), giving a sign-extended into each lane.
//
// POWER SAVING 1 and 2 of 2 (from #25), carried into the multiplier: the
// per-stage enables are what clock gating turns into gated clocks, and the
// zeroed unused products are the operand isolation.
// Each stage register loads only when that stage holds a MAC or PASS, so
// clock gating keeps the pipeline idle otherwise, and unused products are fed
// zeros so they don't switch.
module pe_mult (
    input  wire         clk,
    input  wire         rst_n,
    input  logic [31:0] a,       // vector operand (MEM1 broadcast)
    input  logic [31:0] b,       // matrix operand (this PE's MEM0 slice)
    input  logic [5:0]  dec,     // {MAC INT8, INT16, INT32, PASS INT8, INT16, INT32}
    output logic [63:0] opnd     // product or PASS value, 5 cycles later
);

    // ---------------------------------------------------------------- S0
    logic        v0, v1, v2, v3;
    logic [31:0] ra, rb;
    logic [5:0]  dec0, dec1, dec2, dec3;

    logic [31:0] b_in;
    always_comb begin
        if      (dec[2]) b_in = 32'h0101_0101;     // PASS INT8:  1 in every byte lane
        else if (dec[1]) b_in = 32'h0001_0001;     // PASS INT16: 1 in every half lane
        else if (dec[0]) b_in = 32'h0000_0001;     // PASS INT32
        else             b_in = b;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            v0 <= 1'b0;
            v1 <= 1'b0;
            v2 <= 1'b0;
            v3 <= 1'b0;
        end else begin
            v0 <= |dec;
            v1 <= v0;
            v2 <= v1;
            v3 <= v2;
        end
    end

    always_ff @(posedge clk) begin
        if (|dec) begin
            ra   <= a;
            rb   <= b_in;
            dec0 <= dec;
        end
    end

    // ---------------------------------------------------------------- S1
    logic m8, m16, m32;
    assign m8  = dec0[5] | dec0[2];
    assign m16 = dec0[4] | dec0[1];
    assign m32 = dec0[3] | dec0[0];

    function automatic logic top_byte(input int i, input logic is8, input logic is16);
        if (is8)       top_byte = 1'b1;
        else if (is16) top_byte = (i % 2) == 1;
        else           top_byte = (i == 3);
    endfunction

    function automatic logic in_lane(input int i, input int j, input logic is8, input logic is16);
        if (is8)       in_lane = (i == j);
        else if (is16) in_lane = (i / 2) == (j / 2);
        else           in_lane = 1'b1;
    endfunction

    logic signed [8:0]  ea [4][4];
    logic signed [8:0]  eb [4][4];
    logic signed [17:0] p_d [4][4];
    logic signed [17:0] p_q [4][4];

    always_comb begin
        for (int i = 0; i < 4; i++) begin
            for (int j = 0; j < 4; j++) begin
                if (in_lane(i, j, m8, m16)) begin
                    ea[i][j] = $signed({top_byte(i, m8, m16) & ra[8*i+7], ra[8*i +: 8]});
                    eb[i][j] = $signed({top_byte(j, m8, m16) & rb[8*j+7], rb[8*j +: 8]});
                end else begin
                    ea[i][j] = 9'sd0;
                    eb[i][j] = 9'sd0;
                end
                p_d[i][j] = ea[i][j] * eb[i][j];
            end
        end
    end

    always_ff @(posedge clk) begin
        if (v0) begin
            for (int i = 0; i < 4; i++)
                for (int j = 0; j < 4; j++)
                    p_q[i][j] <= p_d[i][j];
            dec1 <= dec0;
        end
    end

    // ---------------------------------------------------------------- S2
    logic signed [19:0] s_d [7];
    logic signed [19:0] s_q [7];

    always_comb begin
        for (int d = 0; d < 7; d++) begin
            s_d[d] = '0;
            for (int i = 0; i < 4; i++)
                for (int j = 0; j < 4; j++)
                    if (i + j == d) s_d[d] = s_d[d] + p_q[i][j];
        end
    end

    always_ff @(posedge clk) begin
        if (v1) begin
            for (int d = 0; d < 7; d++) s_q[d] <= s_d[d];
            dec2 <= dec1;
        end
    end

    // ---------------------------------------------------------------- S3a
    // INT8 and INT16 finish here. INT32 = u0 + u1<<24 + s6<<48, where
    // u0 = s0 + s1<<8 + s2<<16 and u1 = s3 + s4<<8 + s5<<16 (both fit in 40
    // signed bits); S3b does that last 3-term add.
    logic r8, r16;
    assign r8  = dec2[5] | dec2[2];
    assign r16 = dec2[4] | dec2[1];

    logic [63:0] sx64 [7];
    logic [31:0] sx32 [7];
    always_comb begin
        for (int d = 0; d < 7; d++) begin
            sx64[d] = {{44{s_q[d][19]}}, s_q[d]};
            sx32[d] = {{12{s_q[d][19]}}, s_q[d]};
        end
    end

    logic [63:0] x_d, x_q;      // INT8/INT16 result, or INT32's u0
    logic [39:0] y_d, y_q;      // INT32's u1
    logic [19:0] z_d, z_q;      // INT32's s6
    always_comb begin
        y_d = '0;
        z_d = '0;
        if (r8) begin
            x_d = {s_q[6][15:0], s_q[4][15:0], s_q[2][15:0], s_q[0][15:0]};
        end else if (r16) begin
            x_d[31:0]  = sx32[0] + (sx32[1] << 8) + (sx32[2] << 16);
            x_d[63:32] = sx32[4] + (sx32[5] << 8) + (sx32[6] << 16);
        end else begin
            x_d = sx64[0] + (sx64[1] << 8) + (sx64[2] << 16);
            y_d = sx64[3][39:0] + (sx64[4][39:0] << 8) + (sx64[5][39:0] << 16);
            z_d = s_q[6];
        end
    end

    always_ff @(posedge clk) begin
        if (v2) begin
            x_q  <= x_d;
            y_q  <= y_d;
            z_q  <= z_d;
            dec3 <= dec2;
        end
    end

    // ---------------------------------------------------------------- S3b
    logic        r32;
    logic [63:0] res_d, res_q;
    assign r32 = dec3[3] | dec3[0];
    always_comb begin
        if (r32) res_d = x_q + ({{24{y_q[39]}}, y_q} << 24) + ({{44{z_q[19]}}, z_q} << 48);
        else     res_d = x_q;
    end

    always_ff @(posedge clk) begin
        if (v3) res_q <= res_d;
    end

    assign opnd = res_q;

endmodule
