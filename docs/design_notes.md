# Design Notes

This document briefly explains the reasons behind the less obvious design decisions in this project, written as short decision records (what was decided / alternatives considered / why this one) rather than restating the spec. The code and comments say *what* it does; this document says *why*, which is the part a diff cannot show.

## 1. Full 32-bit MIPS instead of the lab manual's literal 8-bit toy datapath

**Decision:** use a 32-bit datapath, 32 registers and the standard MIPS opcode/funct encodings throughout.

**Alternative considered:** the handout's base spec is an 8-bit datapath with 8 registers, which is easier to build and fully satisfies the assignment as written.

**Why:** with real MIPS encodings, what is learned here (and the data in `docs/performance_analysis.md`) transfers directly elsewhere, while an 8-bit toy encoding only means something within this one assignment. It also happens to satisfy the "make it 32-bit" bonus of Labs #2/#3 for free.

## 2. Word-addressed memory instead of byte addressing with `>>2`

**Decision:** `instr_mem`/`data_mem` are indexed directly with `PC[9:2]` / `ALUResult[7:0]`. For data memory, the low address bits simply *are* the word index, and no shifter is needed anywhere in the memory path.

**Alternative:** byte-addressed memory with an internal `/4`, closer to how the real MIPS spec defines memory.

**Why:** this ISA subset only ever accesses memory in whole words (`lw`/`sw`), so byte addressing would add nothing but a shifter and a misalignment case that never arises in practice. It also matches the example MIF files in the lab manual, whose addresses are listed as `00, 01, 02...` rather than `00, 04, 08...`.

## 3. Same-cycle write-through bypass inside the register file

**Decision:** if `write_reg == read_reg` and a write is happening on this edge, the read port returns the *new* value, not the old one.

**Alternative:** a plain "read old value" register file (correct for a single-cycle design, where this situation never really arises).

**Why:** in a pipeline, a WB-stage write and an ID-stage read happen in the same cycle and may legitimately target the same register (e.g. an instruction reading `$1` three instructions after the one that writes it). Without the bypass, the read would return a stale value that appears to lag by one cycle, a bug that is easily missed in simulation if the test program does not happen to hit it.

## 4. Branches resolve at the end of EX, not in ID or MEM

**Decision:** `beq` is decided from the ALU's `zero` flag at the EX/MEM boundary. If the fetch path turns out to be wrong, the 2 younger instructions in the pipeline are flushed.

**Alternatives considered:**
- Resolve in ID with a dedicated comparator: only 1 instruction to flush, but it needs new hardware (a second comparator that duplicates what the ALU does one stage later anyway).
- Resolve in MEM (the simplest textbook version): no new hardware, but 3 instructions to flush.

