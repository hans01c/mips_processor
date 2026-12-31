`timescale 1ns/1ps
// Demonstrates the warm-up of branch_predictor.sv using the same 6-instruction
// benchmark loop as mips_pipeline_tb.sv (its final beq is always taken - a
// self-comparing loop test). Reports cycles and mispredicts per loop iteration
// so the predictor's effect shows up as real numbers: early iterations should
// show 1 misprediction (cold table), dropping to 0 once the 2-bit counter has
// reached "predict taken".
module mips_pipeline_branch_predictor_tb;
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

    mips_pipeline uut (
        .GClock(clk), .GReset(rst),
        .ValueSelect(value_select), .InstrSelect(instr_select),
        .MuxOut(mux_out), .InstructionOut(instr_out),
        .BranchOut(branch_out), .ZeroOut(zero_out),
        .MemWriteOut(mem_write_out), .RegWriteOut(reg_write_out),
        .ExceptionOut(exception_out), .EPCOut(epc_out), .CauseOut(cause_out),
        .MispredictOut(mispredict_out)
    );

    always #5 clk = ~clk;

    int          iteration              = 0;
    int          cycles_since_iter_start = 0;
    int          mispredicts_this_iter   = 0;
    int          total_cycles            = 0;
    int          total_mispredicts       = 0;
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
            if (mispredict_out) begin
                mispredicts_this_iter++;
                total_mispredicts++;
            end

            if (uut.pc_curr != 32'd0)
                left_zero_once = 1'b1;

            if (left_zero_once && uut.pc_curr == 32'd0 && prev_pc != 32'd0) begin
                iteration++;
                $display("iteration %0d: %0d cycles, %0d mispredict(s)",
                    iteration, cycles_since_iter_start, mispredicts_this_iter);
                cycles_since_iter_start = 0;
                mispredicts_this_iter   = 0;
            end

            prev_pc = uut.pc_curr;
        end

        $display("---");
        $display("total: %0d cycles over %0d iterations, %0d mispredict(s)",
            total_cycles, iteration, total_mispredicts);
        $finish;
    end
endmodule
