`include "defines.sv"

// First half of a processing element: the operand pipeline.
//
// Produces either the MAC product or the PASS value for the active mode,
// exactly three clock cycles after its inputs (one result per cycle). It is a
// pure feed-forward pipeline with no feedback, which is what lets synthesis
// run full pipeline retiming on it (dc_synth.tcl, RETIME=2): the two middle
// registers (mpipe1_q, mpipe2_q) have no reset or enable and are slid back
// into the multipliers to split them evenly across the three cycles. The
// output register (mult_out_q) stays in place so the PE's apply stage always
// starts from a flop. On the whole chip that retiming can't run, because the
// accumulator's feedback loop makes DC abort pipeline detection.
//
// Lane i is the i-th lowest slice: INT8 = 4 lanes (8-bit in, 16-bit out),
// INT16 = 2 (16 / 32), INT32 = 1 (32 / 64). Each output lane is as wide as the
// matching accumulator lane.
module pe_mult (
    input  wire         clk,
    input  logic [31:0] a,       // vector operand (MEM1 broadcast)
    input  logic [31:0] b,       // matrix operand (this PE's MEM0 slice)
    input  logic [5:0]  dec,     // {MAC INT8, INT16, INT32, PASS INT8, INT16, INT32}
    output logic [63:0] opnd     // product or PASS value, 3 cycles later
);

    logic mac8, mac16, mac32, pass8, pass16, pass32;
    assign {mac8, mac16, mac32, pass8, pass16, pass32} = dec;

    // POWER SAVING 1 of 2 (operand isolation, from #25): each mode's multiplier sees zeros
    // unless this cycle uses that mode, so the idle ones stop switching.
    // One multiplier set per mode at true width, operands zeroed when idle so
    // only the active mode's multiplier switches.
    logic [31:0] a8, b8, a16, b16, a32, b32;
    assign a8  = mac8  ? a : '0;
    assign b8  = mac8  ? b : '0;
    assign a16 = mac16 ? a : '0;
    assign b16 = mac16 ? b : '0;
    assign a32 = mac32 ? a : '0;
    assign b32 = mac32 ? b : '0;

    logic [63:0] prod8, prod16, prod32;
    always_comb begin
        for (int i = 0; i < 4; i++) begin
            prod8[16*i +: 16] = $signed(a8[8*i +: 8]) * $signed(b8[8*i +: 8]);
        end
        for (int i = 0; i < 2; i++) begin
            prod16[32*i +: 32] = $signed(a16[16*i +: 16]) * $signed(b16[16*i +: 16]);
        end
        prod32 = $signed(a32) * $signed(b32);
    end

    // PASS: each input lane of a, sign-extended to its accumulator lane
    logic [63:0] pass_val;
    always_comb begin
        if (pass8)       pass_val = {{8{a[31]}}, a[31:24], {8{a[23]}}, a[23:16],
                                     {8{a[15]}}, a[15:8],  {8{a[7]}},  a[7:0]};
        else if (pass16) pass_val = {{16{a[31]}}, a[31:16], {16{a[15]}}, a[15:0]};
        else if (pass32) pass_val = {{32{a[31]}}, a};
        else             pass_val = '0;
    end

    // Inactive modes' products are exactly zero, so an OR selects the live one.
    logic [63:0] opnd_d;
    assign opnd_d = pass_val | prod8 | prod16 | prod32;

    logic [63:0] mpipe1_q, mpipe2_q, mult_out_q;
    always_ff @(posedge clk) begin
        mpipe1_q   <= opnd_d;
        mpipe2_q   <= mpipe1_q;
        mult_out_q <= mpipe2_q;
    end
    assign opnd = mult_out_q;

endmodule
