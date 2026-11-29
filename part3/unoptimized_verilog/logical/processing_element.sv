`include "defines.sv"

module processing_element(

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input pe_inst_t     pe_inst,
    input logic         pe_inst_valid,

    // Input Operands
    input logic [`PE_INPUT_BITWIDTH-1:0] vector_input,
    input logic [`PE_INPUT_BITWIDTH-1:0] matrix_input,

    // Output Operand
    output logic [`PE_OUTPUT_BITWIDTH-1:0] vector_output


);

    // START IMPLEMENTATION

    // One shared datapath for all three modes, instead of separate logic per
    // mode. It assumes the default widths (32-bit inputs, 64-bit accumulator,
    // 32-bit output); Part 3 only changes the PE count, not these.
    //
    // Lane i is always the i-th lowest slice: INT8 = 4 lanes (8-bit inputs,
    // 16-bit accumulator lanes), INT16 = 2 lanes (16 / 32), INT32 = 1 lane (32 / 64).

    // -------------------------------------------------------------------------
    // Decode (only one of these is true for a valid instruction)
    // -------------------------------------------------------------------------
    logic is_rnd, is_mac, is_pass, is_out, is_clr;
    assign is_rnd  = (pe_inst.opcode == `PE_RND_OPCODE);
    assign is_mac  = (pe_inst.opcode == `PE_MAC_OPCODE) && (pe_inst.value == `PE_MAC_VALUE);
    assign is_pass = (pe_inst.opcode == `PE_MAC_OPCODE) && (pe_inst.value == `PE_PASS_VALUE);
    assign is_out  = (pe_inst.opcode == `PE_MAC_OPCODE) && (pe_inst.value == `PE_OUT_VALUE);
    assign is_clr  = (pe_inst.opcode == `PE_MAC_OPCODE) && (pe_inst.value == `PE_CLR_VALUE);

    // The unused mode encoding (2'd3) behaves as INT32.
    logic m8, m16, m32;
    assign m8  = (pe_inst.mode == `MODE_INT8);
    assign m16 = (pe_inst.mode == `MODE_INT16);
    assign m32 = !m8 && !m16;

    logic [63:0] acc_q;
    logic [31:0] out_q;

    wire  [31:0] a = vector_input;
    wire  [31:0] b = matrix_input;

    // -------------------------------------------------------------------------
    // MAC: four 17x17 signed multipliers shared by every mode
    //   INT8 : each multiplier does one 8x8 lane (operands sign-extended)
    //   INT16: m0 = high lanes, m3 = low lanes (signed 16x16 each)
    //   INT32: the four 16-bit halves of a 32x32 product, recombined below.
    //          High halves are signed, low halves unsigned, so every operand
    //          needs 17 bits to hold both kinds.
    // Operands are held at zero outside MAC so the multipliers don't toggle
    // (and burn switching power) during PASS/OUT/RND/CLR/NOP.
    // -------------------------------------------------------------------------
    logic signed [16:0] ma0, mb0, ma1, mb1, ma2, mb2, ma3, mb3;
    logic signed [33:0] p0, p1, p2, p3;

    always_comb begin
        {ma0, mb0, ma1, mb1, ma2, mb2, ma3, mb3} = '0;
        if (is_mac) begin
            if (m8) begin
                ma0 = {{9{a[31]}}, a[31:24]};  mb0 = {{9{b[31]}}, b[31:24]};
                ma1 = {{9{a[23]}}, a[23:16]};  mb1 = {{9{b[23]}}, b[23:16]};
                ma2 = {{9{a[15]}}, a[15:8]};   mb2 = {{9{b[15]}}, b[15:8]};
                ma3 = {{9{a[7]}},  a[7:0]};    mb3 = {{9{b[7]}},  b[7:0]};
            end else if (m16) begin
                ma0 = {a[31], a[31:16]};       mb0 = {b[31], b[31:16]};
                ma3 = {a[15], a[15:0]};        mb3 = {b[15], b[15:0]};
            end else begin
                ma0 = {a[31], a[31:16]};       mb0 = {b[31], b[31:16]};   // hi x hi
                ma1 = {a[31], a[31:16]};       mb1 = {1'b0,  b[15:0]};    // hi x lo
                ma2 = {1'b0,  a[15:0]};        mb2 = {b[31], b[31:16]};   // lo x hi
                ma3 = {1'b0,  a[15:0]};        mb3 = {1'b0,  b[15:0]};    // lo x lo
            end
        end
    end

    assign p0 = ma0 * mb0;
    assign p1 = ma1 * mb1;
    assign p2 = ma2 * mb2;
    assign p3 = ma3 * mb3;

    // Place each product in its accumulator lane. INT32 recombines the four
    // partial products: hi*hi * 2^32 + (hi*lo + lo*hi) * 2^16 + lo*lo.
    logic [63:0] prod;
    always_comb begin
        if (m8)       prod = {p0[15:0], p1[15:0], p2[15:0], p3[15:0]};
        else if (m16) prod = {p0[31:0], p3[31:0]};
        else          prod = ({{30{p0[33]}}, p0} << 32)
                           + ({{30{p1[33]}}, p1} << 16)
                           + ({{30{p2[33]}}, p2} << 16)
                           +  {{30{p3[33]}}, p3};
    end

    // One 64-bit adder split into four 16-bit pieces. A carry crosses a piece
    // boundary only when that boundary is inside a lane for the current mode,
    // so each lane wraps on its own (MAC does not saturate).
    logic [16:0] s0, s1, s2, s3;
    logic        c1_in, c2_in, c3_in;
    assign s0    = {1'b0, acc_q[15:0]}  + {1'b0, prod[15:0]};
    assign c1_in = !m8 && s0[16];
    assign s1    = {1'b0, acc_q[31:16]} + {1'b0, prod[31:16]} + c1_in;
    assign c2_in = m32 && s1[16];
    assign s2    = {1'b0, acc_q[47:32]} + {1'b0, prod[47:32]} + c2_in;
    assign c3_in = !m8 && s2[16];
    assign s3    = {1'b0, acc_q[63:48]} + {1'b0, prod[63:48]} + c3_in;

    logic [63:0] mac_val;
    assign mac_val = {s3[15:0], s2[15:0], s1[15:0], s0[15:0]};

    // -------------------------------------------------------------------------
    // PASS: sign-extend each input lane of a (the vector) into its acc lane
    // -------------------------------------------------------------------------
    logic [63:0] pass_val;
    always_comb begin
        if (m8)       pass_val = {{8{a[31]}}, a[31:24], {8{a[23]}}, a[23:16],
                                  {8{a[15]}}, a[15:8],  {8{a[7]}},  a[7:0]};
        else if (m16) pass_val = {{16{a[31]}}, a[31:16], {16{a[15]}}, a[15:0]};
        else          pass_val = {{32{a[31]}}, a};
    end

    // -------------------------------------------------------------------------
    // OUT: saturate each accumulator lane to the output lane width.
    // A lane fits when every bit from the output's sign bit upward matches;
    // otherwise it is pinned to the most negative or most positive value.
    // -------------------------------------------------------------------------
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

    // -------------------------------------------------------------------------
    // RND: divide each accumulator lane by 2^s, round to nearest, ties to even.
    // Each mode gets rounders at its true lane width (16/32/64 bits) rather
    // than 64-bit rounders for every lane. Their inputs are held at zero unless
    // that mode is rounding, so the shifters stay quiet during MAC.
    // -------------------------------------------------------------------------
    //
    // Per lane: q = floor(v / 2^s) via arithmetic shift; rem = the low s bits
    // of v. rem above half -> q + 1; exactly half -> round q to even; below
    // -> q. When s >= W, |v / 2^s| <= 1/2 and the only tie (-1/2) rounds to
    // the even value 0, so the result is 0; handling that separately keeps
    // every other intermediate within W bits. (s <= 31, so only the 16-bit
    // lanes can reach it.)
    function automatic logic [15:0] rnd16(input logic [15:0] v, input logic [4:0] s);
        logic signed [15:0] q;
        logic        [15:0] rem, half;
        q    = $signed(v) >>> s;
        rem  = v & ((16'd1 << s) - 16'd1);
        half = 16'd1 << (s - 5'd1);
        if (s == '0)          rnd16 = v;
        else if (s >= 5'd16)  rnd16 = '0;
        else if (rem > half)  rnd16 = q + 16'd1;
        else if (rem == half) rnd16 = q + {15'd0, q[0]};
        else                  rnd16 = q;
    endfunction

    function automatic logic [31:0] rnd32(input logic [31:0] v, input logic [4:0] s);
        logic signed [31:0] q;
        logic        [31:0] rem, half;
        q    = $signed(v) >>> s;
        rem  = v & ((32'd1 << s) - 32'd1);
        half = 32'd1 << (s - 5'd1);
        if (s == '0)          rnd32 = v;
        else if (rem > half)  rnd32 = q + 32'd1;
        else if (rem == half) rnd32 = q + {31'd0, q[0]};
        else                  rnd32 = q;
    endfunction

    function automatic logic [63:0] rnd64(input logic [63:0] v, input logic [4:0] s);
        logic signed [63:0] q;
        logic        [63:0] rem, half;
        q    = $signed(v) >>> s;
        rem  = v & ((64'd1 << s) - 64'd1);
        half = 64'd1 << (s - 5'd1);
        if (s == '0)          rnd64 = v;
        else if (rem > half)  rnd64 = q + 64'd1;
        else if (rem == half) rnd64 = q + {63'd0, q[0]};
        else                  rnd64 = q;
    endfunction

    logic [63:0] rnd_in8, rnd_in16, rnd_in32;
    logic [4:0]  shift;
    logic [63:0] rnd_val;
    assign rnd_in8  = (is_rnd && m8)  ? acc_q : '0;
    assign rnd_in16 = (is_rnd && m16) ? acc_q : '0;
    assign rnd_in32 = (is_rnd && m32) ? acc_q : '0;
    assign shift    = pe_inst.value[4:0];

    always_comb begin
        if (m8)       rnd_val = {rnd16(rnd_in8[63:48], shift), rnd16(rnd_in8[47:32], shift),
                                 rnd16(rnd_in8[31:16], shift), rnd16(rnd_in8[15:0],  shift)};
        else if (m16) rnd_val = {rnd32(rnd_in16[63:32], shift), rnd32(rnd_in16[31:0], shift)};
        else          rnd_val = rnd64(rnd_in32, shift);
    end

    // -------------------------------------------------------------------------
    // Next state and registers
    // NOP and unused encodings keep both registers. They change only on a
    // clock edge where pe_inst_valid is 1 (once per controller compute cycle);
    // reset clears both.
    // -------------------------------------------------------------------------
    logic [63:0] acc_d;
    logic [31:0] out_d;

    always_comb begin
        acc_d = acc_q;
        out_d = out_q;
        if      (is_mac)  acc_d = mac_val;
        else if (is_pass) acc_d = pass_val;
        else if (is_rnd)  acc_d = rnd_val;
        else if (is_out)  out_d = out_val;
        else if (is_clr) begin
            acc_d = '0;
            out_d = '0;
        end
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            acc_q <= '0;
            out_q <= '0;
        end else if (pe_inst_valid) begin
            acc_q <= acc_d;
            out_q <= out_d;
        end
    end

    // A WRITE stores whatever the last OUT (or CLR) left in the output register.
    assign vector_output = out_q;

    // END IMPLEMENTATION

endmodule
