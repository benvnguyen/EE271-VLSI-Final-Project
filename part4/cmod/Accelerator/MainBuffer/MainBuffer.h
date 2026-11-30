#ifndef __MAIN_BUFFER_H__
#define __MAIN_BUFFER_H__

#pragma once

#include <systemc.h>
#include <nvhls_connections.h>
#include <vector>

#include "../Spec.h"
#include "../InstructionSpec.h"

SC_MODULE(MainBuffer)
{
public:
        
    sc_in<bool> clk;
    sc_in<bool> rst;

    Connections::In<spec::Instruction::MemoryInstruction::Packed_t> buf_inst_in;
    Connections::In<spec::VectorType> output_data_in[spec::N_PE];

    Connections::Out<spec::VectorType> matrix_data_out[spec::N_PE];
    Connections::Out<spec::VectorType> vector_data_out[spec::N_PE];

    Connections::In<spec::VectorType> matrix_mem_write;
    Connections::In<NVUINTW(spec::kMemAddrWidth)> matrix_mem_write_addr;

    Connections::In<spec::VectorType> vector_mem_write;
    Connections::In<NVUINTW(spec::kMemAddrWidth)> vector_mem_write_addr;

    Connections::Out<spec::VectorType> output_mem_read;
    Connections::In<NVUINTW(spec::kMemAddrWidth)> output_mem_read_addr;

    spec::VectorType matrix_mem[spec::kMemDepth];
    spec::VectorType vector_mem[spec::kMemDepth];
    spec::VectorType output_mem[spec::kMemDepth];

    NVUINTW(spec::kMemAddrWidth) addr = 0;
        spec::VectorType data = 0;
    


    SC_HAS_PROCESS(MainBuffer);
    MainBuffer(sc_module_name name)
        : sc_module(name),
          clk("clk"),
          rst("rst")
    {
        for (unsigned i = 0; i < spec::kMemDepth; ++i) {
            matrix_mem[i] = 0;
            vector_mem[i] = 0;
            output_mem[i] = 0;
        }

        SC_THREAD(run);
        sensitive << clk.pos();
        async_reset_signal_is(rst, false);

    }

    // The vector operand every PE gets for a READ, as in Part 2's vector_decoder.
    // INT32: memb_offset is the word address. INT16 and INT8 pack 2 and 4
    // elements per word, so the low 1 or 2 offset bits pick the element and
    // the rest is the word address. The chosen element is copied into every
    // lane, so each PE lane multiplies by the same vector element.
    spec::VectorType decode_vector(
        NVUINTW(spec::Instruction::MemoryInstructionConfiguration::MODE_BITWIDTH) mode,
        NVUINTW(spec::Instruction::MemoryInstructionConfiguration::MEMB_OFFSET_BITWIDTH) offset)
    {
        spec::VectorType out = 0;
        if (mode == 0) {
            spec::VectorType word = vector_mem[offset >> spec::int8_vector_addr_bits];
            NVUINTW(8) elem = nvhls::get_slc<8>(word, 8 * nvhls::get_slc<spec::int8_vector_addr_bits>(offset, 0).to_uint());
            #pragma hls_unroll yes
            for (int i = 0; i < 4; i++) out.set_slc(8 * i, elem);
        } else if (mode == 1) {
            spec::VectorType word = vector_mem[offset >> spec::int16_vector_addr_bits];
            NVUINTW(16) elem = nvhls::get_slc<16>(word, 16 * nvhls::get_slc<spec::int16_vector_addr_bits>(offset, 0).to_uint());
            #pragma hls_unroll yes
            for (int i = 0; i < 2; i++) out.set_slc(16 * i, elem);
        } else {
            out = vector_mem[offset];
        }
        return out;
    }

    void run() {
        buf_inst_in.Reset();
        matrix_mem_write.Reset();
        matrix_mem_write_addr.Reset();
        vector_mem_write.Reset();
        vector_mem_write_addr.Reset();
        output_mem_read_addr.Reset();
        output_mem_read.Reset();
        
        #pragma hls_unroll yes
        for (int i=0; i < spec::N_PE; i++) {
            output_data_in[i].Reset();
            matrix_data_out[i].Reset();
            vector_data_out[i].Reset(); // Reset all vector_data_out ports
        }
        
        wait();


        while(1) {
            wait();
            
            if (matrix_mem_write_addr.PopNB(addr)) {
                if (matrix_mem_write.PopNB(data)) {
                    matrix_mem[addr] = data;
                }
            }

            if (vector_mem_write_addr.PopNB(addr)) {
                if (vector_mem_write.PopNB(data)) {
                    vector_mem[addr] = data;
                }
            }

            if (output_mem_read_addr.PopNB(addr)) {
                output_mem_read.Push(output_mem[addr]);
            }

            
            spec::Instruction::MemoryInstruction::Packed_t inst_packed;
            if (buf_inst_in.PopNB(inst_packed)) {
                spec::Instruction::MemoryInstruction buf_inst(inst_packed);

                //////////////// START IMPLEMENTATION HERE ////////////////
                // TODO: Your code here 
                // Note:
                // 1. You can use spec::NVINTW(width) to define integer with arbitrary bit-width
                // 2. Work through opcodes for READ, WRITE, and NOP as defined in spec::Instruction::MI
                // 3. For one set of matrix_data_out, you will need to access buf_inst.mema_offset() * spec::N_PE + i to get the correct data from matrix_mem
                // 4. For vector_data from vector_mem, one vector_data has to be copied to all vectors in vector_data_out

                // Matrix row k is N_PE consecutive words starting at k * N_PE; PE i gets word i.
                NVUINTW(spec::kMemAddrWidth) row = buf_inst.mema_offset() * spec::N_PE;

                if (buf_inst.opcode() == spec::Instruction::MI::READ) {
                    spec::VectorType vec = decode_vector(buf_inst.mode(), buf_inst.memb_offset());
                    // Matrix then vector for each PE, the order the buffer's unit test pops them.
                    #pragma hls_unroll yes
                    for (int i = 0; i < spec::N_PE; i++) {
                        matrix_data_out[i].Push(matrix_mem[row + i]);
                        vector_data_out[i].Push(vec);
                    }
                } else if (buf_inst.opcode() == spec::Instruction::MI::WRITE) {
                    // Blocks until every PE has sent the result of its last OUT.
                    #pragma hls_unroll yes
                    for (int i = 0; i < spec::N_PE; i++) {
                        output_mem[row + i] = output_data_in[i].Pop();
                    }
                }
                // NOP (and the unused opcode 3) does nothing.

                //////////////// END IMPLEMENTATION HERE ////////////////
            }
        }
    }
};


#endif // __MAIN_BUFFER_H__