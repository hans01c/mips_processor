`timescale 1ns/1ps
// Return-address-stack (RAS) fast path (docs/improvement.md #5): `jr $ra`
// immediately after the `jal` that writes $ra, with nothing in between. Before
// the RAS existed, this was exactly the case that forced a jr-hazard stall in
// hazard_detection_unit.sv (when jr reached ID, its `rs` was still in EX/MEM,
// not yet written back, with no forwarding path available there). The same
// program is kept as an adversarial regression check for the *opposite*
// property: the RAS predicts $ra correctly at fetch, so this jr causes no stall
// cycles and no misprediction.
//
// Program (word-indexed):
//   0: jal  2               ; $ra = word0*4+4 = 4 (word 1); jump to word 2
//   1: addi $6, $0, 99      ; marks a successful return to word 1
//   2: jr   $ra             ; right after the jal - the RAS must predict it
//
// After returning to word 1, execution falls through into word 2 (the jr
// again), which runs jr $ra again with the same, long since resolved $ra - a
// harmless infinite loop that serves as the halt marker. Note that the second
// and every later execution of this same static jr IS expected to mispredict:
// the RAS only remembers what a jal actually pushed, and no new jal in this
// loop pushes $ra again, so the stack is drained. For a jr that repeats without
// a matching call, a return-address stack degrades to "resolve it like an
// unpredicted jump", just as in real hardware. Only the *first* resolution
// (right after the jal that produced $ra) is the case the RAS is meant to help,
// so only that one is held to the zero-stall/zero-misprediction standard.
module mips_pipeline_ras_return_tb;
    logic        clk = 0;
    logic        rst = 1;
    logic [2:0]  value_select = 3'b000;
    logic [2:0]  instr_select = 3'b000;
    logic [31:0] mux_out, instr_out;
    logic        branch_out, zero_out, mem_write_out, reg_write_out;
    logic        exception_out;
    logic [31:0] epc_out;
    logic [1:0]  cause_out;
    logic        mispredict_out;
    logic        mem_stall_out;

    mips_pipeline uut (
        .GClock(clk), .GReset(rst),
        .ValueSelect(value_select), .InstrSelect(instr_select),
        .MuxOut(mux_out), .InstructionOut(instr_out),
        .BranchOut(branch_out), .ZeroOut(zero_out),
        .MemWriteOut(mem_write_out), .RegWriteOut(reg_write_out),
        .ExceptionOut(exception_out), .EPCOut(epc_out), .CauseOut(cause_out),
        .MispredictOut(mispredict_out), .MemStallOut(mem_stall_out)
    );

    always #5 clk = ~clk;

    int stall_count = 0;
    int mispredict_count = 0;
    logic first_jr_checked      = 1'b0;
    logic first_jr_mispredicted = 1'b0;

    initial begin
        #1;
        uut.u_imem.mem[0] = 32'h0C000002; // jal  2
        uut.u_imem.mem[1] = 32'h20060063; // addi $6, $0, 99
        uut.u_imem.mem[2] = 32'h03E00008; // jr   $ra
    end

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (16) begin
            @(posedge clk);
            #1;
            if (uut.stall) stall_count++;
            if (mispredict_out) mispredict_count++;
            if (!first_jr_checked && uut.is_jr_ex) begin
                first_jr_checked      = 1'b1;
                first_jr_mispredicted = uut.jr_mispredict_ex;
            end
            $display("t=%0t PC=%0d  IF=%h ID=%h EX=%h  stall=%b mispredict=%b  $6=%0d $ra=%0d",
                $time, uut.pc_curr, uut.instr_if, uut.instr_id, uut.instr_ex,
                uut.stall, mispredict_out, uut.u_regfile.regs[6], uut.u_regfile.regs[31]);
        end

        if (stall_count != 0)                    $display("FAIL: RAS should have made this jr stall-free (stall_count=%0d)", stall_count);
        if (!first_jr_checked)                    $display("FAIL: jr was never observed in EX at all");
        if (first_jr_mispredicted)                $display("FAIL: RAS should have predicted the FIRST jr (right after its jal) correctly");
        if (uut.u_regfile.regs[31] !== 32'd4)    $display("FAIL: $ra = %0d, expected 4", uut.u_regfile.regs[31]);
        if (uut.u_regfile.regs[6]  !== 32'd99)   $display("FAIL: $6 = %0d, expected 99 (jr must land on word 1)", uut.u_regfile.regs[6]);
        $display("stall_count=%0d mispredict_count=%0d (total, incl. later drained-RAS re-executions) first_jr_mispredicted=%0d - done.",
            stall_count, mispredict_count, first_jr_mispredicted);

        $finish;
    end
endmodule
