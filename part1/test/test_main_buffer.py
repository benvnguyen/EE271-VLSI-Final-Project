from src.assembler import Assembler
from src.instruction import MemoryInstruction, InstConfig, MemoryInstructionConfiguration, ProcessingElementInstructionConfiguration
from src.main_buffer import MainBuffer, MainBufferConfiguration
from bitstring import Bits
import sys

def main():

    # Testing Processing Element
    errors = 0
    errors += test_read_int32()
    errors += test_read_int16()
    errors += test_read_int8()
    errors += test_write()
    errors += test_unknown_opcode()
    errors += test_read_every_slot()
    errors += test_nop()

    # Determining the Status of All Tests
    if errors == 0:
        print("All Tests Passed!")
    else:
        print(f"{errors} Tests Failed!")
    sys.exit(errors)

def test_read_int16() -> int:
     
    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)

    # Populating the Memory
    test_main_buffer.set_mem0([(2 * i) for i in range(1024)])
    test_main_buffer.set_mem1([(i) for i in range(1024)])
    correct_mem1_value = Bits().join([
        Bits(int=13, length=16),
        Bits(int=13, length=16),
    ])


    # Instruction List
    inst_list = [
         "READ INT16 130 26",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_main_buffer.execute_instruction(elem)

    # Extracting Results
    read0 = test_main_buffer.read_mem0_output().uint
    read1 = test_main_buffer.read_mem1_output().uint

    # Reporting Whether the Test Passed or Failed
    if (read0 == 260) and (read1 == correct_mem1_value.uint):
        print("READ INT16 Test Passed.")
        return 0
    else:
        print(f"READ INT16 Test Failed, Read Values Were ({read0}/{test_main_buffer.read_mem0_output()}) and ({read1}/{test_main_buffer.read_mem1_output()}).")
        return 1
    
def test_read_int8() -> int:
     
    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)

    # Populating the Memory
    test_main_buffer.set_mem0([(2 * i) for i in range(1024)])
    test_main_buffer.set_mem1([(i) for i in range(1024)])
    correct_mem1_value = Bits().join([
        Bits(int=6, length=8),
        Bits(int=6, length=8),
        Bits(int=6, length=8),
        Bits(int=6, length=8),
    ])


    # Instruction List
    inst_list = [
         "READ INT8 130 24",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_main_buffer.execute_instruction(elem)

    # Extracting Results
    read0 = test_main_buffer.read_mem0_output().uint
    read1 = test_main_buffer.read_mem1_output().uint

    # Reporting Whether the Test Passed or Failed
    if (read0 == 260) and (read1 == correct_mem1_value.uint):
        print("READ INT8 Test Passed.")
        return 0
    else:
        print(f"READ INT8 Test Failed, Read Values Were ({read0}/{test_main_buffer.read_mem0_output()}) and ({read1}/{test_main_buffer.read_mem1_output()}).")
        return 1

def test_read_int32() -> int:
     
    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)

    # Populating the Memory
    test_main_buffer.set_mem0([(2 * i) for i in range(1024)])
    test_main_buffer.set_mem1([(2 * i) for i in range(1024)])

    # Instruction List
    inst_list = [
         "READ INT32 130 26",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_main_buffer.execute_instruction(elem)

    # Extracting Results
    read0 = test_main_buffer.read_mem0_output().uint
    read1 = test_main_buffer.read_mem1_output().uint

    # Reporting Whether the Test Passed or Failed
    if (read0 == 260) and (read1 == 52):
        print("READ INT32 Test Passed.")
        return 0
    else:
        print(f"READ INT32 Test Failed, Read Values Were {read0} and {read1}.")
        return 1
    
def test_write() -> int:
     
    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)

    # Populating the Memory
    test_main_buffer.set_mem0([(2 * i) for i in range(mem_config.MEM0_DEPTH)])
    test_main_buffer.set_mem1([(2 * i) for i in range(mem_config.MEM1_DEPTH)])

    # Instruction List
    inst_list = [
         "WRITE 15",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Setting the Output Register
    test_main_buffer.write_mem2_input(Bits(uint=176,length=mem_config.MEM2_BITWIDTH))

    # Executing the Instruction
    for elem in insts:
        test_main_buffer.execute_instruction(elem)

    mem2 = test_main_buffer.read_mem2()

    # Reporting Whether the Test Passed or Failed
    all_correct = True
    for i in range(1024):
        if i == 15:
            all_correct = all_correct and (mem2[i] == 176)
        else:
            all_correct = all_correct and (mem2[i] == 0)
    if all_correct:
        print("WRITE Test Passed.")
        return 0
    else:
        print(f"WRITE Test Failed.")
        return 1

def test_unknown_opcode() -> int:

    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)

    # The 2-bit opcode field can encode 3, which is not a defined memory instruction
    inst = assemble_test_instruction("NOP")
    inst.set_opcode(3)

    try:
        test_main_buffer.execute_instruction(inst)
    except ValueError:
        print("Unknown Opcode Test Passed.")
        return 0
    print("Unknown Opcode Test Failed, no ValueError raised.")
    return 1

