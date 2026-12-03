# EE271 SIMD Accelerator

A SIMD (single instruction, multiple data) accelerator that computes matrix × vector products, for Stanford EE271 (Introduction to VLSI Systems). The class project has three parts, plus an optional fourth:

| Part | Folder | What it is |
|---|---|---|
| 1 | [`part1/`](part1/) | Python simulator of the accelerator |
| 2 | [`part2/`](part2/) | The same design in Verilog, checked against the simulator and synthesized |
| 3 | [`part3/`](part3/) | Optimizing the Verilog's power, performance and area: figure of merit 4,110 → **95.2** |
| 4 | [`part4/`](part4/) | Optional: the accelerator rewritten in SystemC and turned into Verilog with Catapult HLS |

Each part is self-contained: run its commands from inside its own folder.

## Part 1: Python simulator

The full assignment spec, plus answers from the course staff, is in [`part1/docs/project/part1.md`](part1/docs/project/part1.md).

![How the simulator works: files, one hardware step, the compiled program, and an instruction cheat sheet](part1/docs/diagrams/how-it-works.svg)

### How it fits together

- **Processing elements (PEs)** do the math. Every PE runs the same instruction on its own data. Each 32-bit input splits into 1, 2 or 4 lanes (INT32 / INT16 / INT8), and each lane handles one row of the matrix.
- **The main buffer** holds three memories: MEM0 (matrix columns, sliced across the PEs), MEM1 (the vector, one element sent to every PE) and MEM2 (results). READ puts data on the PEs' inputs and WRITE stores their outputs.
- **The controller** runs each instruction `Count + 1` times. Each run does memory first, then the PEs, then passes the PE outputs to MEM2. The memory addresses advance between runs.

### Layout

| Path | What it is |
|---|---|
| `part1/src/processing_element.py` | PE: MAC, PASS, RND, OUT, CLR, NOP, per lane |
| `part1/src/main_buffer.py` | Main buffer: READ, WRITE, NOP over MEM0/1/2 |
| `part1/src/accelerator.py` | Controller: wires the buffer to the PE array and repeats instructions |
| `part1/src/compiler.py`, `assembler.py`, `instruction.py` | Provided by the course: compile a matrix-vector product to assembly, assemble it, and define the instruction formats |
| `part1/test/` | Unit tests for the PE and the buffer, plus end-to-end accelerator tests |
| `part1/docs/` | The assignment spec and diagrams |

### Running

