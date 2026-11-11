from src.processing_element import ProcessingElement, ProcessingElementConfiguration
from src.instruction import ProcessingElementInstruction, ProcessingElementInstructionConfiguration, MemoryInstructionConfiguration, InstConfig
from src.assembler import Assembler
import sys
from bitstring import Bits


def main():

    # Testing Processing Element
    errors = 0
    errors += test_mac_int32()
    errors += test_pass_int32()
    errors += test_rnd_int32()
    errors += test_clr_int32()
    errors += test_mac_int16()
    errors += test_pass_int16()
    errors += test_rnd_int16()
    errors += test_clr_int16()
    errors += test_mac_int8()
    errors += test_pass_int8()
    errors += test_rnd_int8()
    errors += test_clr_int8()
    errors += test_out_clamp_boundaries_int8()
    errors += test_out_clamp_negative_int32()
    errors += test_out_preserves_accumulation()
    errors += test_only_out_and_clr_change_output()

    # Determining the Status of All Tests
    if errors == 0:
        print("All Tests Passed!")
    else:
        print(f"{errors} Tests Failed!")
    sys.exit(errors)


def test_mac_int32() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs

    a_value = Bits(int=1073741824,length=32)
    b_value = Bits(int=2,length=32)

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT32",
         "OUT INT32",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x7fffffff", length=32):
        print("INT32 MAC Test Passed.")
        return 0
    else:
        print(f"INT32 MAC Test Failed.  Value was {test_pe.get_output()}")
        return 1
    
def test_pass_int32() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits(int=15,length=32)
    b_value = Bits(int=-6,length=32)

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT32",
         "OUT INT32",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x0000000f", length=32):
        print("INT32 PASS Test Passed.")
        return 0
    else:
        print(f"INT32 PASS Test Failed. Value Was {test_pe.get_output()}.")
        return 1
    
def test_rnd_int32() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits(int=15,length=32)
    b_value = Bits(int=-6,length=32)

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT32",
         "RND INT32 2",
         "OUT INT32",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x00000004", length=32):
        print("INT32 RND Test Passed.")
        return 0
    else:
        print(f"INT32 RND Test Failed. Value Was {test_pe.get_output()}.")
        return 1

def test_clr_int32() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits(int=15,length=32)
    b_value = Bits(int=-6,length=32)

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT32",
         "OUT INT32",
         "CLR INT32"
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if (test_pe.get_output() == Bits(uint=0, length=32)) and (test_pe.get_accumulation() == Bits(uint=0, length=64)):
        print("INT32 CLR Test Passed.")
        return 0
    else:
        print(f"INT32 CLR Test Failed.  Value was {test_pe.get_output()}")
        return 1


