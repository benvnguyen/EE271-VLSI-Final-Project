`include "defines.sv"

module processing_element(

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,
    input logic [5:0]   pe_dec,      // {MAC 8/16/32, PASS 8/16/32}, from the controller

    // Input Operands
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [`PE_INPUT_BITWIDTH-1:0] matrix_input,

    // Output Operand
    output logic [`PE_OUTPUT_BITWIDTH-1:0] vector_output


);

    // START IMPLEMENTATION

    // Pipelined PE:
    //   stage A (5 cycles, pe_mult): multiply, or prepare the PASS value,
    //            on a shared array of byte multipliers with registers at
    //            fixed points (see pe_mult.sv).
    //   stage B (next cycle): apply the instruction to the accumulator or
    //            output register
    // Instructions still take effect one per cycle and in order, five
    // cycles after the PE receives them; the controller delays WRITE to match
    // (PE_LAT = 5 there).
    //
    // Only the active mode/operation's logic is fed real values (the rest see
    // zeros and stop switching). Assumes the default widths (32-bit inputs,
    // 64-bit accumulator, 32-bit output); Part 3 only changes the PE count.
    // Lane i is the i-th lowest slice: INT8 = 4 lanes (8-bit in, 16-bit acc),
    // INT16 = 2 (16 / 32), INT32 = 1 (32 / 64).

    wire [31:0] a = vector_input;
    wire [31:0] b = matrix_input;

    // =========================================================================
    // Stage A (5 cycles): multiply or prepare the PASS value, in pe_mult
    // =========================================================================
    logic [63:0] opnd_q;
    pe_mult u_mult (
        .clk  (clk),
        .rst_n(rst_n),
        .a   (a),
        .b   (b),
        .dec (pe_dec),
        .opnd(opnd_q)
    );

    // Instruction pipeline, five cycles to match pe_mult (enables let clock
    // gating idle it)
    logic        exec1_q, exec2_q, exec3_q, exec4_q, exec_q;
    pe_inst_t    inst1_q, inst2_q, inst3_q, inst4_q, inst_q;

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            exec1_q <= 1'b0;
            exec2_q <= 1'b0;
            exec3_q <= 1'b0;
            exec4_q <= 1'b0;
            exec_q  <= 1'b0;
        end else begin
            exec1_q <= pe_inst_valid;
            exec2_q <= exec1_q;
            exec3_q <= exec2_q;
            exec4_q <= exec3_q;
            exec_q  <= exec4_q;
        end
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0)        inst1_q <= '0;
        else if (pe_inst_valid) inst1_q <= pe_inst;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0)  inst2_q <= '0;
        else if (exec1_q) inst2_q <= inst1_q;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0)  inst3_q <= '0;
        else if (exec2_q) inst3_q <= inst2_q;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0)  inst4_q <= '0;
        else if (exec3_q) inst4_q <= inst3_q;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0)  inst_q <= '0;
        else if (exec4_q) inst_q <= inst4_q;
    end

    // =========================================================================
    // Stage B
    // =========================================================================
    // The controls are decoded from inst4_q and registered alongside inst_q
    // (same enable), so they always describe the instruction in inst_q while
    // exec_q is set, and the accumulator's cycle starts from ready select
    // lines instead of comparing opcode/value/mode first. Before the first
    // instruction they are 0, which is harmless: nothing is written until
    // exec_q is set.
    logic d_rnd, d_mac, d_pass, d_out, d_clr, d_m8, d_m16, d_m32;
    assign d_rnd  = (inst4_q.opcode == `PE_RND_OPCODE);
    assign d_mac  = (inst4_q.opcode == `PE_MAC_OPCODE) && (inst4_q.value == `PE_MAC_VALUE);
    assign d_pass = (inst4_q.opcode == `PE_MAC_OPCODE) && (inst4_q.value == `PE_PASS_VALUE);
    assign d_out  = (inst4_q.opcode == `PE_MAC_OPCODE) && (inst4_q.value == `PE_OUT_VALUE);
    assign d_clr  = (inst4_q.opcode == `PE_MAC_OPCODE) && (inst4_q.value == `PE_CLR_VALUE);
    assign d_m8   = (inst4_q.mode == `MODE_INT8);
    assign d_m16  = (inst4_q.mode == `MODE_INT16);
    assign d_m32  = !d_m8 && !d_m16;

    logic is_rnd, is_mac, is_pass, is_out, is_clr, m8, m16;
    logic mac8_en, mac16_en, mac32_en, rnd8_en, rnd16_en, rnd32_en;
    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            {is_rnd, is_mac, is_pass, is_out, is_clr, m8, m16}            <= '0;
            {mac8_en, mac16_en, mac32_en, rnd8_en, rnd16_en, rnd32_en}    <= '0;
        end else if (exec4_q) begin
            is_rnd   <= d_rnd;
            is_mac   <= d_mac;
            is_pass  <= d_pass;
            is_out   <= d_out;
            is_clr   <= d_clr;
            m8       <= d_m8;
            m16      <= d_m16;
            mac8_en  <= d_mac && d_m8;
            mac16_en <= d_mac && d_m16;
            mac32_en <= d_mac && d_m32;
            rnd8_en  <= d_rnd && d_m8;
            rnd16_en <= d_rnd && d_m16;
            rnd32_en <= d_rnd && d_m32;
        end
    end

    logic [63:0] acc_q;
    logic [31:0] out_q;

    // MAC: add the registered product to each accumulator lane (each lane
    // wraps at its own width). One adder set per mode, inputs zeroed when idle,
    // so an idle set's sum is 0.
    logic [63:0] acc8, acc16, acc32, op8, op16, op32;
    assign acc8  = mac8_en  ? acc_q  : '0;
    assign op8   = mac8_en  ? opnd_q : '0;
    assign acc16 = mac16_en ? acc_q  : '0;
    assign op16  = mac16_en ? opnd_q : '0;
    assign acc32 = mac32_en ? acc_q  : '0;
    assign op32  = mac32_en ? opnd_q : '0;

    logic [63:0] mac8_val, mac16_val, mac32_val;
    always_comb begin
        for (int i = 0; i < 4; i++) mac8_val[16*i +: 16]  = acc8[16*i +: 16]  + op8[16*i +: 16];
        for (int i = 0; i < 2; i++) mac16_val[32*i +: 32] = acc16[32*i +: 32] + op16[32*i +: 32];
        mac32_val = acc32 + op32;
    end

    // OUT: saturate each accumulator lane to the output lane width. A lane
    // fits when every bit from the output's sign bit upward matches;
    // otherwise it is pinned to the most negative or most positive value.
    function automatic logic [7:0] sat_16_to_8(input logic [15:0] v);
        if (&v[15:7] || ~|v[15:7]) sat_16_to_8 = v[7:0];
        else                       sat_16_to_8 = v[15] ? 8'h80 : 8'h7F;
    endfunction

    function automatic logic [15:0] sat_32_to_16(input logic [31:0] v);
        if (&v[31:15] || ~|v[31:15]) sat_32_to_16 = v[15:0];
        else                         sat_32_to_16 = v[31] ? 16'h8000 : 16'h7FFF;
    endfunction

    function automatic logic [31:0] sat_64_to_32(input logic [63:0] v);
        if (&v[63:31] || ~|v[63:31]) sat_64_to_32 = v[31:0];
        else                         sat_64_to_32 = v[63] ? 32'h8000_0000 : 32'h7FFF_FFFF;
    endfunction

    logic [31:0] out_val;
    always_comb begin
        if (m8)       out_val = {sat_16_to_8(acc_q[63:48]), sat_16_to_8(acc_q[47:32]),
                                 sat_16_to_8(acc_q[31:16]), sat_16_to_8(acc_q[15:0])};
        else if (m16) out_val = {sat_32_to_16(acc_q[63:32]), sat_32_to_16(acc_q[31:0])};
        else          out_val = sat_64_to_32(acc_q);
    end

    // RND: divide each accumulator lane by 2^s, round to nearest, ties to
    // even, with rounders at each mode's true lane width (inputs zeroed unless
    // that mode is rounding).
    // Per lane: q = floor(v / 2^s) via arithmetic shift. The bits shifted out
    // decide the rounding: the guard bit g = v[s-1] (worth exactly half) and
    // the sticky bit = OR of the bits below it. Round up when above half
    // (g and sticky) or at exactly half when q is odd (g, no sticky, q[0]),
    // i.e. q + (g & (sticky | q[0])). This needs no wide comparator, which
    // keeps the rounder short on the accumulator's one-cycle loop.
    // When s >= W, |v / 2^s| <= 1/2 and the only tie (-1/2) rounds to the
    // even value 0, so the result is 0 (only 16-bit lanes reach it).
    function automatic logic [15:0] rnd16(input logic [15:0] v, input logic [4:0] s);
        logic signed [15:0] q;
        logic               g, sticky;
        q      = $signed(v) >>> s;
        g      = 1'b0;
        sticky = 1'b0;
        if (s != '0 && s < 5'd16) begin
            g      = v[s - 5'd1];
            sticky = |(v & ((16'd1 << (s - 5'd1)) - 16'd1));
        end
        if (s == '0)         rnd16 = v;
        else if (s >= 5'd16) rnd16 = '0;
        else                 rnd16 = q + {15'd0, g & (sticky | q[0])};
    endfunction

    function automatic logic [31:0] rnd32(input logic [31:0] v, input logic [4:0] s);
        logic signed [31:0] q;
        logic               g, sticky;
        q      = $signed(v) >>> s;
        g      = 1'b0;
        sticky = 1'b0;
        if (s != '0) begin
            g      = v[s - 5'd1];
            sticky = |(v & ((32'd1 << (s - 5'd1)) - 32'd1));
        end
        if (s == '0) rnd32 = v;
        else         rnd32 = q + {31'd0, g & (sticky | q[0])};
    endfunction

    function automatic logic [63:0] rnd64(input logic [63:0] v, input logic [4:0] s);
        logic signed [63:0] q;
        logic               g, sticky;
        q      = $signed(v) >>> s;
        g      = 1'b0;
        sticky = 1'b0;
        if (s != '0) begin
            g      = v[s - 5'd1];
            sticky = |(v & ((64'd1 << (s - 5'd1)) - 64'd1));
        end
        if (s == '0) rnd64 = v;
        else         rnd64 = q + {63'd0, g & (sticky | q[0])};
    endfunction

    // A rounder fed 0 returns 0 for every shift, so the idle two contribute 0.
    logic [63:0] rnd_in8, rnd_in16, rnd_in32, rnd8_val, rnd16_val, rnd32_val;
    logic [4:0]  shift;
    assign rnd_in8  = rnd8_en  ? acc_q : '0;
    assign rnd_in16 = rnd16_en ? acc_q : '0;
    assign rnd_in32 = rnd32_en ? acc_q : '0;
    assign shift    = inst_q.value[4:0];

    always_comb begin
        rnd8_val  = {rnd16(rnd_in8[63:48], shift), rnd16(rnd_in8[47:32], shift),
                     rnd16(rnd_in8[31:16], shift), rnd16(rnd_in8[15:0],  shift)};
        rnd16_val = {rnd32(rnd_in16[63:32], shift), rnd32(rnd_in16[31:0], shift)};
        rnd32_val = rnd64(rnd_in32, shift);
    end

    // Accumulator and output registers, each with its own enable so clock
    // gating keeps them off when not written (the output register only
    // changes on OUT/CLR). NOP and unused encodings write neither.
    logic        acc_we, out_we;
    logic [63:0] acc_d;
    logic [31:0] out_d;

    assign acc_we = exec_q && (is_mac || is_pass || is_rnd || is_clr);
    assign out_we = exec_q && (is_out || is_clr);

    // Every term not selected by the instruction is 0 (zeroed adder and
    // rounder inputs, gated PASS), so a single OR picks the active one and
    // CLR, which selects none, writes 0.
    always_comb begin
        acc_d = mac8_val | mac16_val | mac32_val
              | (is_pass ? opnd_q : '0)
              | rnd8_val | rnd16_val | rnd32_val;
        out_d = is_clr ? '0 : out_val;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) acc_q <= '0;
        else if (acc_we) acc_q <= acc_d;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) out_q <= '0;
        else if (out_we) out_q <= out_d;
    end

    // A WRITE stores whatever the last OUT (or CLR) left in the output register.
    assign vector_output = out_q;

    // END IMPLEMENTATION

endmodule
