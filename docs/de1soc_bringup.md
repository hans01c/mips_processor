# DE1-SoC Bring-up Guide (from Scratch)

How to take the 5-stage pipelined CPU in `verilog/pipeline/mips_pipeline.sv` from simulation only to running on a real Intel/Altera **DE1-SoC** board, step by step. The goal is to establish the shortest path to something that works first; the details (SignalTap debugging, timing closure) come in later sections.

> **Status:** this is a plan. None of these steps have been carried out on hardware yet, and the `verilog/board/` files mentioned below do not exist yet.

The order below is "make it work first, then make it good": verify one very small thing at each step before stacking the next on top, rather than wiring up the whole pipeline at once only to find a wrong pin.

## Contents

- [Board and chip](#board-and-chip)
- [Required software](#required-software)
- [Step 0: Blink an LED (toolchain smoke test)](#step-0-blink-an-led-toolchain-smoke-test)
- [Step 1: Create the Quartus project and add sources](#step-1-create-the-quartus-project-and-add-sources)
- [Step 2: Write a board-level top wrapper](#step-2-write-a-board-level-top-wrapper)
- [Step 3: Pin assignment](#step-3-pin-assignment)
- [Step 4: Compilation and timing analysis](#step-4-compilation-and-timing-analysis)
- [Step 5: Program the board](#step-5-program-the-board)
- [Step 6: On-chip debugging with SignalTap](#step-6-on-chip-debugging-with-signaltap)
- [Pitfalls specific to this design](#pitfalls-specific-to-this-design)
- [Suggested bring-up order](#suggested-bring-up-order)

## Board and chip

The FPGA on the DE1-SoC is an Intel/Altera **Cyclone V SoC**, part number `5CSEMA5F31C6` (the SoC version, with a dual-core ARM Cortex-A9 HPS; the HPS is not used at all here, and the board is treated as an ordinary Cyclone V FPGA board). It is not the DE2-115 specified in the original Lab 3 handout and its pinout is completely different, so no pin table from the handout can be copied. The handout's *design idea* (switches select an internal signal, LEDs/7-segment displays show it) still applies fully, and the `ValueSelect`/`InstrSelect`/`MuxOut`/`InstructionOut` interface of `mips_pipeline.sv` follows it.

Board resources used here:

- `CLOCK_50`: on-board 50 MHz oscillator, single-ended.
- `KEY[3:0]`: 4 push buttons, normally high, low when pressed (treat them as needing debouncing, see below).
- `SW[9:0]`: 10 slide switches.
- `LEDR[9:0]`: 10 red LEDs.
- `HEX0` to `HEX5`: 6 seven-segment displays (common anode; a segment lights when driven low).

## Required software

1. **Quartus Prime** (the free Lite edition is enough), in a version whose installer lists Cyclone V device support. Recent versions ship device families as separate device packages, so remember to select Cyclone V during installation rather than installing only the tool itself.
2. **USB-Blaster II driver.** The DE1-SoC has USB-Blaster II circuitry on board. After connecting USB, Windows needs a driver (included in the Quartus installation directory); Linux needs a udev rule so that non-root users can access the USB device, plus a running `jtagd`.
3. Keep the existing Icarus Verilog simulation flow as the first gate, where the logic is verified in software. **For any change headed for the board, run the relevant testbenches in `verilog/pipeline/` before touching Quartus**, and do not mix the two kinds of debugging.

## Step 0: Blink an LED (toolchain smoke test)

Before touching `mips_pipeline.sv`, confirm that the path "create a Quartus project → compile → program the board" works at all. Otherwise, if the CPU does nothing later, there is no way to tell whether the design is wrong or some step in the flow was misconfigured.

Write a minimal clock divider (divide `CLOCK_50` down to a visible frequency to drive `LEDR[0]`), create a brand-new small Quartus project containing only that module, and go through the complete flow once (create project → assign pins → compile → program). Only when the LED really blinks is the toolchain itself known to be good, so that later problems can be searched for in the design alone.

## Step 1: Create the Quartus project and add sources

1. `File > New Project Wizard`; choose Family **Cyclone V** and Device **5CSEMA5F31C6** (the exact part on the DE1-SoC; the Cyclone V parts on DE0/DE10 boards are different, so be careful not to pick the wrong one).
2. Add the sources (`Project > Add/Remove Files`):
   - All of `verilog/common/*.sv` (`pc.sv`, `register_file.sv`, `alu.sv`, `alu_control.sv`, `control_unit.sv`, `instr_mem.sv`, `data_mem.sv`, `sign_extend.sv`, `zero_extend.sv`, `shift_left2.sv`, `mux2.sv`).
   - Every `.sv` in `verilog/pipeline/` **except `*_tb.sv`**: `mips_pipeline.sv`, `if_id_reg.sv`, `id_ex_reg.sv`, `ex_mem_reg.sv`, `mem_wb_reg.sv`, `hazard_detection_unit.sv`, `forwarding_unit.sv`, `branch_predictor.sv`, `return_address_stack.sv`, `data_cache.sv`.
   - Do **not** add the 8 `*_tb.sv` testbenches. They are simulation-only; having Quartus synthesize them wastes time at best, and it may mistake one for a candidate top-level entity.
3. Do not rush to make `mips_pipeline` the top-level entity. Its ports (`GClock`/`GReset`/`ValueSelect`/`InstrSelect`/`MuxOut`/...) are logical signals meant for simulation, and none maps directly to a physical board pin, so assigning pins to them would be painful. Write a wrapper first, in the next step.

## Step 2: Write a board-level top wrapper

Add `verilog/board/de1soc_top.sv` (a new file used only for synthesis; it does not need to join the Icarus simulation list). Its job is to translate the board's physical pins into the logical signals `mips_pipeline` expects, without modifying `mips_pipeline.sv` itself. Keeping the CPU core's ports unchanged means the same testbenches can keep verifying the core logic.

What it needs to handle:

- **Clock**: `CLOCK_50` runs at 50 MHz, far too fast for a human to see anything on the LEDs or 7-segment displays. Build a divider that produces a visible `GClock` (roughly 1-4 Hz) for direct observation. For real single-step debugging, add a mode where a `KEY` triggers one cycle manually (see debouncing below). A `SW` can switch between the two modes.
- **Button debouncing**: the buttons are mechanical, so their raw signals can bounce. Wiring one directly to `GReset` is usually tolerable (stretching reset by a few ms does no harm), but a button used as a manual clock would produce several extra cycles per press without debouncing, and behavior would become erratic. Write a simple debounce module (counter + edge detection) first, and route both `GReset` and the manual step clock through it.
- **Input mapping**: `SW[2:0] -> ValueSelect`, `SW[5:3] -> InstrSelect` (the DE1-SoC has 10 switches; the 4 left over can select divided/manual-step mode or serve as other debug switches).
- **Output mapping**: `MuxOut` and `InstructionOut` are both 32 bits, and the board can only display so much at once (6 seven-segment displays = 24 bits, plus 10 bits of `LEDR`). Rather than trying to show everything at once:
  - `HEX0` to `HEX5` show `MuxOut[23:0]` (or use another switch to view the high/low 16 bits separately, depending on what you want to verify first).
  - `LEDR[9:0]` show status flags. The 1-bit signals `BranchOut`, `ZeroOut`, `MemWriteOut`, `RegWriteOut`, `ExceptionOut`, `MispredictOut` and `MemStallOut` fit nicely, one LED per signal, so while debugging you can see at a glance which of them fire.
  - The 7-segment displays need a small `hex_to_7seg` decoder (4 bits to a 7-bit segment pattern; mind the polarity for common anode). This project does not have one yet, so it must be written.

## Step 3: Pin assignment

**Do not type pin names from memory.** Every `PIN_xxx` name and I/O standard (mostly 3.3 V LVTTL/LVCMOS) on the Cyclone V SoC must be checked against Terasic's official documentation. A wrong pin may not raise any error; it may simply never respond or, in the worst case, damage the board. The safest approach:

1. Download the **DE1-SoC System CD** from Terasic's website (or use the disc that came with the board). Its `DE1_SoC_golden_top` example project has a complete `.qsf` with every peripheral (`CLOCK_50`, `KEY`, `SW`, `LEDR`, `HEXn`, etc.) already assigned to the correct pins.
2. In your project, use `Assignments > Import Assignments` to import the assignments from `DE1_SoC_golden_top.qsf` for the signals you use. This requires the wrapper's port names to match the golden top (`CLOCK_50`, `KEY[3:0]`, `SW[9:0]`, `LEDR[9:0]`, `HEX0[6:0]`, ...) so that the import lines up automatically.
3. Check everything visually in `Assignments > Pin Planner`, especially that no pin's I/O Standard was imported with an odd value.

## Step 4: Compilation and timing analysis

`Processing > Start Compilation` runs Analysis & Synthesis → Fitter (place & route) → Assembler → TimeQuest timing analysis in order.

- For the deliberately naive ripple-carry ALU, `docs/performance_analysis.md` estimates a 680 ps critical path from the textbook assumption of 0.01 ns/gate. **That number only makes sense as a hand calculation and must not be taken as a real Fmax.** For the true critical-path delay, look at `Fmax` in the TimeQuest report after the Quartus Fitter has run; that includes actual routing delays and the real cell library.
- After compiling, first check `Fitter Summary` in the Compilation Report (any resource overflow or pin conflicts?) and the `TimeQuest Timing Analyzer` (for the clock domain driving `GClock`, is the `Slack` positive? Positive means timing closes at that clock frequency).
- With the clock divider from step 2, `GClock` runs at only a few Hz and will almost certainly pass (this design's critical path cannot possibly be that slow). Fmax really matters only if you later want to use `CLOCK_50` directly as `GClock`; then check whether Fmax exceeds 50 MHz.

## Step 5: Program the board

1. `Tools > Programmer`; select USB-Blaster as the hardware (board connected over USB and powered on) and the compiled `output_files/de1soc_top.sof` as the file.
2. Tick Program/Configure and press `Start`. This loads the FPGA's SRAM configuration, which **disappears at power-off and is fully reversible**. It is not the same as writing flash memory, so feel free to try as many times as needed.
3. Then look at the board: do the LEDs respond as designed, and do the 7-segment displays show the expected numbers?

## Step 6: On-chip debugging with SignalTap

The `ValueSelect`/`InstrSelect` mechanism (switches select a signal, displays show it) shows only one signal at a time and not how it *changes over time*, so it is of limited help with timing-related bugs such as hazards and mispredictions. Rather than squeezing in more LEDs and displays, use Quartus's built-in **SignalTap II Logic Analyzer**:

1. `Tools > SignalTap Logic Analyzer`, and create a new `.stp` file.
2. Add the internal signals you want to see as tap nodes, for example `combined_mispredict_ex`, `ras_hit_ex`, `mem_stall` and `stall`, to check whether they fire on the real board as they do in simulation.
3. Set a trigger condition (e.g. `combined_mispredict_ex` going from 0 to 1) and recompile (SignalTap has to synthesize the tap logic too, which uses extra resources, but this is temporary and can be removed after debugging).
4. After programming the board, SignalTap captures the actual waveforms of these signals over JTAG and shows them in Quartus, effectively a "simulation waveform" from the board itself.

## Pitfalls specific to this design

- **`instr_mem.sv`/`data_mem.sv` are behavioral memory arrays** (`logic [31:0] mem [256]` plus an `initial` block that fills them), not the `LPM_ROM`/`LPM_RAM_DQ` megafunctions required by the original Lab 3 handout; as a personal project, this one is not bound by that rule. Both are read combinationally, which M10K block RAM does not support, so expect Quartus to build them from logic or MLABs rather than M10K blocks. At 256 words this should fit easily. Only if the compilation report shows a resource problem is it worth revisiting.
- **`initial` values are valid on a real FPGA.** Unlike an ASIC, whose memory contents are undefined at power-up, an SRAM-based FPGA's initial memory contents are loaded together with the configuration file (`.sof`), so as long as `initial` uses constants, those are the values present after configuration, matching simulation.
- **`GReset` and the manual step clock must be debounced.** Otherwise one press may trigger more than one cycle, and in manual-step mode it is easy to conclude that "the pipeline logic is wrong" when the cause is really switch bounce.
- **For watching the CPU by eye, 50 MHz is simply too fast to see.** Unless you are deliberately testing the Fmax limit, a divided clock or manual stepping that shows each cycle clearly is far more useful for debugging than feeding in 50 MHz directly.

## Suggested bring-up order

1. Clock-divider LED smoke test, to confirm that Quartus + USB-Blaster works.
2. Connect only a small subset such as `pc.sv` + `register_file.sv`, use `SW`/`LEDR` to verify the basic wiring, then build up.
3. With a debounced manual step clock, connect the full `mips_pipeline` and use the existing `ValueSelect`/`InstrSelect` mechanism to single-step and observe values, confirming that the core logic matches simulation on the real board.
4. Once the basics work, use SignalTap to verify that the timing-sensitive mechanisms (branch prediction, RAS, data cache) behave as expected in hardware.
5. Only then remove the clock divider and run directly from `CLOCK_50`. This is the step where TimeQuest's Fmax really needs checking.

This guide corresponds to item 6 in `docs/improvement.md`. Running Quartus and programming the board require a machine with Quartus installed and a physical board; the simulation flow cannot cover those steps.