**Why:** in EX the comparison result already exists (the ALU's `zero` flag falls out of the `sub` performed for `beq`), so no extra logic is needed, and it is one stage earlier than the "do nothing extra" MEM version. It is the option that flushes the fewest instructions without adding hardware. For what the 2-cycle flush actually costs in a hazard-dense loop, see the measurements in `docs/performance_analysis.md`.

## 5. Jumps resolve in ID, one stage earlier than branches

**Decision:** `j` computes its target and takes effect directly in ID (flushing only 1 cycle), rather than waiting for EX like `beq`.

**Why:** a jump target never depends on a register value; it is purely the immediate field combined with the current PC, so there is nothing to wait for. Since the result is known this early, resolve it as early as possible. That needs no new hardware (the shift and concatenation were needed anyway) and buys a smaller flush penalty than a branch.

## 6. Overflow traps only for arithmetic instructions, never for lw/sw/beq

**Decision:** at this stage the exception unit fired only for `alu_op == R-type`, even though the `lw`/`sw` address addition and the `beq` comparison subtraction use the very same ALU and could also set the overflow flag. (`addi` was added to the trapping set later; see #12.)

**Why:** this matches real MIPS semantics. Address calculations and branch comparisons are expected to use the full 32-bit range as part of their normal operation, and trapping on them would crash ordinary programs for no reason. Only instructions whose *whole purpose* is signed arithmetic should trap when that arithmetic overflows.

## 7. Hazard detection compares register numbers only, regardless of instruction type

**Decision:** the load-use check unconditionally compares `ID/EX.RegisterRt` with the `rs`/`rt` fields of `IF/ID`. It does not first check whether the opcode in ID really uses `rs`/`rt` as source registers (the address bits of a `j`, for example, are not register numbers at all but may happen to match).

**Why:** this is the classic simplification, and its failure mode is one-sided and self-correcting: a false match costs at most one extra stall cycle, but a real hazard is never missed. Since a false match clears itself in the next cycle (the suspicious `ID/EX` entry moves on regardless), precision is not worth the extra opcode-checking logic.

## 8. The branch predictor carries only 1 bit down the pipeline, not the target address

**Decision:** `predicted_taken` (1 bit) travels with the instruction through `if_id_reg`/`id_ex_reg`. The predicted *target* is used once, combinationally, at fetch and is not passed further. Misprediction recovery always redirects using the `branch_target_ex` just computed for this instruction, never a stored and possibly stale value.

**Alternative:** also carry the full 32-bit predicted target, in case the target itself, and not just the direction, needs to be re-verified.

**Why:** the target in a BTB entry is fixed for each static instruction. If the tag matches, the entry was, by design, *necessarily* trained by this same branch, so its stored target cannot differ from the one computed now. Passing 1 bit instead of a further 32 through two pipeline registers is a real saving with no loss of correctness: the direction check (`predicted_taken != actual_taken`) is sufficient, because the real redirect target is always recomputed from `branch_target_ex`.

## 9. The BTB tag covers the full address rather than a realistic partial tag

**Decision:** the index and tag bits of `branch_predictor.sv` together cover the *whole* address (`addr[31:2]`), instead of using a smaller tag to save area as a real chip would.

**Why:** with a small INDEX_BITS (6, i.e. 64 entries) and full tag coverage, two different PCs can still map to the same physical slot (and evict each other), but the tag check guarantees that an entry taken over by another address is only ever reported as a clean miss (predict not-taken, the safe fallback) and never as a false hit. A more "realistic" narrow tag would occasionally give false hits (rare, and usually accepted as a small accuracy loss in real CPUs), which would make this correctness property much harder to state so simply. Full tag coverage costs nothing in simulation and makes the guarantee watertight: this predictor can only fail *in the safe direction* (missing a chance to predict taken), never in the dangerous one (a bogus predicted target).

## 10. A structural memory stall freezes several registers, not just one

**Decision:** a data cache miss (`mem_stall` in `mips_pipeline.sv`) makes `if_id_reg`, `id_ex_reg` and `ex_mem_reg` all **hold** (freeze, keeping their contents), along with the PC. Holding is a new capability for the ID/EX and EX/MEM registers, because earlier hazards could be handled there with `flush` (inserting a bubble). Only `mem_wb_reg` receives a bubble.

**Alternative:** reuse the existing `flush` path everywhere, the way a load-use stall already bubbles `id_ex_reg`.

**Why:** the stuck instruction is in MEM, being driven by the output of `ex_mem_reg`. If `ex_mem_reg` were bubbled instead of held, the retry presented to the cache in the next cycle would be a nop rather than the original miss, and the access would be wrongly abandoned. And if `id_ex_reg`/`if_id_reg` kept *advancing* while `ex_mem_reg` was frozen, the instruction queued behind the stuck one would be silently overwritten before it ever reached MEM, i.e. an instruction would be lost, not merely delayed. A structural hazard has no harmless "empty" instruction to insert upstream, as a control hazard does (there a bubble replaces work that should not happen; here every upstream instruction still has real, unfinished work). So for everything upstream of the stuck resource, holding rather than flushing is the only correct choice. `mem_wb_reg` is the exception: nothing completes MEM this cycle, so a bubble there is not just safe but correct, because there is nothing valid to pass to WB.

This also dictates that hold takes priority over flush inside `if_id_reg` and `id_ex_reg`. Otherwise a branch misprediction in the same cycle (`flush_ifid`/`flush_idex`) could flush an instruction that the structural stall needs to preserve. See the priority comments in `mips_pipeline.sv`: a memory stall outranks everything, including exceptions.

## 11. Data cache: 1-word blocks, write-through, no-write-allocate

**Decision:** `data_cache.sv` caches individual words (not multi-word cache lines). Writes go straight to the backing store and update a line only if it is already cached (a write never allocates a new line), and only *reads* can stall the pipeline.

**Alternatives:** multi-word blocks (needing burst-fill logic on a miss), write-back with dirty bits (needing write-back logic on eviction), or write-allocate (a store miss would also have to stall to fetch the line).

**Why:** each of these adds real complexity (a burst state machine, dirty tracking, store-induced stalls) without changing what is being demonstrated: that a structural hazard really exists and that the pipeline control freezes correctly around it. A 1-word block is the smallest form of a "cache line" that still has real tag/valid/hit checks and a real miss latency. Write-through avoids write-back handling entirely. No-write-allocate keeps store timing trivial (always 1 cycle, exactly as before the cache was added), so the *whole* structural-stall story lives in one place (read misses), which is easier to reason about and to verify.

## 12. addi has its own alu_op, different from lw/sw

**Decision:** `addi` decodes to `alu_op = 3'b101` (its own code), even though the actual ALU operation is identical to that of `alu_op = 3'b000` used by lw/sw (both end up as `alu_ctrl = 010`, a plain add).

**Alternative:** let `addi` share `3'b000`, since the ALU does the same thing.

**Why:** a real MIPS `addi` traps on signed overflow, just like `add`, but the lw/sw address calculation must never trap (addresses legitimately use the full 32-bit range; that is normal operation, not an error). Both are "an addition", and the exception unit can only tell them apart through `alu_op`, so if they shared a code there would be no way to make one trap without the other. A separate code costs one line in the `alu_control.sv` case statement and keeps "what does the ALU compute" and "should this trap" as two independent questions.

## 13. A jr that resolves in ID like j can flush itself while stalled

> Historical note: `jr` no longer resolves in ID (see #15), but the `!stall` gate described here is still in place for the remaining jumps.

**Decision:** `jump_taken_id` (which flushes the wrong-path instruction fetched speculatively and redirects the PC) is gated with `!stall`: `jump_taken_id = jump_id && !stall`.

**The bug this fixed:** `jr`'s own `jump` control signal was asserted combinationally the moment it was decoded in ID, even in a cycle where the hazard-detection stall (for a `jr` reading an `rs` still in flight) *also* fired for the same instruction. Without the `!stall` gate, the jump signal would flush `if_id_reg` in that cycle. By design, `flush` has priority over `stall` in `if_id_reg` (so that a genuine control-hazard flush is not blocked by an unrelated stall), so `jr` would flush itself out of ID before the stall had a chance to keep it there, and would be silently dropped instead of retried. This was only caught by a deliberately nasty test (`jr $ra` immediately after the `jal` that writes `$ra`, with nothing in between; the same program now lives in `mips_pipeline_ras_return_tb.sv`). The "normal" ISA-extension demo never hit the bug, because its `jal`/`jr` pair is further apart.

**Why the fix is safe for non-`jr` jumps (`j`/`jal`):** those jumps never depend on a register value, so `hazard_detection_unit` has almost no reason to stall them, and `stall` is nearly always 0 in their ID cycle. In the rare case where `stall` is falsely 1 for one of them (the known imprecision of the load-use check, see #7: it compares register-number bit patterns without checking the opcode in ID), the jump simply waits one more cycle and then resolves normally. That costs a cycle but adds no risk.

## 14. funct=000000 must decode to a no-op, not an illegal instruction

**Decision:** the R-type funct decode in `control_unit.sv` explicitly lists `funct == 000000` as a recognized case (sent down the same harmless ALU path as add/sub etc.), separate from the 5 real arithmetic/logic functs and `jr`.

**The bug this fixed:** adding illegal-instruction detection (`docs/improvement.md` #4) meant adding a `default: illegal = 1` to the R-type funct decode, covering everything not explicitly recognized. But `32'h00000000` (opcode=0, funct=0) is this whole project's convention for a nop/bubble/unfilled memory word: every flushed pipeline register and every unused instruction memory location is exactly this word. Nor is that an arbitrary choice: `funct=000000` is the real MIPS `sll`, and `sll $0,$0,0` (the all-zero word) is what official MIPS assemblers emit for `nop`. Without recognizing it explicitly, the very first bubble in the pipeline would trigger the new illegal-instruction trap. All the regression tests at the time (branch predictor, memory stall, ISA extension, jr hazard) failed together the moment detection was added, because bubbles are constant background traffic in a pipelined design, not a rare corner case. The lesson: a "trap on anything unrecognized" rule has to account explicitly for your own bubble/reset convention, because that pattern occurs far more often than any real instruction.

## 15. jr moved from "resolve in ID with a stall" to "predict in IF, verify in EX"

**Decision:** a small return-address stack (`return_address_stack.sv`) is pushed by `jal` and peeked/popped when a `jr` is seen in IF, mirroring call/return pairs. `jr` no longer has special handling in `control_unit.sv` or `hazard_detection_unit.sv`, and it no longer resolves in ID. It flows through the pipeline like an ordinary instruction with no side effects and is verified in EX by comparing the RAS prediction with `alu_op1_ex` (the forwarded $rs value that every other instruction already uses as its first ALU operand). A mismatch (or no prediction at all) is handled exactly like a branch misprediction: flush the 2 younger instructions and redirect to the real target.

**Alternative (the original design):** `jr` read `$rs` directly in ID and resolved immediately, like `j`. Since ID has no forwarding network, `hazard_detection_unit.sv` needed a dedicated stall condition for the case where `$rs` was still in flight in EX/MEM (the jr-hazard stall mentioned in `docs/improvement.md`).

**Why change:** the old stall was a real, measurable cost for every `jr` whose producing instruction had not yet reached WB, and a `jr` right after a `jal` paid it every time. With verification moved to EX, the existing forwarding_unit (which already drives `alu_op1_ex` for every instruction) solves the problem for free: no new forwarding logic and no stall, because `jr` simply keeps flowing down the pipeline on the RAS's guess instead of getting stuck in ID. A wrong or missing RAS entry costs a 2-cycle flush, the same as any mispredicted branch. It is never a correctness problem, only a missed opportunity.

**Why the BTB (branch_predictor.sv) can never legitimately hit on a jr's address:** the BTB tag covers the whole address (see #9), and it is trained only when `update_en` is asserted, which requires `branch_ex`; that is, only addresses that decoded as `beq`/`bne` are ever trained. Each address in this design holds the same instruction for the whole run, so an address holding a `jr` was never a branch and never trained, and can only report a clean miss. That is why the IF prediction mux can safely check the RAS hit (`ras_hit_if`) before the BTB (`predict_taken_if`) without worrying about which one "should" win for the same address: there is never a conflict.

**Push/pop gating:** pushes and pops are both suppressed during a structural `mem_stall` (which freezes IF/ID in every cycle it is active). Without this, the same push or pop would repeat in every frozen cycle instead of happening once. They are also suppressed whenever the pushing `jal` or the popping fetch is itself on a path about to be flushed by an older, already resolved control event (`combined_mispredict_ex`/`exception_ex` for a push, `flush_ifid` for a pop). Otherwise a wrong-path instruction that merely looks like a `jal`/`jr` could corrupt the stack and affect a later, unrelated instruction that was fetched correctly.

**Saturating depth instead of unbounded growth:** when a push arrives with the stack full, `return_address_stack.sv` overwrites the top entry rather than growing beyond `DEPTH`. If recursion goes deeper than that, the predictions for the excess depth simply degrade to "resolved like an unpredicted jump". It is never a correctness problem, because EX always re-verifies, no matter how the prediction was made (or whether one was made at all).
