`timescale 1ns/1ps
// Demonstrates the Lab #3 section 5.4 bonus (arithmetic overflow exception).
//
// Program (overwrites the default benchmark program just after time 0):
//   0: lw   $4, 2($0)      ; $4 = data_mem[2] = 0x7FFFFFFF (INT_MAX)
//   1: lw   $5, 3($0)      ; $5 = data_mem[3] = 0x00000001
//   2: add  $5, $4, $5     ; 0x7FFFFFFF + 1 -> signed overflow, traps
//   ...
//  32: beq  $0, $0, -1     ; handler @ EXC_HANDLER_ADDR (0x80): spin in place
//
// Expected: PC ends up at 0x80 and stays there, ExceptionOut pulses for
// 1 cycle, EPCOut latches the address of the `add` (0x08), CauseOut latches
// 2'b01 (overflow), and $5 is never overwritten with the bad (wrapped) sum,
// because the trapping instruction's reg_write is suppressed.
module mips_pipeline_exception_tb;
    logic        clk = 0;
    logic        rst = 1;
    logic [2:0]  value_select = 3'b000;
    logic [2:0]  instr_select = 3'b000;
    logic [31:0] mux_out, instr_out;
    logic        branch_out, zero_out, mem_write_out, reg_write_out;
    logic        exception_out;
    logic [31:0] epc_out;
    logic [1:0]  cause_out;

    mips_pipeline uut (
        .GClock(clk), .GReset(rst),
        .ValueSelect(value_select), .InstrSelect(instr_select),
        .MuxOut(mux_out), .InstructionOut(instr_out),
        .BranchOut(branch_out), .ZeroOut(zero_out),
        .MemWriteOut(mem_write_out), .RegWriteOut(reg_write_out),
        .ExceptionOut(exception_out), .EPCOut(epc_out), .CauseOut(cause_out)
    );

    always #5 clk = ~clk;

    initial begin
        #1; // let the default-load initial blocks in instr_mem/data_mem finish first

        uut.u_imem.mem[0]  = 32'h8C040002; // lw   $4, 2($0)
        uut.u_imem.mem[1]  = 32'h8C050003; // lw   $5, 3($0)
        uut.u_imem.mem[2]  = 32'h00852820; // add  $5, $4, $5   <- overflow
        uut.u_imem.mem[3]  = 32'h00000000; // nop
        uut.u_imem.mem[4]  = 32'h00000000; // nop
        uut.u_imem.mem[5]  = 32'h00000000; // nop
        uut.u_imem.mem[32] = 32'h1000FFFF; // beq $0,$0,-1  (handler @ 0x80: spin in place)

        uut.u_dcache.u_backing.mem[2] = 32'h7FFFFFFF;  // INT_MAX
        uut.u_dcache.u_backing.mem[3] = 32'h00000001;
    end

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (20) begin
            @(posedge clk);
            #1;
            $display("t=%0t PC=%h  IF=%h ID=%h EX=%h  exc=%b EPC=%h Cause=%b  $4=%h $5=%h",
                $time, uut.pc_curr,
                uut.instr_if, uut.instr_id, uut.instr_ex,
                exception_out, epc_out, cause_out,
                uut.u_regfile.regs[4], uut.u_regfile.regs[5]);
        end
        $finish;
    end
endmodule
