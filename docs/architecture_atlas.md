# MIPS 5-Stage Pipeline: Architecture Atlas

Diagrams of the datapath, hazard decisions and timing in `verilog/pipeline/`, for quick reference. The timing data comes from real simulation runs of the same 6-instruction benchmark (`lw, lw, add, sw, beq, beq`).

The diagrams use [Mermaid](https://mermaid.js.org/), which GitHub and most Markdown viewers render directly.

## Contents

- [Project structure](#project-structure)
- [Five-stage pipeline datapath](#five-stage-pipeline-datapath)
- [Next-PC priority](#next-pc-priority)
- [Measured timing (steady state)](#measured-timing-steady-state)
- [Exception flow](#exception-flow)
- [Performance improvement log](#performance-improvement-log)

## Project structure

```
docs/       architecture_atlas.md, design_notes.md, performance_analysis.md, improvement.md, de1soc_bringup.md, Lab 1-3 handouts (PDF)
verilog/
├── common/    pc, regfile, alu, alu_control, control_unit, sign/zero_extend, instr_mem, data_mem, ...
└── pipeline/  5-stage pipeline + branch_predictor + return_address_stack + data_cache + hazard/forwarding units + 8 testbenches
```

Instruction set (standard MIPS opcodes): R-type (`add sub and or slt`) and `lw sw beq bne j jal jr addi andi ori eret`.

## Five-stage pipeline datapath

The single-cycle datapath is split into IF / ID / EX / MEM / WB, one cycle each, with different instructions overlapping. The price is having to handle three kinds of hazard: data (forwarding), control (branch predictor + return-address stack) and structural (data cache miss).

```mermaid
flowchart LR
    subgraph Pipe[5-stage pipeline]
        direction LR
        IF[IF] --> ID[ID] --> EX[EX] --> MEM[MEM] --> WB[WB]
    end
    BP[branch_predictor] -. "predicted target" .-> IF
    EX -. "real outcome, retrains BTB" .-> BP
    RAS[return_address_stack] -. "predicted jr target" .-> IF
    ID -. "jal pushes return address" .-> RAS
    EX -. "jr verified against forwarded rs" .-> RAS
    ID -. "rs / rt" .-> HDU[hazard_detection_unit]
    EX -. "rt" .-> HDU
    HDU == "stall: freeze PC and IF/ID, bubble into ID/EX" ==> IF
    EX -. "operand register numbers" .-> FWD[forwarding_unit]
    MEM -. "alu_result" .-> FWD
    WB -. "write_back_data" .-> FWD
    FWD -. "back to ALU inputs" .-> EX
    MEM -.-> DCACHE[data_cache]
    DCACHE == "miss: freeze the pipeline, highest priority" ==> IF
```

`jr` no longer relies on a `hazard_detection_unit` stall to wait for `$rs` to be written back. The RAS guesses a target in IF, `jr` flows down the pipeline like any other instruction, and in EX the guess is compared with the operand the forwarding path already provides (`alu_op1_ex`). A correct guess costs nothing; a wrong one flushes 2 stages and redirects, just like a branch misprediction (see `docs/design_notes.md` #15).

### Next-PC priority

Which signal should drive `pc_next` each cycle is the most central piece of logic in the pipeline. It is a single multiplexer in `mips_pipeline.sv`, but it ties together every event that can interrupt the normal flow.

```mermaid
flowchart TD
    Start[Every clock edge] --> Q1{mem_stall?}
    Q1 -->|yes| R1["pc_curr: pipeline frozen"]
    Q1 -->|no| Q2{exception_ex?}
    Q2 -->|yes| R2[EXC_HANDLER_ADDR]
    Q2 -->|no| Q3{"combined_mispredict_ex?<br/>branch or jr"}
    Q3 -->|yes| R3["real branch / jr target, or fall-through address"]
    Q3 -->|no| Q4{stall?}
    Q4 -->|yes| R4["pc_curr: load-use hazard"]
    Q4 -->|no| Q5{jump_taken_id?}
    Q5 -->|yes| R5[jump_target_id]
    Q5 -->|no| R6[predicted_next_pc_if]
```

The structural hazard has the highest priority because it *freezes* rather than *flushes*: nothing below it has really happened yet, so none of it can be trusted (see `docs/design_notes.md` #10).

### Measured timing (steady state)

This table is **not a hand-drawn illustration**; it was transcribed cycle by cycle from the real simulation output of `mips_pipeline_tb.sv`. The branch predictor and cache are both warm, and each iteration takes a steady **7 cycles** (6 instructions + 1 load-use bubble).

| Instruction | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| I0 `lw $2,0` | IF | ID | EX | MEM | WB | | | | | | | |
| I1 `lw $3,1` | | IF | ID | EX | MEM | WB | | | | | | |
| I2 `add $1,$2,$3` | | | IF | ID | **ID(held)** | EX | MEM | WB | | | | |
| I3 `sw $1,3` | | | | **IF(held)** | **IF(held)** | ID | EX | MEM | WB | | | |
| *(EX bubble)* | | | | | *∅* | | | | | | | |
| I4 `beq $1,$2,-4` | | | | | | IF | ID | EX | MEM | WB | | |
| I5 `beq $1,$1,-24` | | | | | | | IF | ID | EX | MEM | WB | |
| I0′ (next iteration) | | | | | | | | IF | ID | EX | MEM | WB |

- **Cycle 4**: `hazard_detection_unit` sees that I2 (`add`) needs a value I1 (`lw $3`) has not loaded yet, so in cycle 5 IF and ID hold in place and EX receives a bubble.
- **Cycle 9**: I5 (`beq $1,$1`, always true) resolves as taken in EX. The branch predictor has already learned that this branch is always taken, so IF has long been fetching from the correct predicted address, at **zero extra cost**.

**Compared with a cold start (iteration 1)**: before the branch predictor and data cache have warmed up, the same iteration costs `7 + 2 (branch mispredict flush) + 6 (both lw's are compulsory cache misses) = 15 cycles`. Iteration 2 takes 9 cycles (one more mispredict while the 2-bit counter trains), and every iteration after that takes the steady 7. The measurements come from `mips_pipeline_branch_predictor_tb.sv` and `mips_pipeline_memory_stall_tb.sv`.

## Exception flow

Overflow (R-type add/sub, `addi`) and illegal instructions (unrecognized opcode or funct) share exactly the same hardware; only the value of `Cause` differs. `eret` uses the real MIPS encoding `32'h42000018` and resolves in ID, as early as `j`.

```mermaid
flowchart TD
    ID[ID decode] --> Q1{"illegal?<br/>unrecognized opcode/funct"}
    ID --> EXst[EX execute]
    EXst --> Q2{"overflow?<br/>R-type add/sub and addi only"}
    Q1 -->|"yes (carried into EX)"| EXC[exception_ex]
    Q2 -->|yes| EXC
    Q1 -->|no| Cont[continue normally]
    Q2 -->|no| Cont
    EXC --> Flush["flush the 2 younger instructions<br/>suppress this instruction's reg/mem write<br/>latch EPC / Cause"]
    Flush --> Handler["jump to handler at 0x80"]
    Handler --> Eret["eret (0x42000018)<br/>PC = EPC + 4"]
    Eret --> Clear[Cause cleared to NONE]
    Clear --> Cont
```

> **A major regression was caught while building this.** The whole project uses `32'h00000000` as its nop/bubble, which happens to be R-type `funct=0`. That funct was initially missing from the list of recognized ones, so as soon as illegal-instruction detection went live, every pipeline testbench failed at once (bubbles are everywhere). The fix: `funct=0` is the real MIPS `sll`, and `sll $0,$0,0` is the official nop encoding, so it is now explicitly legal (`docs/design_notes.md` #14).

## Performance improvement log

All rows use the same benchmark and the same delay assumptions (200 ps memory, 100 ps register file, and a deliberately naive 680 ps ripple-carry ALU; see `docs/performance_analysis.md`). Cumulative effect:

| Stage | Cycles/iteration (steady state) | CPI | Time/iteration |
|---|---:|---:|---:|
| Basic 5-stage pipeline (predict-not-taken) | 9 | 1.50 | 6120 ps |
| + branch predictor (steady state) | 7 | 1.17 | 4760 ps |
| + data cache (steady state unchanged; first iteration is 8 cycles longer, once) | 7 | 1.17 | 4760 ps |

| Item | Status | Key result |
|---|---|---|
| Branch prediction (BTB + 2-bit counter) | ✅ Done | CPI 1.50 → 1.17 |
| ISA extension (`addi`/`andi`/`ori`/`bne`/`jal`/`jr`) | ✅ Done | Runs a real function call; exposed 2 real bugs |
| Structural hazard (data cache) | ✅ Done | Honest result: steady state unchanged, only a cold-start cost |
| Exception completion (illegal instruction + `eret`) | ✅ Done | Exposed the nop = `sll` regression |
| Return-address stack for `jr` | ✅ Done | Removes the jr-hazard stall; wrong guesses flush and recover correctly |
| FPGA synthesis | ⬜ To do | - |

---

See `verilog/` for the full source, and `docs/design_notes.md`, `docs/performance_analysis.md` and `docs/improvement.md` for the detailed records.
