#ifndef __PROCESSING_ELEMENT_H__
#define __PROCESSING_ELEMENT_H__

#pragma once

#include <systemc.h>
#include <nvhls_connections.h>
#include <nvhls_int.h>
#include "../Spec.h"
#include "../InstructionSpec.h"

using namespace nvhls;

SC_MODULE(ProcessingElement)
{
    sc_in<bool> clk;
    sc_in<bool> rst;

    Connections::In<spec::Instruction::ProcessingElementInstruction::Packed_t> pe_inst_in;
    Connections::In<spec::VectorType> vector_input;
    Connections::In<spec::VectorType> matrix_input;
    Connections::Out<spec::VectorType> vector_output;

    spec::AccumVectorType accumulation_register;


    SC_HAS_PROCESS(ProcessingElement);
    ProcessingElement(sc_module_name name)
        : sc_module(name),
          clk("clk"),
          rst("rst"),
          pe_inst_in("pe_inst_in"),
          vector_input("vector_input"),
          matrix_input("matrix_input"),
          vector_output("vector_output")

    {
        SC_THREAD(run);
        sensitive << clk.pos();
        async_reset_signal_is(rst, false);
    }

    // One instruction at input lane width W (8, 16 or 32 bits). The 32-bit
    // inputs hold 32/W lanes; the 64-bit accumulator holds the same number of
    // lanes at twice the width, so an INT8 lane accumulates in 16 bits. Lanes
    // never mix, and every lane value is signed.
    //   MAC : acc[i] += vec[i] * mat[i]   (wraps at the accumulator lane width)
    //   PASS: acc[i]  = vec[i]
    //   RND : acc[i]  = acc[i] / 2^value, rounded to nearest, ties to even
    //   OUT : out[i]  = acc[i] clamped to the W-bit signed range (acc unchanged)
    template <int W>
    void step(bool is_rnd, bool is_mac, bool is_pass,
              NVUINTW(spec::Instruction::ProcessingElementInstructionConfiguration::VALUE_BITWIDTH) value,
              spec::VectorType vec, spec::VectorType mat,
              spec::AccumVectorType &acc, spec::VectorType &out)
    {
        const int LANES = spec::PE_INPUT_BITWIDTH / W;
        const int AW = spec::PE_ACCUMULATION_BITWIDTH / LANES;
        spec::AccumVectorType next = acc;

        #pragma hls_unroll yes
        for (int i = 0; i < LANES; i++) {
            NVINTW(W) a = nvhls::get_slc<W>(vec, i * W);
            NVINTW(W) b = nvhls::get_slc<W>(mat, i * W);
            NVINTW(AW) lane = nvhls::get_slc<AW>(acc, i * AW);

            if (is_mac) {
                lane = lane + a * b;
            } else if (is_pass) {
                lane = a;
            } else if (is_rnd && value != 0) {
                // floor(lane / 2^s) plus a round-up decided by the s dropped bits.
                // Done at the full 64-bit width: s can be up to 31, which is past
                // an INT8 lane's 16 bits, and a mask or half built at lane width
                // would overflow (every lane would round up to 1 instead of 0).
                const int WIDE = spec::PE_ACCUMULATION_BITWIDTH;
                NVINTW(WIDE) v = lane;
                NVUINTW(WIDE) mask = (NVUINTW(WIDE)(1) << value) - 1;
                NVUINTW(WIDE) half = NVUINTW(WIDE)(1) << (value - 1);
                NVUINTW(WIDE) rem = NVUINTW(WIDE)(v) & mask;
                NVINTW(WIDE) q = v >> value;
                if (rem > half || (rem == half && q[0] == 1)) q = q + 1;
                lane = q;
            }
            next.set_slc(i * AW, lane);

            const NVINTW(AW) hi = (NVINTW(AW)(1) << (W - 1)) - 1;
            const NVINTW(AW) lo = -hi - 1;
            NVINTW(AW) held = nvhls::get_slc<AW>(acc, i * AW);
            NVINTW(W) clamped = held > hi ? hi : (held < lo ? lo : held);
            out.set_slc(i * W, clamped);
        }
        acc = next;
    }

    void run()
    {
        pe_inst_in.Reset();
        vector_input.Reset();
        matrix_input.Reset();
        vector_output.Reset();

        accumulation_register = 0;

        wait();

        while (1) {
            wait();


            //////////////// START IMPLEMENTATION HERE ////////////////
            // TODO: Your code here 
            // Note:
            // 1. You can use spec::NVINTW(width) to define integer with arbitrary bit-width
            // 2. You can use nvhls::get_slc<width>(var, pos) to get a slice of 'width' bits from 'var' starting at 'pos' bit
            // 3. You can use var.set_slc(pos, value) to set a slice of 'var' starting at 'pos' bit with 'value'
            // 4. Becareful about the Blocking and non blocking behvaiour for all the inputs
            // 5. The martix_input and vector_input are only valid (or Poped from connections channel) for MAC and PASS instructions
            // 6. The vector_output is only valid (or Pushed to connections channel) for OUT instruction
            // 7. Refer to InstructionSpec.h for instruction format and opcode/value definitions
            // 8. work through opcodes for MAC, PASS, OUT, and NOP as defined in spec::Instruction::PEI

            // Blocking pops: the instruction always arrives, and the two operands
            // arrive only with MAC and PASS (the sender pushes them right after).
            spec::Instruction::ProcessingElementInstruction inst(pe_inst_in.Pop());
            NVUINTW(spec::Instruction::ProcessingElementInstructionConfiguration::VALUE_BITWIDTH) value = inst.value();
            bool is_rnd = (inst.opcode() == spec::Instruction::PEI::RND);
            bool is_mac = !is_rnd && value == spec::Instruction::PEI::MAC;
            bool is_pass = !is_rnd && value == spec::Instruction::PEI::PASS;
            bool is_out = !is_rnd && value == spec::Instruction::PEI::OUT;
            bool is_clr = !is_rnd && value == spec::Instruction::PEI::CLR;

            spec::VectorType vec = 0, mat = 0;
            if (is_mac || is_pass) {
                vec = vector_input.Pop();
                mat = matrix_input.Pop();  // PASS sends one too; it goes unused
            }

            // Mode 0 = INT8, 1 = INT16, anything else = INT32 (as in the Verilog PE).
            spec::AccumVectorType next_acc = accumulation_register;
            spec::VectorType out = 0;
            if (inst.mode() == 0) {
                step<8>(is_rnd, is_mac, is_pass, value, vec, mat, next_acc, out);
            } else if (inst.mode() == 1) {
                step<16>(is_rnd, is_mac, is_pass, value, vec, mat, next_acc, out);
            } else {
                step<32>(is_rnd, is_mac, is_pass, value, vec, mat, next_acc, out);
            }

            if (is_clr) next_acc = 0;
            accumulation_register = next_acc;
            if (is_out) vector_output.Push(out);
            // NOP and unused encodings leave the accumulator unchanged.

            //////////////// END IMPLEMENTATION HERE ////////////////
        }
    }
};
#endif // ___PROCESSING_ELEMENT_H__