Setup on the course machines (caddy) is described in [the spec](part1/docs/project/part1.md#22-setup). In short: `source part1/load_modules.sh`, then `conda activate ./ee271-conda-env`.

Run every test from the repo root:

```sh
make -k -C part1/test run_tests
```

`-k` keeps going after a failing suite, so you see all results. To run one suite, `cd part1/test` and then run `python3 test_processing_element.py`, `python3 test_main_buffer.py` or `python3 test_accelerator.py`.

Build the Gradescope submission (zips `src/`) from inside `part1/`:

```sh
make -C part1 generate_submission
```

## Part 2: Verilog

The assignment spec is in [`part2/docs/project/part2.md`](part2/docs/project/part2.md).

The finished Part 2 design: the PE, main buffer, controller and top level are implemented, and the equivalence tests pass. Run everything from inside `part2/`:

| Step | Where | Command |
|---|---|---|
| Per-module testbenches | `part2/unoptimized_verilog/` | `make compile TB_NAME=pe`, then `make run_sim` (`make debug` for waveforms) |
| Equivalence with the Python reference | `part2/equivalence_testing/` | `make int8_test`, `make int16_test`, `make int32_test` |
| Synthesis | `part2/unoptimized_verilog/synth/` | `make synthesize` (check `compile.log` for errors) |
| Submission | `part2/` | `make generate_submission` |

### How the processing element works

![How the processing element works: datapath and clocking, lanes per mode, instruction decoding, and the helper functions](part2/docs/diagrams/processing-element.svg)

## Part 3: Optimization

The assignment spec is in [`part3/docs/project/part3.md`](part3/docs/project/part3.md). The goal is a low figure of merit:

```
FoM = (total test time in ns)^2.3 × area (µm²) × (switching + leakage power, mW) × 10^-15
```

Our final design scores **95.2**, down from 4,110 for the Part 2 design (full credit is 100 or less): 32 PEs, 1.38 ns clock with timing met, 545,400 µm², 22.44 mW, and 14,468 cycles across the three equivalence tests.

![How the Part 3 design works: the pipelined controller, 32 PEs and the buffer; inside one PE, the five-stage byte-product multiplier and the apply stage; and the final result](part3/docs/diagrams/design-overview.svg)

### What changed, step by step

Each step was its own pull request (#24–#32, then #45 and #46). The time term is raised to the 2.3 power, so most of the gain came from fewer cycles and a faster clock.

| Step | PR | Effect |
|---|---|---|
| Measure the real design: keep synthesis from deleting the PEs | #24 | Baseline FoM 4,110 |
| Feed zeros to idle logic, and gate the clock to idle registers | #25 | Power 46.8 → 16.0 mW, FoM 1,861 |
| Pipeline the controller so a new run starts every cycle | #26 | Cycles 57,848 → about 28,900 |
| Split the PE into multiply and apply stages | #27 | Start of the clock-period work |
| Try retiming registers into the multiplier | #28 | No effect: the accumulator loop blocks pipeline retiming |
| Decode the instruction once in the controller, not in every PE | #29 | About 0.5 ns off the first stage |
| Move the multiplier into its own loop-free module | #30 | Retiming works; worst path 1.93 → 1.45 ns |
| Build the multiplier from byte products with fixed stages | #31 | Worst path 1.20 ns |
| Split the final add, use 32 PEs, and add synthesis settings for timing | #32 | 32 PEs, 14,468 cycles |
| Compile one PE by itself, then the rest of the design, both at the reported clock | #45, #46 | 1.38 ns met, **FoM 95.2** |

We first reached 85.5 at 1.33 ns with a compile that ran at 1.20 ns before re-optimizing at 1.33 ns. Course staff later said timing has to be met by synthesizing at the same clock used in the FoM, and that compiling at a tighter clock first isn't fair to other groups (Ed #320 and #345). A single compile of the whole design always landed 0.10–0.25 ns over its target, so we switched to a bottom-up compile, which staff allowed (Ed #336). Every compile in the final run uses 1.38 ns. We also tried shortening the multiplier's first stage (#47): it met 1.33 ns, but the extra area and power made the FoM 108.5, so it isn't used.

Three diagrams explain the trickiest steps: [the controller pipeline (#26)](part3/docs/diagrams/controller-pipeline.svg), [the byte-product multiplier (#31)](part3/docs/diagrams/byte-multiplier.svg), and [how the INT32 product is added in two stages (#32)](part3/docs/diagrams/int32-assembly.svg).

### Running

Run everything from inside `part3/`. `PE_COUNT` (default 16) sets the number of PEs for both the tests and synthesis, so the two always match.

| Step | Where | Command |
|---|---|---|
| All equivalence tests | `part3/equivalence_testing/` | `make test PE_COUNT=32 2>&1 \| tee tests.log` |
| Synthesis of the final design (30 minutes to a few hours, depending on load) | `part3/unoptimized_verilog/synth/` | `make synthesize CLK_PERIOD=1.38 BOTTOM_UP=1 RETIME=0 CLOCK_GATING=1 PE_COUNT=32 REG_MERGE=0 INCREMENTAL=1` |
| Figure of merit | `part3/` | `python3 tools/fom.py --tests equivalence_testing/tests.log --synth unoptimized_verilog/synth` |

The synthesis defaults are not the final settings, so pass every option shown. `fom.py` reads the clock period from the synthesis run and flags a run that can't count: no license, zero area, or timing missed.

## Part 4: Catapult HLS (optional)

The assignment spec is in [`part4/docs/project/part4.md`](part4/docs/project/part4.md). The accelerator is rewritten in SystemC (`part4/cmod/`): the processing element, the main buffer and the top level that repeats each instruction `Count + 1` times. Catapult HLS then generates Verilog from it, which is simulated against the same tests. Both the C++ tests and the RTL simulation pass.

Part 4 runs on **farmshare**, not caddy, inside the course's container. Start the container with a clean environment, then source the setup **from inside `part4/`** (it resolves paths relative to the current folder):

```sh
env -i HOME=$HOME USER=$USER TERM=$TERM DISPLAY=$DISPLAY PATH=/usr/bin:/bin \
    /farmshare/home/classes/ee/admin/software/bin/rhel8.sh
cd part4
source setup.csh
```

Without `env -i`, farmshare's own module system leaks into the container and `module load base/1.0` fails, so the tests can't find the SystemC library.

| Step | Where | Command |
|---|---|---|
| A module's C++ test | `part4/cmod/Accelerator/ProcessingElement/`, `.../MainBuffer/`, or `part4/cmod/Accelerator/` | `make clean; make sim_test; ./sim_test` |
| Generate Verilog with HLS (about 30 min) | `part4/hls/Accelerator/` | `make hls` |
| Simulate the generated Verilog | `part4/hls/Accelerator/` | `make vcs` |
| Submission zip | `part4/` | `make submission` |

The course's unit tests print `TESTBENCH PASS` even when the module sends nothing, so check that every test prints its own "passed" line. The full Accelerator test does fail on a timeout, so its PASS is reliable.

## Contributing

Conventions for this repo, including small stacked PRs, no force-pushes and keeping generated files out of git, are in [`CLAUDE.md`](CLAUDE.md).
