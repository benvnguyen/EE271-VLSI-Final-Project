from src.accelerator import Accelerator
from src.assembler import Assembler
from src.instruction import Mode
from src.compiler import generate_accelerator_and_instruction_configuration, compile_matrix_vector_multiplication, extract_results_from_memory
import numpy as np
from bitstring import Bits
import sys

def main():

    errors = 0
    errors = errors + run_test(768,64,12345,Mode.INT16, 64)
    errors = errors + run_test(768,64,12345,Mode.INT32, 13)
    errors = errors + run_test(64,3,0,Mode.INT8, 9)
    errors = errors + test_single_steps()
    errors = errors + test_independent_increments()

    # Determining the Status of All Tests
    if errors == 0:
        print("All Tests Passed!")
    else:
        print(f"{errors} Tests Failed!")
    sys.exit(errors)

def run_test(
    rows, cols, seed, precision, pe_count
):
    # Configuring
    accel_config, inst_config = generate_accelerator_and_instruction_configuration(
        processing_element_accumulation_bitwidth=64,
        processing_element_count=pe_count,
        controller_counter_bitwidth=16
    )
    assembler = Assembler(inst_config)
    accel = Accelerator(accel_config)

    matrix, vector, gold_result = generate_test_matrix_vector_computation(rows, cols, seed)

    # Compiling Computation
    mem0, mem1, instructions, num_elements = compile_matrix_vector_multiplication(
        matrix, vector, accel_config, precision
    )

    # Loading Data into Accelerator
    accel.set_memory(mem0,mem1)

    # Executing Instructions with the Accelerator
    accel.execute_instructions(assembler.assemble_instructions(instructions))

    # Decoding the Results
    result = extract_results_from_memory(
        accel.get_mem2(), num_elements, accel_config, precision
    )

    if np.all(result == gold_result):
        print(f"(Rows:{rows},Cols:{cols},Prec:{precision},PE Count:{pe_count}) Test Passed!")
        return 0
    else:
        print(f"(Rows:{rows},Cols:{cols},Prec:{precision},PE Count:{pe_count}) Test Failed!")
        return 1


def test_single_steps() -> int:
    # One READ/MAC, one OUT and one WRITE, each run once (Count = 0).
    # Checks the wiring between buffer and PEs: MEM1 is broadcast, PE i gets
    # MEM0 slice i from the MSB end, and outputs land in MEM2 in the same order.
    accel_config, inst_config = generate_accelerator_and_instruction_configuration(
        processing_element_accumulation_bitwidth=64,
        processing_element_count=2,
        controller_counter_bitwidth=10
    )
    assembler = Assembler(inst_config)
    accel = Accelerator(accel_config)

    buffer_config = accel_config.BUFFER_CONFIG
    mem0 = [Bits(int=0, length=buffer_config.MEM0_BITWIDTH) for _ in range(buffer_config.MEM0_DEPTH)]
    mem1 = [Bits(int=0, length=buffer_config.MEM1_BITWIDTH) for _ in range(buffer_config.MEM1_DEPTH)]
    mem0[0] = Bits().join([Bits(int=5, length=32), Bits(int=-7, length=32)])  # PE0 gets 5, PE1 gets -7
    mem1[0] = Bits(int=3, length=32)                                           # every PE gets 3
    accel.set_memory(mem0, mem1)

    # The last field is how many times to run each line (1 = a single step)
    accel.execute_instructions(assembler.assemble_instructions([
        "READ INT32 0 0 | MAC INT32 | 1 0 0",
        "NOP | OUT INT32 | 1 0 0",
        "WRITE 3 | NOP INT32 | 1 0 0",
        # PASS copies input A only, so this catches MEM0/MEM1 wired to the wrong input
        "READ INT32 0 0 | PASS INT32 | 1 0 0",
        "NOP | OUT INT32 | 1 0 0",
        "WRITE 4 | NOP INT32 | 1 0 0",
    ]))

    expected_mac  = Bits().join([Bits(int=15, length=32), Bits(int=-21, length=32)])
    expected_pass = Bits().join([Bits(int=3, length=32), Bits(int=3, length=32)])
    mem2 = accel.get_mem2()
    if mem2[3] == expected_mac and mem2[4] == expected_pass:
        print("Single Step Test Passed!")
        return 0
    print(f"Single Step Test Failed!  MEM2[3] was {mem2[3]} (expected {expected_mac}), MEM2[4] was {mem2[4]} (expected {expected_pass})")
    return 1


