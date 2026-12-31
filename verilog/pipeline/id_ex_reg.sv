`default_nettype none

// ID/EX pipeline register. Carries the control signals decoded in ID plus the
// operands/register numbers EX needs. `instr` is kept only for the InstrSelect
// debug/display mux and has no functional use.
// `predicted_taken` is the branch predictor's guess from fetch, carried along so
// EX can compare it with the real outcome.
// `ext_imm` is the correctly extended immediate (sign or zero extension,
// depending on andi/ori vs. everything else), used as the ALU's B operand.
// `sign_ext_imm` is carried separately and is always sign-extended, because the
// branch target calculation must use sign extension no matter how the current
// instruction's ALU operand is extended.
// `is_jal` marks a jal so EX/MEM/WB force the destination register to $ra and
// the write-back data to the link address (see mips_pipeline.sv) instead of
// using the normal ALU-result/rd-or-rt path.
// `illegal` marks an unrecognized opcode/funct (docs/improvement.md #4); it is
// ORed with overflow into the EX exception condition.
// `ras_hit`/`ras_target` are the return-address-stack prediction made for a `jr`
// at fetch (see mips_pipeline.sv), carried along so EX can check them once the
// real, forwarded $rs value is available.
// `hold` freezes unconditionally (downstream structural hazard) and has priority
// over `flush`, so an instruction waiting here is never dropped because
// something further along, in MEM, is stuck.
module id_ex_reg (
    input  logic        clk,
    input  logic        rst,
    input  logic        hold,
    input  logic        flush,

    input  logic        reg_dst_in,
    input  logic        branch_in,
    input  logic        branch_ne_in,
    input  logic        mem_read_in,
    input  logic        mem_to_reg_in,
    input  logic [2:0]  alu_op_in,
    input  logic        mem_write_in,
    input  logic        alu_src_in,
    input  logic        reg_write_in,
    input  logic        is_jal_in,
    input  logic        illegal_in,

    input  logic [31:0] pc_plus4_in,
    input  logic [31:0] read_data1_in,
    input  logic [31:0] read_data2_in,
    input  logic [31:0] sign_ext_imm_in,
    input  logic [31:0] ext_imm_in,
    input  logic [4:0]  rs_in,
    input  logic [4:0]  rt_in,
    input  logic [4:0]  rd_in,
    input  logic [5:0]  funct_in,
    input  logic [31:0] instr_in,
    input  logic        predicted_taken_in,
    input  logic        ras_hit_in,
    input  logic [31:0] ras_target_in,

    output logic        reg_dst_out,
    output logic        branch_out,
    output logic        branch_ne_out,
    output logic        mem_read_out,
    output logic        mem_to_reg_out,
    output logic [2:0]  alu_op_out,
    output logic        mem_write_out,
    output logic        alu_src_out,
    output logic        reg_write_out,
    output logic        is_jal_out,
    output logic        illegal_out,

    output logic [31:0] pc_plus4_out,
    output logic [31:0] read_data1_out,
    output logic [31:0] read_data2_out,
    output logic [31:0] sign_ext_imm_out,
    output logic [31:0] ext_imm_out,
    output logic [4:0]  rs_out,
    output logic [4:0]  rt_out,
    output logic [4:0]  rd_out,
    output logic [5:0]  funct_out,
    output logic [31:0] instr_out,
    output logic         predicted_taken_out,
    output logic        ras_hit_out,
    output logic [31:0] ras_target_out
);
    always_ff @(posedge clk) begin
        if (rst) begin
            reg_dst_out         <= 1'b0;
            branch_out          <= 1'b0;
            branch_ne_out       <= 1'b0;
            mem_read_out        <= 1'b0;
            mem_to_reg_out      <= 1'b0;
            alu_op_out          <= 3'b000;
            mem_write_out       <= 1'b0;
            alu_src_out         <= 1'b0;
            reg_write_out       <= 1'b0;
            is_jal_out          <= 1'b0;
            illegal_out         <= 1'b0;
            pc_plus4_out        <= 32'd0;
            read_data1_out      <= 32'd0;
            read_data2_out      <= 32'd0;
            sign_ext_imm_out    <= 32'd0;
            ext_imm_out         <= 32'd0;
            rs_out              <= 5'd0;
            rt_out              <= 5'd0;
            rd_out              <= 5'd0;
            funct_out           <= 6'd0;
            instr_out           <= 32'd0;
            predicted_taken_out <= 1'b0;
            ras_hit_out         <= 1'b0;
            ras_target_out      <= 32'd0;
        end else if (hold) begin
            // hold the current values - do nothing
        end else if (flush) begin
            reg_dst_out         <= 1'b0;
            branch_out          <= 1'b0;
            branch_ne_out       <= 1'b0;
            mem_read_out        <= 1'b0;
            mem_to_reg_out      <= 1'b0;
            alu_op_out          <= 3'b000;
            mem_write_out       <= 1'b0;
            alu_src_out         <= 1'b0;
            reg_write_out       <= 1'b0;
            is_jal_out          <= 1'b0;
            illegal_out         <= 1'b0;
            pc_plus4_out        <= 32'd0;
            read_data1_out      <= 32'd0;
            read_data2_out      <= 32'd0;
            sign_ext_imm_out    <= 32'd0;
            ext_imm_out         <= 32'd0;
            rs_out              <= 5'd0;
            rt_out              <= 5'd0;
            rd_out              <= 5'd0;
            funct_out           <= 6'd0;
            instr_out           <= 32'd0;
            predicted_taken_out <= 1'b0;
            ras_hit_out         <= 1'b0;
            ras_target_out      <= 32'd0;
        end else begin
            reg_dst_out         <= reg_dst_in;
            branch_out          <= branch_in;
            branch_ne_out       <= branch_ne_in;
            mem_read_out        <= mem_read_in;
            mem_to_reg_out      <= mem_to_reg_in;
            alu_op_out          <= alu_op_in;
            mem_write_out       <= mem_write_in;
            alu_src_out         <= alu_src_in;
            reg_write_out       <= reg_write_in;
            is_jal_out          <= is_jal_in;
            illegal_out         <= illegal_in;
            pc_plus4_out        <= pc_plus4_in;
            read_data1_out      <= read_data1_in;
            read_data2_out      <= read_data2_in;
            sign_ext_imm_out    <= sign_ext_imm_in;
            ext_imm_out         <= ext_imm_in;
            rs_out              <= rs_in;
            rt_out              <= rt_in;
            rd_out              <= rd_in;
            funct_out           <= funct_in;
            instr_out           <= instr_in;
            predicted_taken_out <= predicted_taken_in;
            ras_hit_out         <= ras_hit_in;
            ras_target_out      <= ras_target_in;
        end
    end
endmodule

`default_nettype wire
