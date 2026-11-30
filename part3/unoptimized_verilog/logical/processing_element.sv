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
    logic is_rnd, is_mac, is_pass, is_out, is_clr, m8, m16, m32;
    assign is_rnd  = (inst_q.opcode == `PE_RND_OPCODE);
    assign is_mac  = (inst_q.opcode == `PE_MAC_OPCODE) && (inst_q.value == `PE_MAC_VALUE);
    assign is_pass = (inst_q.opcode == `PE_MAC_OPCODE) && (inst_q.value == `PE_PASS_VALUE);
    assign is_out  = (inst_q.opcode == `PE_MAC_OPCODE) && (inst_q.value == `PE_OUT_VALUE);
    assign is_clr  = (inst_q.opcode == `PE_MAC_OPCODE) && (inst_q.value == `PE_CLR_VALUE);
    assign m8      = (inst_q.mode == `MODE_INT8);
    assign m16     = (inst_q.mode == `MODE_INT16);
    assign m32     = !m8 && !m16;

    logic [63:0] acc_q;
    logic [31:0] out_q;

    // POWER SAVING 1 of 2 (operand isolation, from #25): each mode's adders see zeros
    // unless this cycle is a MAC in that mode, so the idle ones stop switching.
    // MAC: add the registered product to each accumulator lane (each lane
    // wraps at its own width). One adder set per mode, inputs zeroed when idle.
    logic [63:0] acc8, acc16, acc32, op8, op16, op32;
    assign acc8  = (is_mac && m8)  ? acc_q  : '0;
    assign op8   = (is_mac && m8)  ? opnd_q : '0;
    assign acc16 = (is_mac && m16) ? acc_q  : '0;
    assign op16  = (is_mac && m16) ? opnd_q : '0;
    assign acc32 = (is_mac && m32) ? acc_q  : '0;
    assign op32  = (is_mac && m32) ? opnd_q : '0;

    logic [63:0] mac8_val, mac16_val, mac32_val, mac_val;
    always_comb begin
        for (int i = 0; i < 4; i++) mac8_val[16*i +: 16]  = acc8[16*i +: 16]  + op8[16*i +: 16];
        for (int i = 0; i < 2; i++) mac16_val[32*i +: 32] = acc16[32*i +: 32] + op16[32*i +: 32];
        mac32_val = acc32 + op32;
    end
    assign mac_val = m8 ? mac8_val : (m16 ? mac16_val : mac32_val);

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

    // POWER SAVING 1 of 2, continued: the rounders see zeros except during an
    // RND in their own mode, so they stay quiet through every MAC.
    logic [63:0] rnd_in8, rnd_in16, rnd_in32, rnd_val;
    logic [4:0]  shift;
    assign rnd_in8  = (is_rnd && m8)  ? acc_q : '0;
    assign rnd_in16 = (is_rnd && m16) ? acc_q : '0;
    assign rnd_in32 = (is_rnd && m32) ? acc_q : '0;
    assign shift    = inst_q.value[4:0];

    always_comb begin
        if (m8)       rnd_val = {rnd16(rnd_in8[63:48], shift), rnd16(rnd_in8[47:32], shift),
                                 rnd16(rnd_in8[31:16], shift), rnd16(rnd_in8[15:0],  shift)};
        else if (m16) rnd_val = {rnd32(rnd_in16[63:32], shift), rnd32(rnd_in16[31:0], shift)};
        else          rnd_val = rnd64(rnd_in32, shift);
    end

    // POWER SAVING 2 of 2 (clock gating, from #25): these write enables are what
    // CLOCK_GATING=1 in dc_synth.tcl turns into clock-gate cells, so a register
    // gets no clock on cycles it isn't written. In #25 this cut power
    // 18.84 -> 15.96 mW and area by 13% (FoM 2,528 -> 1,861).
    // Accumulator and output registers, each with its own enable so clock
    // gating keeps them off when not written (the output register only
    // changes on OUT/CLR). NOP and unused encodings write neither.
    logic        acc_we, out_we;
    logic [63:0] acc_d;
    logic [31:0] out_d;

    assign acc_we = exec_q && (is_mac || is_pass || is_rnd || is_clr);
    assign out_we = exec_q && (is_out || is_clr);

    always_comb begin
        if      (is_mac)  acc_d = mac_val;
        else if (is_pass) acc_d = opnd_q;
        else if (is_rnd)  acc_d = rnd_val;
        else              acc_d = '0;           // CLR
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
