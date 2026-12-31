`default_nettype none

// MEM/WB pipeline register. An instruction that gets this far is guaranteed to
// complete. The only thing that can invalidate what is about to be written here
// is a structural stall in MEM (a data cache miss), meaning MEM produced no
// valid result this cycle; `flush` then turns it into a bubble.
// `is_jal`/`link_addr` carry a jal's return address to the final write-back mux
// in mips_pipeline.sv.
module mem_wb_reg (
    input  logic        clk,
    input  logic        rst,
    input  logic        flush,

    input  logic        mem_to_reg_in,
    input  logic        reg_write_in,
    input  logic        is_jal_in,
    input  logic [31:0] mem_read_data_in,
    input  logic [31:0] alu_result_in,
    input  logic [31:0] link_addr_in,
    input  logic [4:0]  write_reg_in,
    input  logic [31:0] instr_in,

    output logic        mem_to_reg_out,
    output logic        reg_write_out,
    output logic        is_jal_out,
    output logic [31:0] mem_read_data_out,
    output logic [31:0] alu_result_out,
    output logic [31:0] link_addr_out,
    output logic [4:0]  write_reg_out,
    output logic [31:0] instr_out
);
    always_ff @(posedge clk) begin
        if (rst || flush) begin
            mem_to_reg_out    <= 1'b0;
            reg_write_out     <= 1'b0;
            is_jal_out        <= 1'b0;
            mem_read_data_out <= 32'd0;
            alu_result_out    <= 32'd0;
            link_addr_out     <= 32'd0;
            write_reg_out     <= 5'd0;
            instr_out         <= 32'd0;
        end else begin
            mem_to_reg_out    <= mem_to_reg_in;
            reg_write_out     <= reg_write_in;
            is_jal_out        <= is_jal_in;
            mem_read_data_out <= mem_read_data_in;
            alu_result_out    <= alu_result_in;
            link_addr_out     <= link_addr_in;
            write_reg_out     <= write_reg_in;
            instr_out         <= instr_in;
        end
    end
endmodule

`default_nettype wire
