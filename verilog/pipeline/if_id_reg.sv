`default_nettype none

// IF/ID pipeline register.
// hold  : unconditional freeze (structural hazard - a resource further down the
//         pipeline is not ready). Has priority over everything else, including
//         flush, so an in-flight instruction is never dropped while something
//         behind it in the pipeline is stuck.
// stall : keep the current contents (load-use hazard - decode the same
//         instruction again)
// flush : force a bubble (control hazard - squash a wrong-path instruction)
// Priority: hold > flush > stall > normal load.
module if_id_reg (
    input  logic        clk,
    input  logic        rst,
    input  logic        hold,
    input  logic        stall,
    input  logic        flush,
    input  logic [31:0] pc_plus4_in,
    input  logic [31:0] instr_in,
    input  logic        predicted_taken_in,
    input  logic        ras_hit_in,
    input  logic [31:0] ras_target_in,
    output logic [31:0] pc_plus4_out,
    output logic [31:0] instr_out,
    output logic         predicted_taken_out,
    output logic        ras_hit_out,
    output logic [31:0] ras_target_out
);
    always_ff @(posedge clk) begin
        if (rst) begin
            pc_plus4_out        <= 32'd0;
            instr_out           <= 32'd0;
            predicted_taken_out <= 1'b0;
            ras_hit_out         <= 1'b0;
            ras_target_out      <= 32'd0;
        end else if (hold) begin
            // hold the current values - do nothing
        end else if (flush) begin
            pc_plus4_out        <= 32'd0;
            instr_out           <= 32'd0;
            predicted_taken_out <= 1'b0;
            ras_hit_out         <= 1'b0;
            ras_target_out      <= 32'd0;
        end else if (!stall) begin
            pc_plus4_out        <= pc_plus4_in;
            instr_out           <= instr_in;
            predicted_taken_out <= predicted_taken_in;
            ras_hit_out         <= ras_hit_in;
            ras_target_out      <= ras_target_in;
        end
    end
endmodule

`default_nettype wire
