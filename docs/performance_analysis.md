# Pipeline Performance Analysis

The method follows Lab #3, section 5.2: derive the pipeline's clock period from a component-delay budget, measure the real cycle count in simulation (`verilog/pipeline/mips_pipeline_tb.sv`), then combine the two into an actual CPU execution time. The numbers are tracked before and after each hazard-handling improvement (first branch prediction, then the data cache). The benchmark is the default 6-instruction loop preloaded in `common/instr_mem.sv` (`lw, lw, add, sw, beq, beq`).

## 1. Clock period: component-delay budget

Delays given in the handout: instruction/data memory = 200 ps, register file = 100 ps. Assumed gate delay = 0.01 ns = 10 ps.

**Adder / ALU critical path** (not given in the handout, derived here): the `+`/`-` operators are modeled as a simple ripple-carry adder. A full adder's carry-out depends on its carry-in through one level of AND-OR logic (the `A xor B` term is precomputed in parallel), so the carry chain costs 2 gate delays per bit. For 32 bits:

```
32 bits x 2 gates/bit x 10 ps/gate = 640 ps   (carry chain)
                          + 1 gate            (final sum XOR)
                          = 650 ps            (adder/subtractor)
```

The ALU also has to select between AND/OR/ADD/SUB/SLT (about 3 levels of 2:1 muxes), so:

```
ALU critical path ~= 650 ps + 3 x 10 ps = 680 ps
```

This assumes a simple ripple-carry adder; a carry-lookahead or carry-select adder would shorten it considerably.

### Pipeline clock period (slowest single stage)

| Stage | Delay |
|-------|---------|
| IF    | 200 ps  |
| ID    | 100 ps  |
| EX (ALU)  | **680 ps** (critical stage) |
| MEM   | 200 ps  |
| WB    | 100 ps  |
| **Clock period = max(stages)** | **680 ps** |

The ALU is far slower than every other stage. It is the single biggest factor in this design's clock period.

## 2. Baseline cycle count (predict-not-taken)

The benchmark loop (`beq $1,$1,-24`) repeats forever, so the steady-state cycle count per iteration was measured directly from consecutive `PC=0` points in the simulation after reset.

| Cycles per 6-instruction iteration | CPI  |
|:---:|:---:|
| 9   | 1.50 |

The 3 extra cycles per iteration (compared with the ideal 6 cycles at CPI = 1) come from two hazards that this loop hits in **every iteration**:

- **1 stall cycle**: `add $1,$2,$3` needs `$3`, but the `lw $3,1` right before it has not loaded the data yet (load-use hazard), so `hazard_detection_unit` stalls for 1 cycle.
- **2 flush cycles**: `beq $1,$1,-24` is always taken (a self-comparing loop test). Under static predict-not-taken the branch is only resolved at the end of EX, so the 2 younger instructions already fetched are flushed.

(Verified directly in the simulation trace: `stall=1` is asserted while `00430820` (add) is in ID and `8c030001` (lw $3) is in EX; `br_taken=1` is asserted while `1021fffa` (beq $1,$1,-24) is in EX.)

## 3. CPU execution time

```
CPU time = cycles/iteration x clock period
```

| Cycles | Clock period | Time per iteration |
|:---:|:---:|---:|
| 9   | 680 ps  | 6120 ps |

For comparison, a completely hazard-free instruction stream on the same pipeline (CPI = 1, no stalls or flushes) would take 6 cycles x 680 ps = 4080 ps per iteration: an **ideal CPI of 1.0**, against the measured 1.50.

## 4. Conclusion

This *particular* benchmark loop is small and hazard-dense (a load-use dependency and a taken branch in just 6 instructions), so stalls and flushes add 0.5 to the ideal CPI of 1.0. It is a concrete, measured example of how far hazards alone can erode a pipeline's throughput from its CPI = 1 limit, even with the clock period unchanged. A longer program with fewer hazards would get closer to 1.0.

This is also the biggest lever for further improvement: the branch misprediction penalty (2 cycles here) and the load-use stall (1 cycle) are exactly what better branch resolution and forwarding/scheduling address. That work is tracked in `docs/improvement.md`, and §5 shows the result of pulling the first of those levers.

## 5. After adding branch prediction (update)

`branch_predictor.sv` (a 64-entry, tag-checked BTB with one 2-bit saturating counter per entry) replaces the static predict-not-taken scheme above. It was measured with `verilog/pipeline/mips_pipeline_branch_predictor_tb.sv`, which runs the same benchmark loop for 11 iterations and reports cycles and mispredictions per iteration. (This data was captured *before* the data cache in §6 existed. §6 explains why iteration 1 takes longer today; the branch-prediction conclusions are unaffected.)

