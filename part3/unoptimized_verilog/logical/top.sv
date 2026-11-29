`include "defines.sv"

module top(

    // Clock and Reset Inputs
    input wire clk,
    input wire rst_n,

    // Controls How Many Instructions Will be Executed
    input logic [`IMEM_ADDR_WIDTH-1:0] instruction_count
);

    // Top Level Signals
    instruction_t inst;
    wire          inst_valid;
    wire          inst_exec_begins;

    instruction_memory u_instruction_memory (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst),
        .inst_valid(inst_valid),
        .advance_pointer(inst_exec_begins),
        .instruction_count(instruction_count)
    );

    // START IMPLEMENTATION

    // The testbenches reach in by name: they load memories through u_buffer
    // and decide the run is over by watching pe_inst_valid and buf_inst_valid,
    // so those names must stay as they are.
    pe_inst_t  pe_inst;
    wire       pe_inst_valid;
    wire [5:0] pe_dec;
    buf_inst_t buf_inst;
    wire       buf_inst_valid;

    wire [`MEM0_BITWIDTH-1:0] matrix_data;
    wire [`MEM1_BITWIDTH-1:0] vector_data;
    wire [`MEM2_BITWIDTH-1:0] output_data;

    controller u_controller (
        .clk(clk),
        .rst_n(rst_n),
        .inst(inst),
        .inst_valid(inst_valid),
        .inst_exec_begins(inst_exec_begins),
        .pe_inst(pe_inst),
        .pe_inst_valid(pe_inst_valid),
        .pe_dec(pe_dec),
        .buf_inst(buf_inst),
        .buf_inst_valid(buf_inst_valid)
    );

    buffer u_buffer (
        .clk(clk),
        .rst_n(rst_n),
        .buf_inst(buf_inst),
        .buf_inst_valid(buf_inst_valid),
        .matrix_data(matrix_data),
        .vector_data(vector_data),
        .output_data(output_data)
    );

    // One PE per 32-bit slice of the matrix row. Every PE gets the same
    // vector value and the same instruction, which is what makes this SIMD.
    // PE i takes slice i counting from the top (most significant) end and
    // writes its output to the matching slice of output_data, the same order
    // the Python reference uses, so PE numbers line up when debugging.
    genvar i;
    generate
        for (i = 0; i < `PE_COUNT; i++) begin : g_pe
            processing_element u_processing_element (
                .clk(clk),
                .rst_n(rst_n),
                .pe_inst(pe_inst),
                .pe_inst_valid(pe_inst_valid),
                .pe_dec(pe_dec),
                .vector_input(vector_data),
                .matrix_input(matrix_data[`MEM0_BITWIDTH - 1 - i*`PE_INPUT_BITWIDTH -: `PE_INPUT_BITWIDTH]),
                .vector_output(output_data[`MEM2_BITWIDTH - 1 - i*`PE_OUTPUT_BITWIDTH -: `PE_OUTPUT_BITWIDTH])
            );
        end
    endgenerate

    // END IMPLEMENTATION


endmodule
