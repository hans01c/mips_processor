`timescale 1ns/1ps
// Adversarial test that a WRONG return-address-stack prediction is still
// corrected rather than blindly trusted. The RAS only records values pushed by
// a jal; if the program modifies $ra before the matching jr runs (a real but
// uncommon pattern, e.g. computing a jump-table offset from a saved return
// address), the RAS entry and the real value of $rs diverge. mips_pipeline.sv
// must detect this in EX (by comparing against the forwarded $rs, as for every
// jr), flush, and redirect to the real target - proving that a wrong RAS guess
// costs at most one misprediction flush and is never a correctness bug.
//
// Program (word-indexed):
//   0: jal   5              ; $ra = 4 (word 1); jump to word 5
//   1: addi  $6, $0, 11     ; WRONG-PATH marker - where blindly trusting the
//                           ; stale RAS guess would land; must never commit
//   2: (unused padding, nop)
//   3: addi  $6, $0, 33     ; RIGHT marker - jr's real target once $ra has
//                           ; been incremented (word 3, byte address 12)
//   4: beq   $0, $0, -1     ; halt: self-loop once on the right path
//   5: addi  $ra, $ra, 8    ; $ra = 4 + 8 = 12 (byte address of word 3)
//   6: jr    $ra            ; RAS predicts word 1 (stale value from the jal
//                           ; above); the real target is word 3
module mips_pipeline_ras_mispredict_tb;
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

    int jr_mispredict_count = 0;
    int wrong_path_hits      = 0;

    initial begin
        #1;
        uut.u_imem.mem[0] = 32'h0C000005; // jal   5
        uut.u_imem.mem[1] = 32'h2006000B; // addi  $6, $0, 11  (must not commit)
        uut.u_imem.mem[2] = 32'h00000000; // nop
        uut.u_imem.mem[3] = 32'h20060021; // addi  $6, $0, 33
        uut.u_imem.mem[4] = 32'h1000FFFF; // beq   $0, $0, -1  (halt: self-loop)
        uut.u_imem.mem[5] = 32'h23FF0008; // addi  $ra, $ra, 8
        uut.u_imem.mem[6] = 32'h03E00008; // jr    $ra
    end

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (20) begin
            @(posedge clk);
            #1;
            if (uut.jr_mispredict_ex) jr_mispredict_count++;
            if (uut.u_regfile.regs[6] == 32'd11) wrong_path_hits++;
            $display("t=%0t PC=%0d  IF=%h ID=%h EX=%h  jr_mispredict=%b  $6=%0d $ra=%0d",
                $time, uut.pc_curr, uut.instr_if, uut.instr_id, uut.instr_ex,
                uut.jr_mispredict_ex, uut.u_regfile.regs[6], uut.u_regfile.regs[31]);
        end

        if (wrong_path_hits != 0)                 $display("FAIL: wrong-path instruction (marker 11) committed %0d time(s)", wrong_path_hits);
        if (jr_mispredict_count != 1)              $display("FAIL: expected exactly 1 jr misprediction for the stale RAS guess (jr_mispredict_count=%0d)", jr_mispredict_count);
        if (uut.u_regfile.regs[6]  !== 32'd33)   $display("FAIL: $6 = %0d, expected 33 (jr must land on the REAL target, word 3, not the stale RAS guess word 1)", uut.u_regfile.regs[6]);
        if (uut.u_regfile.regs[31] !== 32'd12)   $display("FAIL: $ra = %0d, expected 12", uut.u_regfile.regs[31]);
        $display("jr_mispredict_count=%0d - done.", jr_mispredict_count);

        $finish;
    end
endmodule