```
iteration 1:  9 cycles, 1 mispredict   <- cold table, counter still 0->1
iteration 2:  9 cycles, 1 mispredict   <- counter 1->2, now predicts taken
iteration 3:  7 cycles, 0 mispredicts  <- and from here on...
iteration 4-11: 7 cycles, 0 mispredicts, every time
```

The 2-bit counter has to see exactly 2 taken outcomes before it crosses into "predict taken" (0 -> 1 -> 2, where bit[1] set means "predict taken"), so the first two iterations still pay the full 2-cycle misprediction penalty (9 cycles, as before). From iteration 3 on, the branch penalty is **completely eliminated**, and the steady state drops from 9 to **7 cycles/iteration**. The 1 remaining extra cycle (compared with the hazard-free ideal of 6) is the load-use stall on `add $1,$2,$3`, which branch prediction was never meant to fix.

Recomputing the execution time from §3 with the new steady-state count (the clock period stays at 680 ps, since a 64-entry tag-checked lookup is assumed to take far less than the 680 ps ALU path):

| Version | Cycles | CPI  | Clock period | Time per iteration |
|---------------------------|:---:|:---:|:---:|---:|
| Before the predictor (predict-not-taken) | 9 | 1.50 | 680 ps  | 6120 ps |
| After the predictor (steady state)       | 7 | 1.17 | 680 ps  | **4760 ps** |

CPI drops from **1.50 to 1.17** (a 1.29x speedup), and the only remaining gap to the hazard-free limit of 1.0 is the load-use stall. The cycle counts are simulated before/after figures, not estimates: same benchmark, same clock period, and only the branch-handling strategy changed.

## 6. After adding the data cache / structural hazard (update)

`data_cache.sv` (8 lines, direct-mapped, 1 word per line, write-through + update-on-hit for stores, `MISS_LATENCY=3` stall cycles per read miss) now sits in front of `data_mem.sv`. A miss is this project's first real **structural** hazard: PC, IF/ID, ID/EX and EX/MEM all freeze (a hold, not a bubble; see `docs/design_notes.md` #10) until the cache reports ready. It was measured with `mips_pipeline_memory_stall_tb.sv` (same benchmark, with the §5 branch predictor in place):

```
iteration 1: 15 cycles, 6 mem-stall cycles  <- both lw's are compulsory misses (3 stalls each)
iteration 2:  9 cycles, 0 mem-stall cycles  <- both addresses now cached - all hits
iteration 3-11: 7 cycles, 0 mem-stall cycles, every time
```

Compared with the branch-predictor run in §5: iteration 1 is now 15 instead of 9, because it pays 6 cache-miss stall cycles *on top of* the 2-cycle misprediction penalty. Iteration 2 drops to 9 (the cache is warm, but the predictor's counter still needs one more taken outcome), and from iteration 3 on it is the familiar 7.

**The steady-state CPI is unchanged at 1.17.** That is the honest, slightly counterintuitive finding here, not a flaw. The benchmark's whole load working set is 2 words (`mem[0]`, `mem[1]`), which fit easily even in an 8-line cache and are never evicted (nothing else in the program loads into those lines), so after one cold pass there are no more misses. The cache's real, measured cost is a **one-time cold-start penalty** of 6 cycles; the first iteration takes 15 cycles instead of the eventual 7, with the other 2 coming from the misprediction. Seeing a *sustained* structural-hazard cost would take a program that actually thrashes the cache (a larger, less repetitive working set); this is noted as a follow-up in `docs/improvement.md`.

## Cumulative summary

| Stage | Cycles/iteration (steady state) | CPI | Time/iteration |
|---|:---:|:---:|---:|
| Predict-not-taken (§2) | 9 | 1.50 | 6120 ps |
| + branch predictor (§5) | 7 | 1.17 | 4760 ps |
| + data cache (§6; steady state unchanged, 6 extra cold-start cycles once) | 7 | 1.17 | 4760 ps |

The CPI improvement from 1.50 to 1.17 comes entirely from better branch handling. For the reasons given in §6, the data cache's effect on *this* benchmark is a one-time cold-start cost rather than a steady-state change. Closing the remaining 0.17 CPI gap to the ideal 1.0 would require tackling the load-use stall directly; see `docs/improvement.md`.
