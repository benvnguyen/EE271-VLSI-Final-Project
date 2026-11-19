# EE271 SIMD Accelerator

A SIMD (single instruction, multiple data) accelerator that computes matrix × vector products, for Stanford EE271 (Introduction to VLSI Systems). The class project has three parts:

| Part | Folder | What it is |
|---|---|---|
| 1 | [`part1/`](part1/) | Python simulator of the accelerator (done) |
| 2 | [`part2/`](part2/) | The same design in Verilog, checked against the simulator and synthesized |
| 3 | | Optimizing the Verilog's power, performance and area |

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

Starter code from the course, unchanged so far. Run everything from inside `part2/`:

| Step | Where | Command |
|---|---|---|
| Per-module testbenches | `part2/unoptimized_verilog/` | `make compile TB_NAME=pe`, then `make run_sim` (`make debug` for waveforms) |
| Equivalence with the Python reference | `part2/equivalence_testing/` | `make int8_test`, `make int16_test`, `make int32_test` |
| Synthesis | `part2/unoptimized_verilog/synth/` | `make synthesize` (check `compile.log` for errors) |
| Submission | `part2/` | `make generate_submission` |

### How the processing element works

![How the processing element works: datapath and clocking, lanes per mode, instruction decoding, and the helper functions](part2/docs/diagrams/processing-element.svg)

## Contributing

Conventions for this repo, including small stacked PRs, no force-pushes and keeping generated files out of git, are in [`CLAUDE.md`](CLAUDE.md).
