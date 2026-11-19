`include "defines.sv"

module controller(

    // Clock and Reset
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input  instruction_t inst,
    input  logic         inst_valid,
    output logic         inst_exec_begins,

    // Output Instructions to PEs/Buffer
    output pe_inst_t     pe_inst,
    output logic         pe_inst_valid,
    output buf_inst_t    buf_inst,
    output logic         buf_inst_valid

);

    typedef enum {IDLE, EXECUTING} fsm_t; 
    fsm_t state;

    // START IMPLEMENTATION

    // Each instruction runs Count + 1 times. One run takes two cycles, in the
    // same order as the Python reference:
    //   READ or NOP: BUFFER, then COMPUTE  (the PEs use the data just read)
    //   WRITE:       COMPUTE, then BUFFER  (the buffer stores the new output)
    // After the last run, the memory offsets have stepped by MemA/MemB Inc
    // once per run, and the controller returns to IDLE to fetch the next
    // instruction.
    //
    // While executing, every cycle raises pe_inst_valid or buf_inst_valid.
    // The testbench ends the simulation on the first cycle where both are
    // low after the last instruction starts, so a gap would end it early.
    typedef enum logic [1:0] {
        PHASE_BUFFER_BEFORE,
        PHASE_COMPUTE,
        PHASE_BUFFER_AFTER
    } phase_t;

    phase_t                                     phase;
    instruction_t                               inst_q;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0]      runs_done_q;
    logic [`BUF_MEMA_OFFSET_BITWIDTH-1:0]       mema_offset_q;
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0]       memb_offset_q;

    logic is_write, last_phase_of_run, last_run;
    assign is_write          = (inst_q.buf_instruction.opcode == `BUF_WRITE);
    assign last_phase_of_run = is_write ? (phase == PHASE_BUFFER_AFTER) : (phase == PHASE_COMPUTE);
    assign last_run          = (runs_done_q == inst_q.count);

    // The instruction memory moves to the next instruction on the clock edge
    // where this is 1, so it is raised only on the cycle the current one is
    // copied into inst_q.
    assign inst_exec_begins = (state == IDLE) && inst_valid;

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            state         <= IDLE;
            phase         <= PHASE_BUFFER_BEFORE;
            inst_q        <= '0;
            runs_done_q   <= '0;
            mema_offset_q <= '0;
            memb_offset_q <= '0;
        end else if (state == IDLE) begin
            if (inst_valid) begin
                state         <= EXECUTING;
                inst_q        <= inst;
                runs_done_q   <= '0;
                mema_offset_q <= inst.buf_instruction.mema_offset;
                memb_offset_q <= inst.buf_instruction.memb_offset;
                phase         <= (inst.buf_instruction.opcode == `BUF_WRITE) ? PHASE_COMPUTE : PHASE_BUFFER_BEFORE;
            end
        end else begin
            if (!last_phase_of_run) begin
                phase <= (phase == PHASE_BUFFER_BEFORE) ? PHASE_COMPUTE : PHASE_BUFFER_AFTER;
            end else if (last_run) begin
                state <= IDLE;
            end else begin
                runs_done_q   <= runs_done_q + 1'b1;
                mema_offset_q <= mema_offset_q + inst_q.mema_inc;
                memb_offset_q <= memb_offset_q + inst_q.memb_inc;
                phase         <= is_write ? PHASE_COMPUTE : PHASE_BUFFER_BEFORE;
            end
        end
    end

    // The PEs and buffer see the held instruction, with the offsets for the
    // current run.
    assign pe_inst                = inst_q.pe_instruction;
    assign pe_inst_valid          = (state == EXECUTING) && (phase == PHASE_COMPUTE);

    assign buf_inst.opcode        = inst_q.buf_instruction.opcode;
    assign buf_inst.mode          = inst_q.buf_instruction.mode;
    assign buf_inst.mema_offset   = mema_offset_q;
    assign buf_inst.memb_offset   = memb_offset_q;
    assign buf_inst_valid         = (state == EXECUTING) && (phase != PHASE_COMPUTE);

    // END IMPLEMENTATION

endmodule

