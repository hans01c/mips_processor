`timescale 1ns/1ps
// Demonstrates docs/improvement.md #4 (exception handling completion): the
// illegal-instruction trap, and resuming execution with `eret`.
//
// Program (word-indexed):
//   0: addi $2, $0, 1       ; $2 = 1  (marks "before the trap")
//   1: <illegal: 0xFC000000>; unrecognized opcode 111111 -> trap
//   2: addi $2, $0, 2       ; $2 = 2  (only runs after eret resumes here)
//   3: beq  $0, $0, -1      ; halt (self-loop)
//  32: eret                 ; handler @ EXC_HANDLER_ADDR (0x80): resume at EPC+4
//
// Expected: Cause reads CAUSE_ILLEGAL (2'b10) while the trap is pending;
// EPC = 4 (the address of the illegal instruction itself); after eret,
// execution resumes at word 2 (so $2 ends up as 2 instead of staying at 1);
// and Cause clears back to CAUSE_NONE (2'b00) once eret takes effect.
module mips_pipeline_exception_completion_tb;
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

    logic saw_cause_illegal = 1'b0;

    initial begin
        #1;
        uut.u_imem.mem[0]  = 32'h20020001; // addi $2, $0, 1
        uut.u_imem.mem[1]  = 32'hFC000000; // illegal (unrecognized opcode 111111)
        uut.u_imem.mem[2]  = 32'h20020002; // addi $2, $0, 2
        uut.u_imem.mem[3]  = 32'h1000FFFF; // beq $0,$0,-1 (halt)
        uut.u_imem.mem[32] = 32'h42000018; // eret (the real MIPS encoding)
    end

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (25) begin
            @(posedge clk);
            #1;
            if (cause_out == 2'b10) saw_cause_illegal = 1'b1;
            $display("t=%0t PC=%h  IF=%h ID=%h EX=%h  exc=%b EPC=%h Cause=%b  $2=%0d",
                $time, uut.pc_curr,
                uut.instr_if, uut.instr_id, uut.instr_ex,
                exception_out, epc_out, cause_out,
                uut.u_regfile.regs[2]);
        end

        if (!saw_cause_illegal)                $display("FAIL: Cause never showed CAUSE_ILLEGAL (2'b10)");
        if (epc_out !== 32'd4)                 $display("FAIL: EPC = %0d, expected 4", epc_out);
        if (uut.u_regfile.regs[2] !== 32'd2)   $display("FAIL: $2 = %0d, expected 2 (resumed past the trap)", uut.u_regfile.regs[2]);
        if (cause_out !== 2'b00)               $display("FAIL: Cause = %b, expected 2'b00 after eret", cause_out);
        if (uut.pc_curr !== 32'd12)            $display("FAIL: PC = %0d, expected 12 (halted at word 3)", uut.pc_curr);
        $display("done.");

        $finish;
    end
endmodule
