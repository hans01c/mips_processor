# Improvement Backlog

A running list of design and development directions for this project, beyond the strict requirements of Labs #2/#3. There is no schedule; items get picked up as time allows. For the measured baselines behind these improvements, see `docs/performance_analysis.md`.

## 1. Branch prediction (predict-not-taken → dynamic predictor): done

Before: predict-not-taken. Branches were only resolved at the end of EX, so every taken branch cost a 2-cycle flush (`beq $1,$1,-24` in the benchmark loop is taken in every iteration, so this was a real, measured cost).

Done: `verilog/pipeline/branch_predictor.sv`, a 64-entry tag-checked BTB with a 2-bit saturating counter per entry. IF speculatively fetches from the predicted target; EX verifies the guess, flushes only on a real misprediction, and retrains on every resolved branch. Measured with `mips_pipeline_branch_predictor_tb.sv`: warm-up takes 2 mispredictions, after which the steady state drops from 9 to 7 cycles per iteration, i.e. **CPI 1.50 → 1.17, a 1.29x speedup** (see `docs/performance_analysis.md` §5). The remaining 1-cycle gap to the 6-cycle ideal is the load-use stall, unrelated to branches or memory structure. Nothing in this backlog targets it yet; fixing it would require getting (or forwarding) load data earlier, or a deeper pipeline that hides memory latency behind other useful work.

Possible follow-ups: a global or 2-level predictor for programs whose branch patterns are less trivially repetitive, or exposing the BTB hit rate as a top-level debug output.

## 2. ISA extension: done

Before: only R-type (add/sub/and/or/slt), lw, sw, beq and j. No immediate arithmetic (`addi`/`andi`/`ori`), no `bne`, and no function-call support (`jal`/`jr`).

