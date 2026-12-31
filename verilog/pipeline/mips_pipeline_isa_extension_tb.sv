`timescale 1ns/1ps
// Demonstrates docs/improvement.md #2 (ISA extension): addi, andi, ori, bne,
// jal and jr, verified through a real function call rather than just
// straight-line code.
//
// Program (word-indexed, overwrites the default benchmark just after time 0):
//   0: addi $2, $0, 5      ; $2 = 5
//   1: addi $3, $0, 3      ; $3 = 3
//   2: jal  6              ; call the function at word 6, $ra = pc+4 = 12 (word 3)
//   3: ori  $4, $2, 0xFF00 ; (after returning, $2=8) $4 = 0x0000FF08
//   4: andi $5, $4, 0x0F0F ; $5 = 0x00000F08
//   5: bne  $2, $3, -1     ; 8 != 3 -> taken -> spins here (halt marker)
//   6: add  $2, $2, $3     ; function body: $2 = 5+3 = 8
//   7: jr   $ra            ; return to word 3
//
// The ori immediate 0xFF00 is chosen on purpose because its bit 15 is 1: if it
// were wrongly sign-extended instead of zero-extended, the upper 16 bits of $4
// would be wrong, so this test doubles as a regression check for imm_zero_ext.
module mips_pipeline_isa_extension_tb;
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

    initial begin
        #1; // let the default-load initial blocks in instr_mem/data_mem finish first

        uut.u_imem.mem[0] = 32'h20020005; // addi $2, $0, 5
        uut.u_imem.mem[1] = 32'h20030003; // addi $3, $0, 3
        uut.u_imem.mem[2] = 32'h0C000006; // jal  6
        uut.u_imem.mem[3] = 32'h3444FF00; // ori  $4, $2, 0xFF00
        uut.u_imem.mem[4] = 32'h30850F0F; // andi $5, $4, 0x0F0F
        uut.u_imem.mem[5] = 32'h1443FFFF; // bne  $2, $3, -1
        uut.u_imem.mem[6] = 32'h00431020; // add  $2, $2, $3
        uut.u_imem.mem[7] = 32'h03E00008; // jr   $ra
    end

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (25) begin
            @(posedge clk);
            #1;
            $display("t=%0t PC=%0d  IF=%h ID=%h EX=%h  $2=%0d $3=%0d $4=%h $5=%h $ra=%0d",
                $time, uut.pc_curr,
                uut.instr_if, uut.instr_id, uut.instr_ex,
                uut.u_regfile.regs[2], uut.u_regfile.regs[3],
                uut.u_regfile.regs[4], uut.u_regfile.regs[5],
                uut.u_regfile.regs[31]);
        end

        if (uut.u_regfile.regs[2] !== 32'd8)          $display("FAIL: $2 = %0d, expected 8", uut.u_regfile.regs[2]);
        if (uut.u_regfile.regs[3] !== 32'd3)          $display("FAIL: $3 = %0d, expected 3", uut.u_regfile.regs[3]);
        if (uut.u_regfile.regs[4] !== 32'h0000FF08)   $display("FAIL: $4 = %h, expected 0000ff08", uut.u_regfile.regs[4]);
        if (uut.u_regfile.regs[5] !== 32'h00000F08)   $display("FAIL: $5 = %h, expected 00000f08", uut.u_regfile.regs[5]);
        if (uut.u_regfile.regs[31] !== 32'd12)        $display("FAIL: $ra = %0d, expected 12", uut.u_regfile.regs[31]);
        if (uut.pc_curr !== 32'd20)                   $display("FAIL: PC = %0d, expected 20 (halted at bne)", uut.pc_curr);
        $display("done.");

        $finish;
    end
endmodule