def test_read_every_slot() -> int:
    # The provided READ tests only use slot 0. Store vector element n so that it
    # is found at MemBOffset n, then check every slot in INT16 and INT8.

    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )

    # Distinct values per element, including negatives, so a wrong slot or a
    # sign/endianness mix-up shows up as a mismatch
    def element(n : int) -> int:
        return (n % 50) - 25

    errors = 0
    for mode_str, width in [("INT16", 16), ("INT8", 8)]:
        per_word = 32 // width
        test_main_buffer = MainBuffer(mem_config)
        test_main_buffer.set_mem1_bits([
            # Slot 0 is the least-significant element, so join it last
            Bits().join([
                Bits(int=element(word * per_word + slot), length=width)
                for slot in reversed(range(per_word))
            ])
            for word in range(mem_config.MEM1_DEPTH)
        ])

        for offset in range(24, 24 + 2 * per_word):
            test_main_buffer.execute_instruction(assemble_test_instruction(f"READ {mode_str} 0 {offset}"))
            expected = Bits().join([Bits(int=element(offset), length=width)] * per_word)
            if test_main_buffer.read_mem1_output() != expected:
                print(f"READ {mode_str} slot test failed at MemBOffset {offset}: got {test_main_buffer.read_mem1_output()}, expected {expected}.")
                errors += 1

    if errors == 0:
        print("READ Every Slot Test Passed.")
        return 0
    return 1

def test_nop() -> int:
    # NOP must leave everything alone: both read ports and all of MEM2,
    # even with a pending value on the MEM2 input port

    mem_config = MainBufferConfiguration(
        MEM0_BITWIDTH=256,
        MEM0_DEPTH=1024,
        MEM1_BITWIDTH=32,
        MEM1_DEPTH=1024,
        MEM2_BITWIDTH=256,
        MEM2_DEPTH=1024
    )
    test_main_buffer = MainBuffer(mem_config)
    test_main_buffer.set_mem0([(2 * i) for i in range(mem_config.MEM0_DEPTH)])
    test_main_buffer.set_mem1([(2 * i) for i in range(mem_config.MEM1_DEPTH)])

    # Put known values on the read ports, then queue something to write
    test_main_buffer.execute_instruction(assemble_test_instruction("READ INT32 130 26"))
    mem0_before = test_main_buffer.read_mem0_output()
    mem1_before = test_main_buffer.read_mem1_output()
    mem2_before = list(test_main_buffer.read_mem2_bits())
    test_main_buffer.write_mem2_input(Bits(uint=176, length=mem_config.MEM2_BITWIDTH))

    test_main_buffer.execute_instruction(assemble_test_instruction("NOP"))

    if (test_main_buffer.read_mem0_output() == mem0_before
            and test_main_buffer.read_mem1_output() == mem1_before
            and list(test_main_buffer.read_mem2_bits()) == mem2_before):
        print("NOP Test Passed.")
        return 0
    print("NOP Test Failed, NOP changed a port or MEM2.")
    return 1

def assemble_test_instruction(
        test_inst_str : str,
        opcode_bitwidth      =2,
        mema_offset_bitwidth =10,
        memb_offset_bitwidth =10
    ) -> MemoryInstruction:
        
        # Instruction Configuration
        inst_config = InstConfig(
            COUNT_BITWIDTH     = 10,
            MEMA_INC_BITWIDTH  = 1,
            MEMB_INC_BITWIDTH  = 1,
            MEMORY_INST_CONFIG = MemoryInstructionConfiguration(
                OPCODE_BITWIDTH      = 2,
                MODE_BITWIDTH        = 2,   
                MEMA_OFFSET_BITWIDTH = 10,
                MEMB_OFFSET_BITWIDTH = 10
            ),
            PE_INST_CONFIG     = ProcessingElementInstructionConfiguration(
                OPCODE_BITWIDTH      = opcode_bitwidth,
                MODE_BITWIDTH        = mema_offset_bitwidth,
                VALUE_BITWIDTH       = memb_offset_bitwidth
            )
        )

        assembler = Assembler(inst_config)
        return assembler.convert_mem_instruction(test_inst_str)

if __name__ == "__main__":
    main()