def test_independent_increments() -> int:
    # Compiled programs always step MemA and MemB together (increments "1 1" or
    # "0 0"), so a swapped or shared increment would go unnoticed. Here one
    # address walks while the other stays put, from non-zero starting offsets.
    accel_config, inst_config = generate_accelerator_and_instruction_configuration(
        processing_element_accumulation_bitwidth=64,
        processing_element_count=2,
        controller_counter_bitwidth=10
    )
    assembler = Assembler(inst_config)
    accel = Accelerator(accel_config)

    # MEM0[k] gives PE0 k+1 and PE1 -(k+2); MEM1[j] holds j+1. Distinct values,
    # so reading the wrong address changes the sums.
    buffer_config = accel_config.BUFFER_CONFIG
    mem0 = [Bits().join([Bits(int=k + 1, length=32), Bits(int=-(k + 2), length=32)]) for k in range(buffer_config.MEM0_DEPTH)]
    mem1 = [Bits(int=j + 1, length=32) for j in range(buffer_config.MEM1_DEPTH)]
    accel.set_memory(mem0, mem1)

    instructions = assembler.assemble_instructions([
        # MemA walks 0,1,2; MemB stays at 5 (x = 6):
        #   PE0 = 6 * (1 + 2 + 3) = 36,  PE1 = 6 * (-2 - 3 - 4) = -54
        "NOP | CLR INT32 | 1 0 0",
        "READ INT32 0 5 | MAC INT32 | 3 1 0",
        "NOP | OUT INT32 | 1 0 0",
        "WRITE 7 | NOP INT32 | 1 0 0",
        # MemA stays at 2 (PE0 3, PE1 -4); MemB walks 5,6,7 (x = 6 + 7 + 8 = 21):
        #   PE0 = 3 * 21 = 63,  PE1 = -4 * 21 = -84
        "NOP | CLR INT32 | 1 0 0",
        "READ INT32 2 5 | MAC INT32 | 3 0 1",
        "NOP | OUT INT32 | 1 0 0",
        "WRITE 8 | NOP INT32 | 1 0 0",
    ])
    accel.execute_instructions(instructions)

    expected_a_walks = Bits().join([Bits(int=36, length=32), Bits(int=-54, length=32)])
    expected_b_walks = Bits().join([Bits(int=63, length=32), Bits(int=-84, length=32)])
    mem2 = accel.get_mem2()

    # Running an instruction must not change its stored offsets
    a_walk_inst = instructions[1].get_mem_instruction()
    offsets_kept = (a_walk_inst.get_mema_offset().uint == 0) and (a_walk_inst.get_memb_offset().uint == 5)

    if mem2[7] == expected_a_walks and mem2[8] == expected_b_walks and offsets_kept:
        print("Independent Increments Test Passed!")
        return 0
    print(f"Independent Increments Test Failed!  MEM2[7] was {mem2[7]} (expected {expected_a_walks}), "
          f"MEM2[8] was {mem2[8]} (expected {expected_b_walks}), instruction offsets kept: {offsets_kept}")
    return 1


def generate_test_matrix_vector_computation(
    rows : int, cols : int, seed : int,
    min_value = -5, max_value = 5
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:

    # Creating a Matrix to Test With Seed
    np.random.seed(seed)
    test_matrix = np.random.randint(min_value, max_value, size=(rows,cols))
    test_vector = np.random.randint(min_value, max_value, size=(cols,1))
    gold_result = test_matrix @ test_vector
    gold_result = gold_result.flatten()
    return test_matrix, test_vector, gold_result


if __name__ == "__main__":
    main()