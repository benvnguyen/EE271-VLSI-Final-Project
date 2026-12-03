# Final Part 3 run (FoM 95.2)

The synthesis and test outputs behind the FoM we report. They come from the code on `main` after #45 and #46, unchanged.

| File | What it is |
|---|---|
| `compile.log` | Full Design Compiler log |
| `results.txt` | Clock, errors, slack, power and area summary |
| `reports/` | Timing, QoR, area, power and clock gating reports |
| `tests.log` | The 24 equivalence tests at 32 PEs (all pass) |

## Results

- Clock 1.38 ns, slack +0.0002 ns (met), 0 violating paths, 0 hold violations
- Area 545,400 µm²
- Power 11.096 mW switching + 11.347 mW leakage = 22.44 mW
- Cycles 8,236 + 4,140 + 2,092 = 14,468
- FoM = (14,468 × 1.38)^2.3 × 545,400 × 22.44 × 10⁻¹⁵ = 95.2

## Reproducing

From `part3/unoptimized_verilog/synth/`:

```
make synthesize CLK_PERIOD=1.38 BOTTOM_UP=1 RETIME=0 CLOCK_GATING=1 PE_COUNT=32 REG_MERGE=0 INCREMENTAL=1
```

From `part3/equivalence_testing/`:

```
make test PE_COUNT=32
```
