`include "defines.sv"

module buffer (
    // Clock and Reset
    input wire clk,
    input wire rst_n,

    // Input Instruction
    input buf_inst_t    buf_inst,
    input logic         buf_inst_valid,

    // Outputs
    output logic [`MEM0_BITWIDTH-1:0] matrix_data,
    output logic [`MEM1_BITWIDTH-1:0] vector_data,
    input  logic [`MEM2_BITWIDTH-1:0] output_data
);

    // START IMPLEMENTATION

    // The buffer acts only on cycles where buf_inst_valid is 1:
    //   READ : MEM0[mema_offset] -> matrix_data, one lane of MEM1 -> vector_data
    //   WRITE: output_data (all PE outputs) -> MEM2[mema_offset]
    //   NOP  : nothing
    // Reads take one clock edge: the address goes in this cycle and the data
    // appears after the edge. The read memories are enabled only during a
    // READ, so their outputs then hold steady until the next READ, however
    // many cycles the PEs take to use them.
    logic do_read, do_write;
    assign do_read  = buf_inst_valid && (buf_inst.opcode == `BUF_READ);
    assign do_write = buf_inst_valid && (buf_inst.opcode == `BUF_WRITE);

    // Matrix memory: one full row word (every PE's operand) per address.
    array #(
        .DW(`MEM0_BITWIDTH),
        .NW(`MEM0_DEPTH),
        .AW(`MEM0_ADDR_WIDTH)
    ) u_matrix_mem (
        .clk(clk),
        .cen(~do_read),
        .wen('1),
        .gwen('1),
        .a(buf_inst.mema_offset[`MEM0_ADDR_WIDTH-1:0]),
        .d('0),
        .q(matrix_data)
    );

    // Vector memory: each 32-bit word packs 4 INT8, 2 INT16 or 1 INT32
    // values, and memb_offset counts values, not words. vector_decoder (from
    // defines.sv) splits the offset into a word address and a lane, then
    // copies that lane into every slot of vector_data.
    //
    // The lane is picked a cycle after the address is sent, when the word
    // arrives, so the READ's offset and mode are saved for that cycle. Two
    // decoder copies keep the halves apart: one turns this cycle's
    // instruction into an address, the other picks the lane using the saved
    // READ. That stays correct even if the next instruction (with a
    // different mode) shows up while the data is still in use.
    logic [`BUF_MEMB_OFFSET_BITWIDTH-1:0] read_memb_offset_q;
    logic [`BUF_MODE_BITWIDTH-1:0]        read_mode_q;
    logic [`MEM1_ADDR_WIDTH-1:0]          vector_addr;
    logic [`MEM1_BITWIDTH-1:0]            vector_word;

    always_ff @(posedge clk, negedge rst_n) begin
        if (rst_n == '0) begin
            read_memb_offset_q <= '0;
            read_mode_q        <= '0;
        end else if (do_read) begin
            read_memb_offset_q <= buf_inst.memb_offset;
            read_mode_q        <= buf_inst.mode;
        end
    end

    vector_decoder u_vector_addr_decoder (
        .data_from_mem(vector_word),
        .addr_from_controller(buf_inst.memb_offset),
        .addr_from_controller_reg(read_memb_offset_q),
        .mode(buf_inst.mode),
        .data_to_pe(),
        .addr_to_mem(vector_addr)
    );

    vector_decoder u_vector_lane_decoder (
        .data_from_mem(vector_word),
        .addr_from_controller(read_memb_offset_q),
        .addr_from_controller_reg(read_memb_offset_q),
        .mode(read_mode_q),
        .data_to_pe(vector_data),
        .addr_to_mem()
    );

    array #(
        .DW(`MEM1_BITWIDTH),
        .NW(`MEM1_DEPTH),
        .AW(`MEM1_ADDR_WIDTH)
    ) u_vector_mem (
        .clk(clk),
        .cen(~do_read),
        .wen('1),
        .gwen('1),
        .a(vector_addr),
        .d('0),
        .q(vector_word)
    );

    // Output memory: a WRITE stores the PEs' outputs at mema_offset on the
    // clock edge. wen = 0 writes every bit of the word; gwen gates the write.
    logic write_control_n;
    assign write_control_n = ~do_write;

    array #(
        .DW(`MEM2_BITWIDTH),
        .NW(`MEM2_DEPTH),
        .AW(`MEM2_ADDR_WIDTH),
        .INITIALIZE_MEMORY(1)
    ) u_output_mem (
        .clk(clk),
        .cen('0),
        .wen('0),
        .gwen(write_control_n),
        .a(buf_inst.mema_offset[`MEM2_ADDR_WIDTH-1:0]),
        .d(output_data),
        .q()
    );


    // END IMPLEMENTATION


endmodule