def test_mac_int16() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs

    a_value = Bits().join([
        Bits(int=-20000,length=16),
        Bits(int=20000,length=16)
    ])
    b_value = Bits().join([
        Bits(int=2,length=16),
        Bits(int=2,length=16)
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT16",
         "OUT INT16",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x80007fff", length=32):
        print("INT16 MAC Test Passed.")
        return 0
    else:
        print(f"INT16 MAC Test Failed.  Value was {test_pe.get_output()}")
        return 1
    
def test_pass_int16() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs

    a_value = Bits().join([
        Bits(int=-15,length=16),
        Bits(int=7,length=16)
    ])
    b_value = Bits().join([
        Bits(int=8,length=16),
        Bits(int=3,length=16)
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT16",
         "OUT INT16",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0xfff10007", length=32):
        print("INT16 PASS Test Passed.")
        return 0
    else:
        print(f"INT16 PASS Test Failed, Value Was {test_pe.get_output()}.")
        return 1
    
def test_rnd_int16() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs

    a_value = Bits().join([
        Bits(hex="ABCD",length=16),
        Bits(hex="EF00",length=16)
    ])
    b_value = Bits().join([
        Bits(int=8,length=16),
        Bits(int=3,length=16)
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT16",
         "RND INT16 8",
         "OUT INT16",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0xffACffEF", length=32):
        print("INT16 RND Test Passed.")
        return 0
    else:
        print(f"INT16 RND Test Failed. Value Was {test_pe.get_output()}.")
        return 1

def test_clr_int16() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs

    a_value = Bits().join([
        Bits(int=-15,length=16),
        Bits(int=7,length=16)
    ])
    b_value = Bits().join([
        Bits(int=8,length=16),
        Bits(int=3,length=16)
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT16",
         "OUT INT16",
         "CLR INT16"
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if (test_pe.get_output() == Bits(uint=0, length=32)) and (test_pe.get_accumulation() == Bits(uint=0, length=64)):
        print("INT16 CLR Test Passed.")
        return 0
    else:
        print(f"INT16 CLR Test Failed.  Value was {test_pe.get_output()}")
        return 1


def test_mac_int8() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits().join([
        Bits(int=100,length=8),
        Bits(int=-100,length=8),
        Bits(int=3,length=8),
        Bits(int=-3,length=8),
    ])
    b_value = Bits().join([
        Bits(int=2,length=8),
        Bits(int=2,length=8),
        Bits(int=-8,length=8),
        Bits(int=-8,length=8),
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT8",
         "OUT INT8",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x7f80e818", length=32):
        print("INT8 MAC Test Passed.")
        return 0
    else:
        print(f"INT8 MAC Test Failed.  Value was {test_pe.get_output()}")
        return 1
    
def test_pass_int8() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits().join([
        Bits(int=5,length=8),
        Bits(int=-5,length=8),
        Bits(int=3,length=8),
        Bits(int=-3,length=8),
    ])
    b_value = Bits().join([
        Bits(int=10,length=8),
        Bits(int=10,length=8),
        Bits(int=-8,length=8),
        Bits(int=-8,length=8),
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT8",
         "OUT INT8",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x05fb03fd", length=32):
        print("INT8 PASS Test Passed.")
        return 0
    else:
        print(f"INT8 PASS Test Failed, Value Was {test_pe.get_output()}.")
        return 1
    
def test_rnd_int8() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits().join([
        Bits(int=5,length=8),
        Bits(int=-5,length=8),
        Bits(int=3,length=8),
        Bits(int=-3,length=8),
    ])
    b_value = Bits().join([
        Bits(int=10,length=8),
        Bits(int=10,length=8),
        Bits(int=-8,length=8),
        Bits(int=-8,length=8),
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "PASS INT8",
         "RND INT8 1",
         "OUT INT8",
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if test_pe.get_output() == Bits(hex="0x02fe02fe", length=32):
        print("INT8 RND Test Passed.")
        return 0
    else:
        print(f"INT8 RND Test Failed, Value Was {test_pe.get_output()}.")
        return 1

def test_clr_int8() -> int:

    # Creating a Test PE Configuration
    pe_test_config = ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    )
    test_pe = ProcessingElement(pe_test_config)

    # Loading the Inputs
    a_value = Bits().join([
        Bits(int=5,length=8),
        Bits(int=-5,length=8),
        Bits(int=3,length=8),
        Bits(int=-3,length=8),
    ])
    b_value = Bits().join([
        Bits(int=10,length=8),
        Bits(int=10,length=8),
        Bits(int=-8,length=8),
        Bits(int=-8,length=8),
    ])

    test_pe.input_a(a_value)
    test_pe.input_b(b_value)

    # Instruction List
    inst_list = [
         "MAC INT8",
         "OUT INT8",
         "CLR INT8"
    ]

    # Assembling Instruction
    insts = [assemble_test_instruction(elem) for elem in inst_list]

    # Executing the Instruction
    for elem in insts:
        test_pe.execute_instruction(elem)

    # Reporting Whether the Test Passed or Failed
    if (test_pe.get_output() == Bits(uint=0, length=32)) and (test_pe.get_accumulation() == Bits(uint=0, length=64)):
        print("INT8 CLR Test Passed.")
        return 0
    else:
        print(f"INT8 CLR Test Failed.  Value was {test_pe.get_output()}")
        return 1


def new_test_pe() -> ProcessingElement:
    return ProcessingElement(ProcessingElementConfiguration(
        INPUT_BITWIDTH=32,
        ACCUMULATION_BITWIDTH=(32*2),
        OUTPUT_BITWIDTH=32
    ))

def pack(values : list[int], width : int) -> Bits:
    return Bits().join([Bits(int=v, length=width) for v in values])

def run(test_pe : ProcessingElement, inst_list : list[str]) -> None:
    for elem in inst_list:
        test_pe.execute_instruction(assemble_test_instruction(elem))

def test_out_clamp_boundaries_int8() -> int:
    # Values right at and one past each INT8 limit, to catch off-by-one clamps
    # Lanes: 128 -> 127, 127 -> 127, -128 -> -128, -129 -> -128
    test_pe = new_test_pe()
    test_pe.input_a(pack([64, 127, -64, -43], 8))
    test_pe.input_b(pack([2, 1, 2, 3], 8))
    run(test_pe, ["MAC INT8", "OUT INT8"])

    expected = pack([127, 127, -128, -128], 8)
    if test_pe.get_output() == expected:
        print("INT8 OUT Clamp Boundaries Test Passed.")
        return 0
    print(f"INT8 OUT Clamp Boundaries Test Failed.  Value was {test_pe.get_output()}, expected {expected}")
    return 1

def test_out_clamp_negative_int32() -> int:
    # The provided INT32 test only overflows upward; -2^31 - 2 must clamp to -2^31
    test_pe = new_test_pe()
    test_pe.input_a(Bits(int=-1073741825, length=32))
    test_pe.input_b(Bits(int=2, length=32))
    run(test_pe, ["MAC INT32", "OUT INT32"])

    expected = Bits(int=-(1 << 31), length=32)
    if test_pe.get_output() == expected:
        print("INT32 OUT Negative Clamp Test Passed.")
        return 0
    print(f"INT32 OUT Negative Clamp Test Failed.  Value was {test_pe.get_output()}, expected {expected}")
    return 1

def test_out_preserves_accumulation() -> int:
    # Clamping only affects the output; the wide accumulator keeps the true sums
    test_pe = new_test_pe()
    test_pe.input_a(pack([100, -100], 16))
    test_pe.input_b(pack([400, 400], 16))
    run(test_pe, ["MAC INT16"])
    acc_before = test_pe.get_accumulation()
    run(test_pe, ["OUT INT16"])

    if (test_pe.get_accumulation() == acc_before
            and test_pe.get_accumulation() == pack([40000, -40000], 32)
            and test_pe.get_output() == pack([32767, -32768], 16)):
        print("OUT Preserves Accumulation Test Passed.")
        return 0
    print(f"OUT Preserves Accumulation Test Failed.  Accumulation was {test_pe.get_accumulation()}, output was {test_pe.get_output()}")
    return 1

def test_only_out_and_clr_change_output() -> int:
    # After OUT, MAC/PASS/RND/NOP must leave the output register alone. The
    # controller relies on this: OUT is followed by a NOP while MEM2 is written.
    test_pe = new_test_pe()
    test_pe.input_a(pack([5, -5, 3, -3], 8))
    test_pe.input_b(pack([10, 10, -8, -8], 8))
    run(test_pe, ["MAC INT8", "OUT INT8"])
    out_after_out = test_pe.get_output()

    errors = 0
    for inst in ["MAC INT8", "PASS INT8", "RND INT8 2", "NOP INT8"]:
        run(test_pe, [inst])
        if test_pe.get_output() != out_after_out:
            print(f"Output Hold Test Failed.  {inst} changed the output to {test_pe.get_output()}")
            errors += 1

    if errors == 0:
        print("Output Hold Test Passed.")
        return 0
    return 1


def assemble_test_instruction(
        test_inst_str : str,
        opcode_bitwidth=2,
        mode_bitwidth=2,
        value_bitwidth=5
    ) -> ProcessingElementInstruction:
        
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
                MODE_BITWIDTH        = mode_bitwidth,
                VALUE_BITWIDTH       = value_bitwidth
            )
        )

        assembler = Assembler(inst_config)
        return assembler.convert_pe_instruction(test_inst_str)

if __name__ == "__main__":
    main()