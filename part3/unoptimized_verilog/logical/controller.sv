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
    output logic [5:0]   pe_dec,      // stage-A enables, decoded once here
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
    // WRITE) by spreading it over a pipeline:
    //   stage 1 (issue): send the run's READ (or NOP) to the buffer
    //   stage 2:         the PEs take the run, using the data that READ
    //                    returned one cycle later
    //   next PE_LAT stages: the run moves through the PE's pipeline; its
    //                    registers show the result after the last of these
    //   write stage:     only for WRITE runs, store the PE outputs in MEM2
    // While run k is inside the PEs, later runs are already reading, so a MAC
    // over N columns takes about N cycles instead of 2N.
    //
    // The buffer has one instruction port, so a WRITE in the write stage
    // takes it and stage 1 waits that cycle (once per row group). The next
    // instruction is fetched on the last run's cycle, so there is no idle
    // cycle between instructions.
    //
    // The testbench ends the run one cycle after the last instruction starts
    // and both valid outputs go low, so a cycle with nothing valid would end
    // it early. Stage 1 always raises buf_inst_valid when it issues (a WRITE
    // run's stage-1 slot is sent as a buffer NOP), and the later stages keep a
    // valid high (a buffer NOP while the PEs drain) until the pipeline is empty.

    // Cycles between the PEs taking an instruction and their registers
    // showing its result; must match processing_element.sv.
    localparam int PE_LAT = 4;

    instruction_t                               inst_q;
    logic [`CONTROLLER_COUNT_BITWIDTH-1:0]      runs_done_q;
    logic [`BUF_MEMA_OFFSET_BITWIDTH-1:0]       mema_offset_q;
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0]       memb_offset_q;

    // Stage 2: the run the PEs take this cycle
    logic      s2_valid, s2_is_write;
    pe_inst_t  s2_pe_inst;
    logic [5:0] s2_pe_dec;
    buf_inst_t s2_write_inst;

    // The runs inside the PE pipeline (index PE_LAT-1 = result visible next)
    logic      [PE_LAT-1:0] pe_valid, pe_is_write;
    buf_inst_t              pe_write_inst [PE_LAT];

    // Write stage: a WRITE waiting for the buffer port
    logic      wr_valid;
    buf_inst_t wr_inst;

    logic is_write, last_run, can_issue;
    assign is_write  = (inst_q.buf_instruction.opcode == `BUF_WRITE);
    assign last_run  = (runs_done_q == inst_q.count);
    assign can_issue = (state == EXECUTING) && !wr_valid;

    // The PEs' first stage only needs to know "MAC or PASS, and which mode".
    // Decoding that here once and registering it means each PE gets ready
    // enables straight from a flop, instead of every PE decoding the
    // instruction in front of its multiplier (0.5 ns of Run E/F's worst
    // path). Bit order: {MAC INT8, MAC INT16, MAC INT32,
    //                    PASS INT8, PASS INT16, PASS INT32}.
    logic       dec_mac, dec_pass, dec_m8, dec_m16, dec_m32;
    logic [5:0] dec_next;
    assign dec_mac  = (inst_q.pe_instruction.opcode == `PE_MAC_OPCODE)
                   && (inst_q.pe_instruction.value  == `PE_MAC_VALUE);
    assign dec_pass = (inst_q.pe_instruction.opcode == `PE_MAC_OPCODE)
                   && (inst_q.pe_instruction.value  == `PE_PASS_VALUE);
    assign dec_m8   = (inst_q.pe_instruction.mode == `MODE_INT8);
    assign dec_m16  = (inst_q.pe_instruction.mode == `MODE_INT16);
    assign dec_m32  = !dec_m8 && !dec_m16;    // unused encoding 2'd3 acts as INT32
    assign dec_next = {dec_mac  && dec_m8, dec_mac  && dec_m16, dec_mac  && dec_m32,
                       dec_pass && dec_m8, dec_pass && dec_m16, dec_pass && dec_m32};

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
            s2_pe_dec     <= '0;
            s2_write_inst <= '0;
            pe_valid      <= '0;
            pe_is_write   <= '0;
            for (int k = 0; k < PE_LAT; k++) pe_write_inst[k] <= '0;
            wr_valid      <= 1'b0;
            wr_inst       <= '0;
        end else begin
            s2_valid         <= can_issue;
            s2_is_write      <= is_write;
            s2_pe_inst       <= inst_q.pe_instruction;
            s2_pe_dec        <= can_issue ? dec_next : '0;
            s2_write_inst    <= run_inst;
            pe_valid[0]      <= s2_valid;
            pe_is_write[0]   <= s2_is_write;
            pe_write_inst[0] <= s2_write_inst;
            for (int k = 1; k < PE_LAT; k++) begin
                pe_valid[k]      <= pe_valid[k-1];
                pe_is_write[k]   <= pe_is_write[k-1];
                pe_write_inst[k] <= pe_write_inst[k-1];
            end
            wr_valid <= pe_valid[PE_LAT-1] && pe_is_write[PE_LAT-1];
            wr_inst  <= pe_write_inst[PE_LAT-1];
        end
    end

    assign pe_inst       = s2_pe_inst;
    assign pe_inst_valid = s2_valid;
    assign pe_dec        = s2_pe_dec;

    // PIPELINING 2 of 3 (one buffer port, #26): a WRITE in the write stage gets
    // the port, and can_issue holds stage 1 back for that cycle. One stall per
    // output row, far cheaper than the cycle saved on every run.
    always_comb begin
        if (wr_valid) begin
            buf_inst       = wr_inst;
            buf_inst_valid = 1'b1;
        end else begin
            buf_inst       = run_inst;
            if (is_write || !can_issue) buf_inst.opcode = `BUF_NOP;
            buf_inst_valid = can_issue || (|pe_valid);
        end
    end

    // END IMPLEMENTATION

endmodule

