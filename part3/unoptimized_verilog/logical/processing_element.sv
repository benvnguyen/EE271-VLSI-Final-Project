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

    // Widths come from defines.sv (default 32-bit inputs, 64-bit accumulator,
    // 32-bit output). MAX_LANES is the most lanes any mode uses (INT8 = 4);
    // lane loops always run that many times so synthesis sees a fixed bound.
    localparam int IW        = `PE_INPUT_BITWIDTH;
    localparam int AW        = `PE_ACCUMULATION_BITWIDTH;
    localparam int OW        = `PE_OUTPUT_BITWIDTH;
    localparam int MAX_LANES = IW / 8;

    localparam logic        [AW-1:0] ONE   = 1;
    localparam logic signed [AW-1:0] ONE_S = 1;


    // The PE's only memory: the running total (acc_q) and the value sent out
    // to MEM2 (out_q). next_state holds what they will become on the next edge.
    typedef struct packed {
        logic [AW-1:0] acc;
        logic [OW-1:0] out;
    } pe_state_t;

    logic [AW-1:0] acc_q;
    logic [OW-1:0] out_q;
    pe_state_t     next_state;


    // Lane helpers. A lane is one w-bit slot of a word; lane 0 is the lowest bits.
    //   sext:  read a lane as a signed number (e.g. 8'hFB -> -5).
    //          Call it as sext(word >> (w*i), w) to read lane i.
    //   place: write a value into lane i, keeping only its low w bits.
    //          Extra high bits are dropped, so an overflowing MAC wraps.
    function automatic logic signed [AW-1:0] sext(input logic [AW-1:0] raw, input int w);
        sext = $signed(raw << (AW - w)) >>> (AW - w);
    endfunction

    function automatic logic [AW-1:0] place(
        input logic [AW-1:0] word,
        input logic [AW-1:0] val,
        input int            w,
        input int            i
    );
        logic [AW-1:0] mask;
        mask  = (w >= AW) ? '1 : ((ONE << w) - ONE);
        place = word | ((val & mask) << (w * i));
    endfunction


    // OUT: cap a lane at the largest/smallest value a w-bit signed number can
    // hold (e.g. 8 bits: -128..127). Too-big totals stick at the edge instead
    // of wrapping around to the wrong sign.
    function automatic logic signed [AW-1:0] clamp_to(input logic signed [AW-1:0] v, input int w);
        logic signed [AW-1:0] hi, lo;
        hi = (ONE_S <<< (w - 1)) - ONE_S;
        lo = -hi - ONE_S;
        if      (v > hi) clamp_to = hi;
        else if (v < lo) clamp_to = lo;
        else             clamp_to = v;
    endfunction


    // RND: divide by 2^s and round to the nearest whole number; an exact .5
    // goes to the even neighbor (2.5 -> 2, -2.5 -> -2). Uses only shifts and
    // masks, no divider:
    //   q = floor(v / 2^s)        (>>> rounds down, even for negatives)
    //   r = low s bits of v       (the remainder, always 0 or more)
    //   r above half -> round up; exactly half -> round to even; below -> keep q
    // s == 0 means divide by 1, so v is returned unchanged.
    function automatic logic signed [AW-1:0] round_shift(
        input logic signed [AW-1:0]             v,
        input logic [`PE_VALUE_BITWIDTH-1:0]    s
    );
        logic signed [AW-1:0] q;
        logic        [AW-1:0] r, mask, half;
        if (s == '0) begin
            round_shift = v;
        end else begin
            q    = v >>> s;
            mask = (ONE << s) - ONE;
            r    = v & mask;
            half = ONE << (s - 1);
            if      (r >  half) q = q + ONE_S;
            else if (r == half) q = q + {{(AW-1){1'b0}}, q[0]};
            round_shift = q;
        end
    endfunction


    // Works out what acc and out SHOULD become for one instruction at lane
    // width w. It only calculates; nothing is stored until the clock edge below.
    //
    // Decoding has two steps:
    //   opcode 1 -> RND (value = how many times to halve)
    //   opcode 0 -> value picks MAC, NOP, OUT, PASS or CLR
    // Each lane i is handled on its own; lanes never mix.
    //   MAC : acc[i] = acc[i] + vector[i] * matrix[i]
    //   PASS: acc[i] = vector[i]          (replaces the total)
    //   OUT : out[i] = capped acc[i]      (acc is left unchanged)
    //   RND : acc[i] = rounded acc[i] / 2^s (out is left unchanged)
    //   CLR : acc = 0 and out = 0
    // NOP and any unused encoding keep both registers as they are.
    function automatic pe_state_t pe_compute(
        input logic [AW-1:0]                    acc,
        input logic [OW-1:0]                    out,
        input logic [AW-1:0]                    a,
        input logic [AW-1:0]                    b,
        input logic [`PE_OPCODE_BITWIDTH-1:0]   opcode,
        input logic [`PE_VALUE_BITWIDTH-1:0]    value,
        input int                               w
    );
        pe_state_t            nxt;
        int                   lanes, acc_w;
        logic signed [AW-1:0] a_l, b_l, acc_l;
        logic        [AW-1:0] word;

        lanes   = IW / w;
        acc_w   = AW / lanes;
        nxt.acc = acc;
        nxt.out = out;

        case (opcode)
            `PE_RND_OPCODE: begin
                word = '0;
                for (int i = 0; i < MAX_LANES; i++) begin
                    if (i < lanes) begin
                        acc_l = sext(acc >> (acc_w * i), acc_w);
                        word  = place(word, round_shift(acc_l, value), acc_w, i);
                    end
                end
                nxt.acc = word;
            end

            `PE_MAC_OPCODE: begin
                case (value)
                    `PE_MAC_VALUE: begin
                        word = '0;
                        for (int i = 0; i < MAX_LANES; i++) begin
                            if (i < lanes) begin
                                a_l   = sext(a   >> (w * i),     w);
                                b_l   = sext(b   >> (w * i),     w);
                                acc_l = sext(acc >> (acc_w * i), acc_w);
                                word  = place(word, acc_l + a_l * b_l, acc_w, i);
                            end
                        end
                        nxt.acc = word;
                    end

                    `PE_PASS_VALUE: begin
                        word = '0;
                        for (int i = 0; i < MAX_LANES; i++) begin
                            if (i < lanes) begin
                                a_l  = sext(a >> (w * i), w);
                                word = place(word, a_l, acc_w, i);
                            end
                        end
                        nxt.acc = word;
                    end

                    `PE_OUT_VALUE: begin
                        word = '0;
                        for (int i = 0; i < MAX_LANES; i++) begin
                            if (i < lanes) begin
                                acc_l = sext(acc >> (acc_w * i), acc_w);
                                word  = place(word, clamp_to(acc_l, w), w, i);
                            end
                        end
                        nxt.out = word[OW-1:0];
                    end

                    `PE_CLR_VALUE: begin
                        nxt.acc = '0;
                        nxt.out = '0;
                    end

                    default: ;
                endcase
            end

            default: ;
        endcase

        pe_compute = nxt;
    endfunction

    // The mode sets the lane width (INT8 = 8, INT16 = 16, INT32 = 32). Each call
    // passes a fixed width, so synthesis turns the lane shifts into plain wires.
    // Mode 2'd3 is unused and is treated as INT32. Inputs are padded to 64 bits
    // with zeros; sext() restores the sign of each lane.
    logic [AW-1:0] a_ext, b_ext;
    assign a_ext = {{(AW-IW){1'b0}}, vector_input};
    assign b_ext = {{(AW-IW){1'b0}}, matrix_input};

    always_comb begin
        case (pe_inst.mode)
            `MODE_INT8:  next_state = pe_compute(acc_q, out_q, a_ext, b_ext, pe_inst.opcode, pe_inst.value, 8);
            `MODE_INT16: next_state = pe_compute(acc_q, out_q, a_ext, b_ext, pe_inst.opcode, pe_inst.value, 16);
            default:     next_state = pe_compute(acc_q, out_q, a_ext, b_ext, pe_inst.opcode, pe_inst.value, 32);
        endcase
    end


    // The registers change only on a clock edge where pe_inst_valid is 1, so
    // each instruction runs exactly once. In the 3-phase plan the controller
    // raises it for one cycle per repeat, after the READ data has arrived.
    // Reset (rst_n low) clears both registers to 0.
    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            acc_q <= '0;
            out_q <= '0;
        end else if (pe_inst_valid) begin
            acc_q <= next_state.acc;
            out_q <= next_state.out;
        end
    end

    // A WRITE stores whatever the last OUT (or CLR) left in the output register.
    assign vector_output = out_q;

    // END IMPLEMENTATION

endmodule
