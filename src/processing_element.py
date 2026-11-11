from bitstring import Bits
from .instruction import ProcessingElementInstruction, PEI
from dataclasses import dataclass

@dataclass
class ProcessingElementConfiguration:
    INPUT_BITWIDTH        : int
    ACCUMULATION_BITWIDTH : int
    OUTPUT_BITWIDTH       : int

class ProcessingElement:

    def __init__(
        self,
        config : ProcessingElementConfiguration,
        default_value = 0
    ):

        # Saving Inputs
        self._config = config

        # Creating Bitstrings
        self._input_a_value = Bits(int=default_value, length=self._config.INPUT_BITWIDTH)
        self._input_b_value = Bits(int=default_value, length=self._config.INPUT_BITWIDTH)
        self._acc_value     = Bits(int=default_value, length=self._config.ACCUMULATION_BITWIDTH)
        self._output_value  = Bits(int=default_value, length=self._config.OUTPUT_BITWIDTH)

    def input_a(self, value : Bits) -> None:
        self._input_a_value = value

    def input_b(self, value : Bits) -> None:
        self._input_b_value = value

    # Lane Helper Functions

    # One signed Python int per lane, e.g. INT8 on a 32-bit word -> 4 ints.
    @staticmethod
    def _split_lanes(word : Bits, lane_width : int) -> list[int]:
        return [lane.int for lane in word.cut(lane_width)]

    # Inverse of _split_lanes, wraps around if there's overflow
    @staticmethod
    def _pack_lanes(values : list[int], lane_width : int) -> Bits:
        mask = (1 << lane_width) - 1
        return Bits().join([Bits(uint=(v & mask), length=lane_width) for v in values])

    # Return the lane widths for the given instruction
    def _lane_widths(self, instruction : ProcessingElementInstruction) -> tuple[int, int, int]:
        in_width  = instruction.get_mode_bitwidth()
        num_lanes = self._config.INPUT_BITWIDTH // in_width
        acc_width = self._config.ACCUMULATION_BITWIDTH // num_lanes
        return in_width, num_lanes, acc_width
    

    # Handling Each Instruction
    def execute_instruction(self, instruction : ProcessingElementInstruction) -> None:
        # START IMPLEMENTATION
        opcode = instruction.get_opcode().uint
        value = instruction.get_value().uint

        if opcode == PEI.RND:
            self._handle_rnd(instruction)

        elif opcode == PEI.NO_VALUE:
            if value == PEI.MAC:
                self._handle_mac(instruction)
            elif value == PEI.OUT:
                self._handle_out(instruction)
            elif value == PEI.PASS:
                self._handle_pass(instruction)
            elif value == PEI.CLR:
                self._handle_clr(instruction)
            elif value ==PEI.NOP:
                pass
            else:
                raise ValueError(f"Unknown instruction value: {value}")

        else:
            raise ValueError(f"Unknown instruction opcode: {opcode}")

        # END IMPLEMENTATION
        return None

    def _handle_mac(self, instruction : ProcessingElementInstruction):
        # For EACH lane independently:  acc_lane = acc_lane + (a_lane * b_lane)
        # Lanes never mix: no summing across lanes. Changes the accumulator only.
        # START IMPLEMENTATION

        in_width, num_lanes, acc_width = self._lane_widths(instruction)
        a_lanes = self._split_lanes(self._input_a_value, in_width)
        b_lanes = self._split_lanes(self._input_b_value, in_width)
        acc_lanes = self._split_lanes(self._acc_value, acc_width)

        for i in range(num_lanes):
            acc_lanes[i] += a_lanes[i] * b_lanes[i]

        self._acc_value = self._pack_lanes(acc_lanes, acc_width)

        # END IMPLEMENTATION
        return None

    def _handle_out(self, instruction : ProcessingElementInstruction):
        # Clamp each signed wide lane to its signed output range; preserve accumulation.
        # START IMPLEMENTATION

        in_width, num_lanes, acc_width = self._lane_widths(instruction)
        out_width = self._config.OUTPUT_BITWIDTH // num_lanes
        acc_lanes = self._split_lanes(self._acc_value, acc_width)
        out_lanes = []

        for i in range(num_lanes):
            # Clamp the accumulated value to the signed output range
            clamped_value = max(min(acc_lanes[i], (1 << (out_width - 1)) - 1), -(1 << (out_width - 1)))
            out_lanes.append(clamped_value)

        self._output_value = self._pack_lanes(out_lanes, out_width)
        # END IMPLEMENTATION
        return None

    def _handle_pass(self, instruction : ProcessingElementInstruction):
        # START IMPLEMENTATION
        
        in_width, num_lanes, acc_width = self._lane_widths(instruction)
        a_lanes = self._split_lanes(self._input_a_value, in_width)

        self._acc_value = self._pack_lanes(a_lanes, acc_width)

        # END IMPLEMENTATION
        return None

    def _handle_clr(self, instruction : ProcessingElementInstruction):
        # START IMPLEMENTATION

        self._acc_value = Bits(int=0, length=self._config.ACCUMULATION_BITWIDTH)
        self._output_value = Bits(int=0, length=self._config.OUTPUT_BITWIDTH)

        # END IMPLEMENTATION
        return None

    def _handle_rnd(self, instruction : ProcessingElementInstruction):
        # Divide signed wide lanes by 2**unsigned(value), nearest with ties to even; preserve output.
        # START IMPLEMENTATION
        
        in_width, num_lanes, acc_width = self._lane_widths(instruction)
        acc_lanes = self._split_lanes(self._acc_value, acc_width)

        shift_amount = instruction.get_value().uint
        for i in range(num_lanes):
            if shift_amount == 0:
                continue
            v = acc_lanes[i]
            q = v >> shift_amount
            r = v - (q << shift_amount)
            half = 1 << (shift_amount - 1)
            if r > half:
                q += 1
            elif r == half:
                q += (q & 1)
            acc_lanes[i] = q

        self._acc_value = self._pack_lanes(acc_lanes, acc_width)

        # END IMPLEMENTATION
        return None

    def get_output(self) -> Bits:
        return self._output_value

    def get_accumulation(self) -> Bits:
        return self._acc_value
