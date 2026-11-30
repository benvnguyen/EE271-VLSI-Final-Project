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

    // PIPELINING (#26): consecutive runs overlap, so a new run starts every cycle
    // instead of every other cycle, with no idle cycle between instructions.
    // Cut total test cycles from 57,848 to about 28,900. Its three parts are
    // marked PIPELINING 1-3 below and numbered the same way in
    // part3/docs/diagrams/controller-pipeline.svg.
    //
    // Each instruction runs Count + 1 times, and a new run starts every cycle.
    // Every run keeps the Python reference order (READ, then the PEs, then
    // WRITE) by spreading it over a short pipeline:
    //   stage 1 (issue): send the run's READ (or NOP) to the buffer
    //   stage 2:         the PEs take the run, using the data that READ
    //                    returned one cycle later (PE stage A)
    //   stage 3:         the PEs apply it to their registers (PE stage B)
    //   stage 4:         only for WRITE runs, store the PE outputs in MEM2
    // While run k is in stage 2, run k+1 is already reading, so a MAC over N
    // columns takes about N cycles instead of 2N.
    //
    // The buffer has one instruction port, so a stage-4 WRITE takes it and
    // stage 1 waits that cycle (once per row group). The next instruction is
    // fetched on the last run's cycle, so there is no idle cycle between
    // instructions.
    //
    // The testbench ends the run one cycle after the last instruction starts
    // and both valid outputs go low, so a cycle with nothing valid would end
    // it early. Stage 1 therefore always raises buf_inst_valid when it issues
    // (a WRITE run's stage-1 slot is sent as a buffer NOP), and stages 2-4
    // keep a valid high (stage 3 with a buffer NOP) until the pipeline drains.
    instruction_t                               inst_q;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0]      runs_done_q;
    logic [`BUF_MEMA_OFFSET_BITWIDTH-1:0]       mema_offset_q;
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0]       memb_offset_q;

    // Stage 2: the run the PEs take this cycle
    logic      s2_valid, s2_is_write;
    pe_inst_t  s2_pe_inst;
    buf_inst_t s2_write_inst;

    // Stage 3: the run the PEs apply this cycle
    logic      s3_valid, s3_is_write;
    buf_inst_t s3_write_inst;

    // Stage 4: a WRITE waiting for the buffer port
    logic      s4_valid;
    buf_inst_t s4_write_inst;

    logic is_write, last_run, can_issue;
    assign is_write  = (inst_q.buf_instruction.opcode == `BUF_WRITE);
    assign last_run  = (runs_done_q == inst_q.count);
    assign can_issue = (state == EXECUTING) && !s4_valid;

    // The run being issued, with this run's offsets
    buf_inst_t run_inst;
    assign run_inst.opcode      = inst_q.buf_instruction.opcode;
    assign run_inst.mode        = inst_q.buf_instruction.mode;
    assign run_inst.mema_offset = mema_offset_q;
    assign run_inst.memb_offset = memb_offset_q;

    // PIPELINING 3 of 3 (no idle fetch, #26): on the last run's cycle the next
    // instruction loads straight into inst_q (the `else if (inst_valid)` branch
    // of the always_ff below) instead of passing through IDLE.
    // The instruction memory steps to the next instruction on the edge where
    // this is 1, so it is raised exactly on the cycle that instruction is
    // copied into inst_q.
    assign inst_exec_begins = ((state == IDLE) && inst_valid)
                            || (can_issue && last_run && inst_valid);

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            state         <= IDLE;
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
            end
        end else if (can_issue) begin
            if (!last_run) begin
                runs_done_q   <= runs_done_q + 1'b1;
                mema_offset_q <= mema_offset_q + inst_q.mema_inc;
                memb_offset_q <= memb_offset_q + inst_q.memb_inc;
            end else if (inst_valid) begin
                inst_q        <= inst;
                runs_done_q   <= '0;
                mema_offset_q <= inst.buf_instruction.mema_offset;
                memb_offset_q <= inst.buf_instruction.memb_offset;
            end else begin
                state         <= IDLE;
            end
        end
    end

    // PIPELINING 1 of 3 (overlap, #26): the stage registers. Each clock the run
    // stage 1 just issued moves on to the PEs and older runs move one stage
    // further, so run k+1 reads while run k computes: 1 cycle per run, not 2.
    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            s2_valid      <= 1'b0;
            s2_is_write   <= 1'b0;
            s2_pe_inst    <= '0;
            s2_write_inst <= '0;
            s3_valid      <= 1'b0;
            s3_is_write   <= 1'b0;
            s3_write_inst <= '0;
            s4_valid      <= 1'b0;
            s4_write_inst <= '0;
        end else begin
            s2_valid      <= can_issue;
            s2_is_write   <= is_write;
            s2_pe_inst    <= inst_q.pe_instruction;
            s2_write_inst <= run_inst;
            s3_valid      <= s2_valid;
            s3_is_write   <= s2_is_write;
            s3_write_inst <= s2_write_inst;
            s4_valid      <= s3_valid && s3_is_write;
            s4_write_inst <= s3_write_inst;
        end
    end

    assign pe_inst       = s2_pe_inst;
    assign pe_inst_valid = s2_valid;

    // PIPELINING 2 of 3 (one buffer port, #26): a WRITE in the write stage gets
    // the port, and can_issue holds stage 1 back for that cycle. One stall per
    // output row, far cheaper than the cycle saved on every run.
    always_comb begin
        if (s4_valid) begin
            buf_inst       = s4_write_inst;
            buf_inst_valid = 1'b1;
        end else begin
            buf_inst       = run_inst;
            if (is_write || !can_issue) buf_inst.opcode = `BUF_NOP;
            buf_inst_valid = can_issue || s3_valid;
        end
    end

    // END IMPLEMENTATION

endmodule

