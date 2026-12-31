`default_nettype none

// EX/MEM pipeline register. Branches/jumps are already resolved combinationally
// by the end of EX (see mips_pipeline.sv), so only the MEM-stage control signals
// and the ALU/store-data results need to be passed along.
// `is_jal`/`link_addr` carry a jal's return address all the way to WB (see the
// write-back mux and the forwarding fix in mips_pipeline.sv).
// `stall` freezes this register unconditionally while MEM's resource (the data
// cache) is busy servicing a miss: the same request must be presented every
// cycle until it completes, so this register must not advance in the meantime.
module ex_mem_reg (
    input  logic        clk,
    input  logic        rst,
    input  logic        stall,
    input  logic        flush,

    input  logic        mem_read_in,
    input  logic        mem_write_in,
    input  logic        mem_to_reg_in,
    input  logic        reg_write_in,
    input  logic        is_jal_in,
    input  logic [31:0] alu_result_in,
    input  logic [31:0] mem_write_data_in,
    input  logic [31:0] link_addr_in,
    input  logic [4:0]  write_reg_in,
    input  logic [31:0] instr_in,

    output logic        mem_read_out,
    output logic        mem_write_out,
    output logic        mem_to_reg_out,
    output logic        reg_write_out,
    output logic        is_jal_out,
    output logic [31:0] alu_result_out,
    output logic [31:0] mem_write_data_out,
    output logic [31:0] link_addr_out,
    output logic [4:0]  write_reg_out,
    output logic [31:0] instr_out
);
    always_ff @(posedge clk) begin
        if (rst) begin
            mem_read_out       <= 1'b0;
            mem_write_out      <= 1'b0;
            mem_to_reg_out     <= 1'b0;
            reg_write_out      <= 1'b0;
            is_jal_out         <= 1'b0;
            alu_result_out     <= 32'd0;
            mem_write_data_out <= 32'd0;
            link_addr_out      <= 32'd0;
            write_reg_out      <= 5'd0;
            instr_out          <= 32'd0;
        end else if (stall) begin
            // hold the current values - do nothing
        end else if (flush) begin
            mem_read_out       <= 1'b0;
            mem_write_out      <= 1'b0;
            mem_to_reg_out     <= 1'b0;
            reg_write_out      <= 1'b0;
            is_jal_out         <= 1'b0;
            alu_result_out     <= 32'd0;
            mem_write_data_out <= 32'd0;
            link_addr_out      <= 32'd0;
            write_reg_out      <= 5'd0;
            instr_out          <= 32'd0;
        end else begin
            mem_read_out       <= mem_read_in;
            mem_write_out      <= mem_write_in;
            mem_to_reg_out     <= mem_to_reg_in;
            reg_write_out      <= reg_write_in;
            is_jal_out         <= is_jal_in;
            alu_result_out     <= alu_result_in;
            mem_write_data_out <= mem_write_data_in;
            link_addr_out      <= link_addr_in;
            write_reg_out      <= write_reg_in;
            instr_out          <= instr_in;
        end
    end
endmodule

`default_nettype wire
