# MIPS 5-Stage Pipelined Processor

A 32-bit, 5-stage (IF/ID/EX/MEM/WB) pipelined MIPS processor in SystemVerilog, with data forwarding, dynamic branch prediction, a return-address stack, a data cache and precise exception handling.

This is a personal project for practicing pipelined processor design, debugging and verification. It is based on Lab 3 of CEG 3156 (Computer Systems Design) but goes well beyond the lab's requirements, and it is **not a course submission**.

## Highlights

- **ISA**: `add` `sub` `and` `or` `slt` `lw` `sw` `beq` `bne` `j` `jal` `jr` `addi` `andi` `ori` `eret`, all using the standard MIPS encodings
- **Hazard handling**: EX/MEM and MEM/WB forwarding, plus a 1-cycle load-use stall
- **Branch prediction**: 64-entry tagged BTB with 2-bit saturating counters; a correct guess costs nothing, a wrong one flushes 2 stages
- **Return-address stack**: 8 entries, predicts `jr` at fetch and verifies it in EX
- **Data cache**: 8-line, direct-mapped, write-through, with a 3-cycle miss penalty that freezes the pipeline (a real structural hazard)
- **Exceptions**: arithmetic overflow and illegal instruction, with EPC/Cause registers and resume via `eret`

Measured on the built-in 6-instruction benchmark loop:

| Stage | Cycles/iteration (steady state) | CPI |
|---|---:|---:|
| Basic pipeline (predict-not-taken) | 9 | 1.50 |
| + branch predictor | 7 | 1.17 |
| + data cache (8 extra one-time cycles in the first iteration, including predictor warm-up) | 7 | 1.17 |

See [docs/performance_analysis.md](docs/performance_analysis.md) for the full analysis.

## Running the simulations

