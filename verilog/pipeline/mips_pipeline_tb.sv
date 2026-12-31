`timescale 1ns/1ps
// Simulation-only testbench for the pipelined processor. Runs the default
// benchmark program and prints each stage's instruction plus register/memory
// state every cycle. It was originally written to run the same program as the
// single-cycle testbench (since removed from this repo) so that the two designs
// could be compared as Lab #3, section 5.2 asks.
module mips_pipeline_tb;
    logic        clk = 0;
    logic        rst = 1;
    logic [2:0]  value_select = 3'b000;
    logic [2:0]  instr_select = 3'b000;
    logic [31:0] mux_out, instr_out;
    logic        branch_out, zero_out, mem_write_out, reg_write_out;

    mips_pipeline uut (
        .GClock(clk), .GReset(rst),
        .ValueSelect(value_select), .InstrSelect(instr_select),
        .MuxOut(mux_out), .InstructionOut(instr_out),
        .BranchOut(branch_out), .ZeroOut(zero_out),
        .MemWriteOut(mem_write_out), .RegWriteOut(reg_write_out)
    );

    always #5 clk = ~clk;

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (20) begin
            @(posedge clk);
            #1;
            $display("t=%0t PC=%0d  IF=%h ID=%h EX=%h MEM=%h WB=%h  stall=%b flush_idex=%b br_taken=%b  $1=%0d $2=%0d $3=%0d mem[3]=%0d",
                $time, uut.pc_curr,
                uut.instr_if, uut.instr_id, uut.instr_ex, uut.instr_mem_stage, uut.instr_wb,
                uut.stall, uut.flush_idex, uut.branch_taken_ex,
                uut.u_regfile.regs[1], uut.u_regfile.regs[2], uut.u_regfile.regs[3],
                uut.u_dcache.u_backing.mem[3]);
        end
        $finish;
    end
endmodule
