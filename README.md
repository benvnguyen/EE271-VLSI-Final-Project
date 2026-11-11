# EE271 SIMD Accelerator

A Python simulator of a SIMD (single instruction, multiple data) accelerator that computes matrix × vector products, for Stanford EE271 (Introduction to VLSI Systems). This is Part 1 of the class project; Part 2 builds the same design in RTL, and Part 3 optimizes its power, performance and area.

The full assignment spec, plus answers from the course staff, is in [`docs/project/part1.md`](docs/project/part1.md).

![How the simulator works: files, one hardware step, the compiled program, and an instruction cheat sheet](docs/diagrams/how-it-works.svg)

## How it fits together

- **Processing elements (PEs)** do the math. Every PE runs the same instruction on its own data. Each 32-bit input splits into 1, 2 or 4 lanes (INT32 / INT16 / INT8), and each lane handles one row of the matrix.
- **The main buffer** holds three memories: MEM0 (matrix columns, sliced across the PEs), MEM1 (the vector, one element sent to every PE) and MEM2 (results). READ puts data on the PEs' inputs and WRITE stores their outputs.
- **The controller** runs each instruction `Count + 1` times. Each run does memory first, then the PEs, then passes the PE outputs to MEM2. The memory addresses advance between runs.

## Repository layout

| Path | What it is |
|---|---|
| `src/processing_element.py` | PE: MAC, PASS, RND, OUT, CLR, NOP, per lane |
| `src/main_buffer.py` | Main buffer: READ, WRITE, NOP over MEM0/1/2 |
| `src/accelerator.py` | Controller: wires the buffer to the PE array and repeats instructions |
| `src/compiler.py`, `src/assembler.py`, `src/instruction.py` | Provided by the course: compile a matrix-vector product to assembly, assemble it, and define the instruction formats |
| `test/` | Unit tests for the PE and the buffer, plus end-to-end accelerator tests |
| `docs/` | The assignment spec and diagrams |

## Running

Setup on the course machines (caddy) is described in [the spec](docs/project/part1.md#22-setup). In short: `source load_modules.sh`, then `conda activate ./ee271-conda-env`.

Run every test from the repo root:

```sh
make -k -C test run_tests
```

`-k` keeps going after a failing suite, so you see all results. To run one suite, `cd test` and then run `python3 test_processing_element.py`, `python3 test_main_buffer.py` or `python3 test_accelerator.py`.

Build the Gradescope submission (zips `src/`):

```sh
make generate_submission
```

## Contributing

Conventions for this repo, including small stacked PRs, no force-pushes and keeping generated files out of git, are in [`CLAUDE.md`](CLAUDE.md).
