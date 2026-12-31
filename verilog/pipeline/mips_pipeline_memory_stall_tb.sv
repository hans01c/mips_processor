`timescale 1ns/1ps
// Demonstrates the structural hazard from data_cache.sv: the benchmark's two
// loads (`lw $2,0` and `lw $3,1`) are compulsory misses the first time they
// execute and hit on every later iteration (no other address ever touches those
// two cache lines). Reports cycles and mem-stall cycles per loop iteration:
// iteration 1 should show 2 miss penalties (one per load), and every later
// iteration should show 0.
module mips_pipeline_memory_stall_tb;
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

    int          iteration               = 0;
    int          cycles_since_iter_start = 0;
    int          mem_stalls_this_iter    = 0;
    int          total_cycles            = 0;
    int          total_mem_stalls        = 0;
    logic [31:0] prev_pc                 = 32'hFFFFFFFF;
    logic        left_zero_once          = 1'b0;

    initial begin
        rst = 1;
        @(posedge clk); @(posedge clk);
        rst = 0;

        repeat (90) begin
            @(posedge clk);
            #1;

            total_cycles++;
            cycles_since_iter_start++;
            if (mem_stall_out) begin
                mem_stalls_this_iter++;
                total_mem_stalls++;
            end

            if (uut.pc_curr != 32'd0)
                left_zero_once = 1'b1;

            if (left_zero_once && uut.pc_curr == 32'd0 && prev_pc != 32'd0) begin
                iteration++;
                $display("iteration %0d: %0d cycles, %0d mem-stall cycle(s)",
                    iteration, cycles_since_iter_start, mem_stalls_this_iter);
                cycles_since_iter_start = 0;
                mem_stalls_this_iter    = 0;
            end

            prev_pc = uut.pc_curr;
        end

        $display("---");
        $display("total: %0d cycles over %0d iterations, %0d mem-stall cycle(s)",
            total_cycles, iteration, total_mem_stalls);
        $finish;
    end
endmodule
