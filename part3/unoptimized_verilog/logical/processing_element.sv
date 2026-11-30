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

    // Each mode keeps its own multiply-add, written as one `acc + a*b`
    // expression per lane at its true width, so synthesis can build each as a
    // single fused tree (fast, so it meets timing without retiming adding
    // registers). Only the active mode's logic is fed real values; the others
    // see zeros and stop switching, which is where most datapath power went.
    //
    // Assumes the default widths (32-bit inputs, 64-bit accumulator, 32-bit
    // output); Part 3 only changes the PE count. Lane i is the i-th lowest
    // slice: INT8 = 4 lanes (8-bit in, 16-bit acc), INT16 = 2 (16 / 32),
    // INT32 = 1 (32 / 64).

    // -------------------------------------------------------------------------
    // Decode (only one is true for a valid instruction)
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

    // POWER SAVING 1 of 2 (operand isolation): each mode's multiply-add sees
    // zeros unless this cycle is a MAC in that mode, so the two idle circuits
    // stop switching. With the rounder isolation below, this cut PE power from
    // 46.77 to 18.84 mW (FoM 4,110 -> 2,528), at the cost of +53% area.
    // -------------------------------------------------------------------------
    // MAC, one fused multiply-add per lane per mode, inputs zeroed when idle
    // -------------------------------------------------------------------------
    logic        mac8_en, mac16_en, mac32_en;
    assign mac8_en  = is_mac && m8;
    assign mac16_en = is_mac && m16;
    assign mac32_en = is_mac && m32;

    logic [31:0] a8,  b8,  a16, b16, a32, b32;
    logic [63:0] acc8, acc16, acc32;
    assign a8    = mac8_en  ? a     : '0;
    assign b8    = mac8_en  ? b     : '0;
    assign acc8  = mac8_en  ? acc_q : '0;
    assign a16   = mac16_en ? a     : '0;
    assign b16   = mac16_en ? b     : '0;
    assign acc16 = mac16_en ? acc_q : '0;
    assign a32   = mac32_en ? a     : '0;
    assign b32   = mac32_en ? b     : '0;
    assign acc32 = mac32_en ? acc_q : '0;

    // Each lane wraps at its own width (MAC does not saturate).
    logic [63:0] mac8_val, mac16_val, mac32_val, mac_val;
    always_comb begin
        for (int i = 0; i < 4; i++) begin
            mac8_val[16*i +: 16] = $signed(acc8[16*i +: 16])
                                 + $signed(a8[8*i +: 8]) * $signed(b8[8*i +: 8]);
        end
        for (int i = 0; i < 2; i++) begin
            mac16_val[32*i +: 32] = $signed(acc16[32*i +: 32])
                                  + $signed(a16[16*i +: 16]) * $signed(b16[16*i +: 16]);
        end
        mac32_val = $signed(acc32) + $signed(a32) * $signed(b32);
    end

    assign mac_val = m8 ? mac8_val : (m16 ? mac16_val : mac32_val);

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
    // OUT: saturate each accumulator lane to the output lane width. A lane
    // fits when every bit from the output's sign bit upward matches;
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
    // RND: divide each accumulator lane by 2^s, round to nearest, ties to even,
    // with rounders at each mode's true lane width. Inputs are zero unless
    // that mode is rounding, so the shifters stay quiet during MAC.
    //
    // Per lane: q = floor(v / 2^s) via arithmetic shift; rem = the low s bits
    // of v. rem above half -> q + 1; exactly half -> round q to even; below
    // -> q. When s >= W, |v / 2^s| <= 1/2 and the only tie (-1/2) rounds to
    // the even value 0, so the result is 0; handling that separately keeps
    // every other intermediate within W bits. (s <= 31, so only the 16-bit
    // lanes can reach it.)
    // -------------------------------------------------------------------------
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

    // POWER SAVING 1 of 2, continued: the rounders see zeros except during an
    // RND in their own mode, so they stay quiet through every MAC.
    logic [63:0] rnd_in8, rnd_in16, rnd_in32, rnd_val;
    logic [4:0]  shift;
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

    // POWER SAVING 2 of 2 (clock gating): these write enables are what
    // CLOCK_GATING=1 in dc_synth.tcl turns into clock-gate cells, so a register
    // gets no clock on cycles it isn't written. Cut power from 18.84 to
    // 15.96 mW and area by 13% (FoM 2,528 -> 1,861); the clock network had
    // been 62% of the counted power.
    // -------------------------------------------------------------------------
    // Registers. Each has its own write enable so clock gating can stop the
    // clock to it whenever it isn't written: the accumulator only on
    // MAC/PASS/RND/CLR, the output register only on OUT/CLR (rare). Both
    // update only on edges where pe_inst_valid is 1; reset clears both.
    // NOP and unused encodings write neither.
    // -------------------------------------------------------------------------
    logic        acc_we, out_we;
    logic [63:0] acc_d;
    logic [31:0] out_d;

    assign acc_we = pe_inst_valid && (is_mac || is_pass || is_rnd || is_clr);
    assign out_we = pe_inst_valid && (is_out || is_clr);

    always_comb begin
        if      (is_mac)  acc_d = mac_val;
        else if (is_pass) acc_d = pass_val;
        else if (is_rnd)  acc_d = rnd_val;
        else              acc_d = '0;           // CLR
        out_d = is_clr ? '0 : out_val;
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            acc_q <= '0;
        end else if (acc_we) begin
            acc_q <= acc_d;
        end
    end

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            out_q <= '0;
        end else if (out_we) begin
            out_q <= out_d;
        end
    end

    // A WRITE stores whatever the last OUT (or CLR) left in the output register.
    assign vector_output = out_q;

    // END IMPLEMENTATION

endmodule
