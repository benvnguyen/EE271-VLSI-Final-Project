from bitstring import Bits
from .instruction import MemoryInstruction, MI, Mode
from dataclasses import dataclass
import numpy as np

@dataclass
class MainBufferConfiguration:
    MEM0_BITWIDTH : int
    MEM0_DEPTH    : int
    MEM1_BITWIDTH : int
    MEM1_DEPTH    : int
    MEM2_BITWIDTH : int
    MEM2_DEPTH    : int

class MainBuffer:

    def __init__(
        self,
        config : MainBufferConfiguration,
        default_value = 0
    ):

        # Saving the Config
        self._buffer_config = config

        # Creating the Individual Memories
        self._mem0 = [Bits(int=default_value, length=self._buffer_config.MEM0_BITWIDTH) for _ in range(self._buffer_config.MEM0_DEPTH)]
        self._mem1 = [Bits(int=default_value, length=self._buffer_config.MEM1_BITWIDTH) for _ in range(self._buffer_config.MEM1_DEPTH)]
        self._mem2 = [Bits(int=default_value, length=self._buffer_config.MEM2_BITWIDTH) for _ in range(self._buffer_config.MEM2_DEPTH)]

        # Creating the Output And Input Ports
        self._mem0_output_port = Bits(int=default_value, length=self._buffer_config.MEM0_BITWIDTH)
        self._mem1_output_port = Bits(int=default_value, length=self._buffer_config.MEM1_BITWIDTH)
        self._mem2_input_port  = Bits(int=default_value, length=self._buffer_config.MEM2_BITWIDTH)

    def execute_instruction(self, instruction : MemoryInstruction) -> None:
        # START IMPLEMENTATION
        opcode = instruction.get_opcode().uint

        if opcode == MI.READ:
            self._handle_read(instruction)
        elif opcode == MI.WRITE:
            self._handle_write(instruction)
        elif opcode == MI.NOP:
            pass
        else:
            raise ValueError(f"Unknown memory instruction opcode: {opcode}")
        # END IMPLEMENTATION
        return None

    def _handle_read(self, instruction : MemoryInstruction) -> None:
        # MEM0 always returns one full row (one input word per PE), in every mode.
        #
        # MEM1 holds the vector, packed several elements per word in INT16/INT8,
        # and MemBOffset counts *elements*, not words. So the offset splits in two:
        #   low bits  -> slot within the word (MemBOffset[0] in INT16, [1:0] in INT8),
        #                counted from the least-significant end (slot 0 = LSBs)
        #   high bits -> word address in MEM1 (MemBOffset[MSB:1] / [MSB:2])
        # e.g. INT8, offset 25 -> word 25 // 4 = 6, slot 25 % 4 = 1.
        # The chosen element is replicated to fill the port, because every lane of
        # every PE multiplies by the same vector element this step.
        # START IMPLEMENTATION
        mem0_address = instruction.get_mema_offset().uint
        self._mem0_output_port = self._mem0[mem0_address]

        element_width = Mode.bitwidth(instruction.get_mode().uint)
        # How many slots one MEM1 word holds (INT8: 4, INT16: 2, INT32: 1)
        elements_per_word = self._buffer_config.MEM1_BITWIDTH // element_width
        # Offset bits needed to name a slot: log2 of the slot count (INT8: 2)
        slot_bits = elements_per_word.bit_length() - 1

        memb_offset = instruction.get_memb_offset().uint
        # Drop the slot bits to get the word: same as offset // elements_per_word
        mem1_address = memb_offset >> slot_bits
        # Keep only the slot bits: same as offset % elements_per_word
        slot = memb_offset & (elements_per_word - 1)

        # cut() lists elements left to right (MSB first), but slots count from
        # the right (slot 0 = LSBs), so slot k is mirrored to index n-1-k.
        # e.g. INT8 word [x27, x26, x25, x24]: slot 1 -> index 2 -> x25
        elements = list(self._mem1[mem1_address].cut(element_width))
        selected = elements[elements_per_word - 1 - slot]

        # Copy into every slot: all PE lanes multiply by this same element
        self._mem1_output_port = Bits().join([selected] * elements_per_word)
        # END IMPLEMENTATION
        return None

    def _handle_write(self, instruction : MemoryInstruction) -> None:
        # Stores whatever the PEs last drove onto the MEM2 input port (one full
        # row of PE outputs). MemBOffset and Mode are ignored: a write is always
        # a whole word, regardless of INT8/16/32.
        # START IMPLEMENTATION
        address = instruction.get_mema_offset().uint
        self._mem2[address] = self._mem2_input_port
        # END IMPLEMENTATION
        return None

    def read_mem0_output(self) -> Bits:
        return self._mem0_output_port

    def read_mem1_output(self) -> Bits:
        return self._mem1_output_port

    def write_mem2_input(self, value : Bits) -> None:
        self._mem2_input_port = value

    def set_mem0(self, mem : list[int]) -> None:
        # Ensuring the Memory List is the Proper Length and Writing
        if len(mem) != self._buffer_config.MEM0_DEPTH:
            raise ValueError(f"Length of Memory [{len(mem)}] is incorrect for depth [{self._buffer_config.MEM0_DEPTH}] ")
        self._mem0 = [Bits(int=elem, length=self._buffer_config.MEM0_BITWIDTH) for elem in mem]

    def set_mem1(self, mem : list[int]) -> None:
        # Ensuring the Memory List is the Proper Length and Writing
        if len(mem) != self._buffer_config.MEM1_DEPTH:
            raise ValueError(f"Length of Memory [{len(mem)}] is incorrect for depth [{self._buffer_config.MEM1_DEPTH}] ")
        self._mem1 = [Bits(int=elem, length=self._buffer_config.MEM1_BITWIDTH) for elem in mem]

    def set_mem0_bits(self, mem : list[Bits]) -> None:
        # Ensuring the Memory List is the Proper Length and Writing
        if len(mem) != self._buffer_config.MEM0_DEPTH:
            raise ValueError(f"Length of Memory [{len(mem)}] is incorrect for depth [{self._buffer_config.MEM0_DEPTH}] ")
        self._mem0 = mem

    def set_mem1_bits(self, mem : list[Bits]) -> None:
        # Ensuring the Memory List is the Proper Length and Writing
        if len(mem) != self._buffer_config.MEM1_DEPTH:
            raise ValueError(f"Length of Memory [{len(mem)}] is incorrect for depth [{self._buffer_config.MEM1_DEPTH}] ")
        self._mem1 = mem

    def read_mem2(self) -> list[int]:
        return [elem.int for elem in self._mem2]

    def read_mem2_bits(self) -> list[Bits]:
        return self._mem2
