# Parametric Sparse Systolic Array — Matrix Multiplication

![Verilog](https://img.shields.io/badge/Verilog-2001-blue)
![FPGA](https://img.shields.io/badge/FPGA-Xilinx%20Artix--7%20xc7a200t--2-orange)
![DSP](https://img.shields.io/badge/DSP48E1-16%20(1%20MAC%2FPE)-blueviolet)
![Synthesis](https://img.shields.io/badge/Synthesis-0%20errors%20%7C%200%20latches-brightgreen)

A parametric, **output-stationary systolic array** (the dataflow inside ML
accelerators / TPUs) that computes `C = A × B` for signed integers, with
**sparsity-aware zero-skipping** processing elements.

## Highlights (Xilinx Artix-7 xc7a200t-2)
- Maps **one DSP48E1 per PE → 16 DSP48E1** for a 4×4 array (confirmed by
  Vivado's DSP-absorption log)
- **Zero-skipping PEs:** gate the multiply-accumulate on a zero operand to cut
  dynamic switching power; a hardware non-zero-MAC counter proves it works
- **Fully parametric:** rows, columns, inner-dimension K, and operand/accumulator
  bit-widths are all parameters
- Verified against a golden software matmul across **8 trials, 0–100% sparsity**,
  with zero mismatches; clean synthesis (**0 errors, 0 latches**)

## How it works — the skew schedule
PE(i,j) owns output `C[i][j]`. Activations flow left→right, weights top→bottom;
each PE does `acc += a*b`. To make `A[i][k]` and `B[k][j]` meet in PE(i,j) on the
same cycle, row i is delayed by i cycles and column j by j cycles, so
`k = t − i − j` lines up automatically. Out-of-range edges feed 0, and zero-skip
keeps those 0s from corrupting the sum.

## Files
| Path | Role |
|------|------|
| `rtl/systolic/sa_pe.v` | zero-skipping multiply-accumulate cell (→ DSP48E1) |
| `rtl/systolic/sa_array.v` | ROWS×COLS PE grid (generate) |
| `rtl/systolic/sa_engine.v` | operand buffers + skew + FSM + read-out |
| `tb/tb_sa_engine.v` | golden-model self-checking testbench |
| `vivado/` | Vivado synth/impl + report scripts |

## Run it
```bash
make sim    # randomized trials, 0–100% sparsity -> *** PASS *** (all match)
```
In Vivado, for exact device numbers: `source vivado/report_sa_engine.tcl`.

## Design note (DSP packing)
The accumulator uses a **synchronous** clear (no async reset) plus a `use_dsp`
hint, because the DSP48E1's P-register only supports a synchronous reset — this
is what lets all 16 MACs pack into DSP blocks instead of LUTs.

## Improvements
Enable the DSP input/M pipeline registers for higher Fmax; add structured
sparsity (2:4) or compressed-sparse-row streaming to skip *cycles* (not just
power); add a DMA/streaming operand feed for large matrices.