Done: `addi`, `andi`, `ori`, `bne`, `jal`, `jr`, all with the real standard MIPS encodings (`common/control_unit.sv` now also takes `funct` as an input, to tell `jr` apart from the other R-type instructions sharing its opcode). Along the way:
- `alu_op` was widened from 2 to 3 bits (`common/control_unit.sv`/`alu_control.sv`) so that `andi`/`ori` get their own ALU operations instead of being forced into an existing code with the wrong result.
- `andi`/`ori` use the new `zero_extend.sv` instead of `sign_extend.sv`. Real MIPS zero-extends the immediates of logical operations; sign extension would be wrong whenever bit 15 is 1.
- `addi` has its *own* alu_op (different from lw/sw), so that it traps on overflow like the real MIPS `addi` while lw/sw address calculations still never trap.
- `jal`/`jr` introduced a new kind of hazard. `jr` resolved in ID by reading `rs` (like `j`'s target, but from a register instead of an immediate), and ID has no forwarding path, so `hazard_detection_unit.sv` gained a second stall condition (alongside the load-use one) for the case where `rs` was still in EX or MEM. (Item 5 later removed this stall.) This also exposed a bug: the EX/MEM forwarding path assumed the producing instruction's result is always in `alu_result_mem`, which is wrong for `jal` (its result is the link address, not the ALU output). The fix is to forward `is_jal_mem ? link_addr_mem : alu_result_mem`.

Verification: `mips_pipeline_isa_extension_tb.sv` runs a real function call (`jal` to a function that uses the caller's registers, then `jr` back), plus an `ori` immediate with bit 15 deliberately set (so a zero- vs. sign-extension mistake shows up as wrong upper 16 bits). All 5 register checks pass ($2, $3, $4, $5 and $ra match the hand-computed values exactly), and the 5 testbenches that existed at the time kept passing (zero regressions).

The jr-hazard stall path also got its own adversarial test: `jr $ra` immediately after the `jal` that writes `$ra`. (The ISA demo above does not really exercise this stall, because its `jal` and `jr` are further apart.) It was worth writing: the first run caught a real bug, where `jr`'s own `jump` signal flushed it out of ID before the stall could keep it there (flush has priority over stall in `if_id_reg`, so the ungated jump signal won the race). The fix was to gate `jump_taken_id` with `!stall`; see `docs/design_notes.md` #13. After the fix, the stall fired exactly once and `$ra`/`$6` were correct. That test program has since become `mips_pipeline_ras_return_tb.sv` (item 5).

## 3. Structural hazard: non-ideal memory: done

Before: instruction and data memory were ideal single-cycle arrays. Structural hazards were the one hazard class the design never had to deal with.

Done: `verilog/pipeline/data_cache.sv`, an 8-line direct-mapped cache in front of `data_mem.sv` (1 word per line; stores are write-through + update-on-hit, so only load misses stall), with a penalty of `MISS_LATENCY=3` cycles per read miss. On a miss, `mips_pipeline.sv` freezes PC/IF-ID/ID-EX/EX-MEM (a hold, not a bubble; see `docs/design_notes.md` #10) and inserts bubbles into MEM/WB, so no in-flight instruction is ever lost while the pipeline waits. Measured with `mips_pipeline_memory_stall_tb.sv`: iteration 1 pays a 6-cycle cold-start penalty (both benchmark loads are compulsory misses), after which the cache never misses again on this benchmark (see `docs/performance_analysis.md` §6). **The steady-state CPI stays at 1.17**, because the benchmark's entire load working set (just 2 words) fits easily in the cache and is never evicted. That is an honest result, not a bug: a cache pays off through *misses avoided on reuse*, and this benchmark has almost no working set to reuse imperfectly.

Possible follow-up: a benchmark whose working set is larger than 8 cache lines (or that cycles through more addresses) would produce real conflict/capacity misses and a *sustained* structural-hazard cost, worth measuring in the same way.

## 4. Completing exception handling: done

Before: only arithmetic overflow trapped (the Lab #3 section 5.4 bonus), and the demo handler just spun forever; there was no way to return from an exception.

Done: illegal-instruction detection in `common/control_unit.sv` (an unrecognized opcode, or an R-type funct outside the known set), feeding the same `exception_ex` mechanism that overflow already used (same flush, same write suppression, same EPC/Cause latching, plus a new `CAUSE_ILLEGAL` code and an `illegal` field carried from ID to EX through `id_ex_reg.sv`). A real `eret` instruction was also added (the actual MIPS encoding `32'h42000018`, opcode 010000). It resolves in ID like a jump with target `EPC+4`, i.e. execution resumes at the instruction after the one that trapped, and it clears Cause back to "none".

Misaligned-memory-access detection was deliberately **not** added. This design is addressed by word index, not by byte address (see `docs/design_notes.md` #2), so checking the low 2 address bits for alignment corresponds to nothing real here. It would be an invented "is this word index a multiple of 4" check to tick a box, not a meaningful hardware condition. It would only make sense after a real switch to byte addressing, and design note #2 explains why that was not done.

Verification: `mips_pipeline_exception_completion_tb.sv`. An unrecognized opcode traps (Cause shows `CAUSE_ILLEGAL`, EPC equals the address of the trapping instruction itself), `eret` in the handler resumes at exactly EPC+4, and Cause clears back to `CAUSE_NONE`. All checks pass.

**This change exposed a serious regression worth calling out.** Making the R-type funct decode "trap on anything unrecognized" also made `funct=000000` trap, a case nobody had listed, and `32'h00000000` (opcode=0, funct=0) is what this *entire project* uses for nops, bubbles and unfilled memory; every flushed pipeline register holds it. The moment the change went in, all the other test files failed at once (branch predictor, memory stall, ISA extension, jr hazard), about as loud an alarm as a regression can raise. The fix was to recognize `funct=000000` explicitly as a no-op (it is the real MIPS `sll`, and `sll $0,$0,0` is the official MIPS nop encoding, not an arbitrary choice). See `docs/design_notes.md` #14.

## 5. Return-address stack for jr: done

Before: `jr` resolved in ID by reading `$rs` straight from the register file, the same idea as `j`'s target but from a register. ID has no forwarding network, so `hazard_detection_unit.sv` needed a dedicated stall condition for when `$rs` was still in EX/MEM. That was a real, measurable cost for every `jr` close behind the instruction computing its target (a `jr` right after a `jal` paid it every time).

Done: `verilog/pipeline/return_address_stack.sv`, an 8-entry LIFO. `jal` pushes its return address when it resolves in ID, and a `jr` seen in IF peeks/pops it (decoded directly from the raw fetched word: opcode/funct sit at fixed bit positions, so there is no need to wait for `control_unit` to decode the same instruction in ID). `jr` now needs no special control-unit or ID-stage handling at all. It flows through the pipeline like an ordinary instruction with no effect and is verified in EX by comparing the RAS prediction with `alu_op1_ex` (the forwarded `$rs` value already computed as every other instruction's first ALU operand). A mismatch (or no prediction at all) is handled exactly like a branch misprediction: flush the 2 younger instructions and redirect to the real target. A wrong RAS guess therefore costs at most as much as an unpredicted jump and can never cause a correctness bug. For the full rationale (how push/pop are gated against structural stalls and wrong-path flushes, the saturating-depth behavior, and why the BTB should never legitimately hit on a `jr` address), see `docs/design_notes.md` #15.

Verification, with two dedicated testbenches:
- `mips_pipeline_ras_return_tb.sv`: exactly the adversarial case that used to force the jr-hazard stall (`jr $ra` immediately after the `jal` that writes `$ra`, with nothing in between). It confirms that the stall is completely gone (`stall_count=0`) and that the first resolution has no misprediction: the RAS prediction is in place before `$ra` has even reached WB. (The program then loops, jumping back to the same static `jr` with no new `jal` in between. The RAS cannot help a second time, because it only remembers what was actually pushed. Once the stack has drained, those repeats *do* mispredict, falling back to the cost of an unpredicted jump. This is expected behavior, not a regression, and the test holds only the first resolution to the zero-cost standard.)
- `mips_pipeline_ras_mispredict_tb.sv`: deliberately makes the RAS guess wrong (the program modifies `$ra` after the `jal` and before the `jr`, as when computing a jump-table-like offset), forcing exactly one misprediction. It confirms that the wrong-path instruction the stale RAS guess pointed to never commits, and that the pipeline ends up at the real, freshly computed target. In other words, a wrong guess degrades gracefully and does not corrupt execution.

The benchmark program itself (`lw,lw,add,sw,beq,beq`) contains no `jal`/`jr`, so the RAS has no effect on the headline CPI numbers in `docs/performance_analysis.md`. The improvement is real but only visible in programs with actual function calls, which is exactly what the two testbenches above isolate and measure directly (stall/mispredict counts rather than benchmark CPI).

## 6. FPGA synthesis (stretch goal): to do

Current state: simulation only. The design has never been synthesized into a real gate-level netlist or timing report.

Direction: run it through Yosys, or through Quartus for a Cyclone V board (see `docs/de1soc_bringup.md` for a DE1-SoC guide), to get real gate-count/timing numbers and replace the hand-estimated gate delays in `docs/performance_analysis.md` with actual synthesis results.