The testbenches run on [Icarus Verilog](https://github.com/steveicarus/iverilog) (`sudo apt-get install -y iverilog gtkwave` on Debian/Ubuntu). `-g2012` covers most of the SystemVerilog used here; Icarus treats `unique case` as a plain `case`, so it skips the uniqueness check but behaves the same.

```bash
cd verilog

PIPE_CORE="common/*.sv pipeline/branch_predictor.sv pipeline/return_address_stack.sv pipeline/data_cache.sv pipeline/if_id_reg.sv \
    pipeline/id_ex_reg.sv pipeline/ex_mem_reg.sv pipeline/mem_wb_reg.sv \
    pipeline/hazard_detection_unit.sv pipeline/forwarding_unit.sv pipeline/mips_pipeline.sv"

iverilog -g2012 -o sim_pipe $PIPE_CORE pipeline/mips_pipeline_tb.sv && vvp sim_pipe
iverilog -g2012 -o sim_exc  $PIPE_CORE pipeline/mips_pipeline_exception_tb.sv && vvp sim_exc
iverilog -g2012 -o sim_bp   $PIPE_CORE pipeline/mips_pipeline_branch_predictor_tb.sv && vvp sim_bp
iverilog -g2012 -o sim_mem  $PIPE_CORE pipeline/mips_pipeline_memory_stall_tb.sv && vvp sim_mem
iverilog -g2012 -o sim_isa  $PIPE_CORE pipeline/mips_pipeline_isa_extension_tb.sv && vvp sim_isa
iverilog -g2012 -o sim_ras1 $PIPE_CORE pipeline/mips_pipeline_ras_return_tb.sv && vvp sim_ras1
iverilog -g2012 -o sim_ras2 $PIPE_CORE pipeline/mips_pipeline_ras_mispredict_tb.sv && vvp sim_ras2
iverilog -g2012 -o sim_exc2 $PIPE_CORE pipeline/mips_pipeline_exception_completion_tb.sv && vvp sim_exc2
```

The ISA, return-address-stack and exception-completion testbenches are self-checking: they print a `FAIL:` line for every mismatch. The others print traces or measurements to inspect.

No root access? `apt-get download <package>` followed by `dpkg-deb -x` unpacks the `.deb` so the binaries can be run directly; point `-B`/`-M`/`PATH` at the extracted directory.

## Repository layout

```
docs/                 Design documentation and the original lab handouts (see below)
verilog/common/       Shared building blocks: PC, register file, ALU, control unit, memories, ...
verilog/pipeline/     The pipeline itself, its hazard/prediction/cache units, and 8 testbenches
```

All sources are `.sv` and use SystemVerilog idioms: `logic`, `always_comb`/`always_ff`, `unique case` where branches are mutually exclusive, and `` `default_nettype none `` in the design files to catch implicit wires created by typos.

### Main pipeline modules

| File | Role |
|---|---|
| `mips_pipeline.sv` | Top level: datapath, next-PC priority, exception state |
| `hazard_detection_unit.sv` | Load-use hazard, 1-cycle stall |
| `forwarding_unit.sv` | EX/MEM and MEM/WB to EX forwarding (for `jal`, the forwarded value is the link address, not the ALU result) |
| `branch_predictor.sv` | BTB + 2-bit counters |
| `return_address_stack.sv` | Pushed by `jal` in ID, peeked/popped by `jr` in IF |
| `data_cache.sv` | Direct-mapped cache in front of `data_mem.sv`; only read misses stall |
| `if_id_reg.sv`, `id_ex_reg.sv`, `ex_mem_reg.sv`, `mem_wb_reg.sv` | Pipeline registers |

### Testbenches

| File | What it covers |
|---|---|
| `mips_pipeline_tb.sv` | Basic benchmark trace |
| `mips_pipeline_branch_predictor_tb.sv` | Cycles and mispredicts per iteration over 11 benchmark iterations, before and after warm-up |
| `mips_pipeline_memory_stall_tb.sv` | Cache-miss cost per iteration: 6 stall cycles in the first iteration, none afterwards |
| `mips_pipeline_isa_extension_tb.sv` | A real function call through `jal`/`jr`, plus an `ori` immediate with bit 15 set to check zero extension |
| `mips_pipeline_ras_return_tb.sv` | `jr $ra` directly after its `jal`: no stall and no misprediction on the first return |
| `mips_pipeline_ras_mispredict_tb.sv` | `$ra` modified between `jal` and `jr`: the wrong path never commits and the real target is reached |
| `mips_pipeline_exception_tb.sv` | Overflow trap |
| `mips_pipeline_exception_completion_tb.sv` | Illegal-instruction trap and resume via `eret` |

## Design summary

- **ALU control** uses the classic Patterson & Hennessy 3-bit encoding: `000`=AND, `001`=OR, `010`=ADD, `110`=SUB, `111`=SLT. `alu_op` is 3 bits wide, and `addi` has a different code from the `lw`/`sw` addition so that only `addi` traps on overflow; address calculations never do.
- **Memories** are 256 x 32-bit and word-addressed. Instruction memory is indexed by `PC[9:2]`; data memory by the low 8 bits of the ALU result, through the data cache.
- **Register file** has 32 x 32-bit registers and a same-cycle write-to-read bypass, needed when WB writes a register that ID is reading.
- **Control flow**: branches are predicted in IF and resolved at the end of EX; `j`/`jal`/`eret` resolve in ID (1-stage flush); `jr` is predicted in IF and verified in EX against the forwarded `$rs`.
- **Exceptions** redirect the PC to `0x80`, flush the younger instructions and suppress the trapping instruction's register and memory writes. `eret` (`0x42000018`) resumes at `EPC+4` and clears Cause. Misaligned accesses are deliberately not checked, because memory is word-indexed and misalignment cannot occur.
- **Next-PC priority**: memory stall > exception > misprediction > load-use stall > jump > predicted PC.

## Documentation

- [docs/architecture_atlas.md](docs/architecture_atlas.md): datapath, next-PC priority and exception-flow diagrams, plus a cycle-by-cycle timing table
- [docs/design_notes.md](docs/design_notes.md): the reasons behind 15 key design decisions, including alternatives considered and bugs found
- [docs/performance_analysis.md](docs/performance_analysis.md): measured CPI and clock-period estimates
- [docs/improvement.md](docs/improvement.md): improvement backlog; everything is done except FPGA synthesis
- [docs/de1soc_bringup.md](docs/de1soc_bringup.md): guide for bringing the design up on a DE1-SoC board (not done yet)
- Original CEG 3156 lab handouts: [Lab 1](docs/Lab1_CEG3156.pdf) (floating-point arithmetic, not implemented here), [Lab 2](docs/Lab2_CEG3156.pdf) (single-cycle processor), [Lab 3](docs/Lab3_CEG3156.pdf) (pipelined processor)

The design has only been simulated so far; it has not been synthesized or run on hardware.
