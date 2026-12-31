`default_nettype none

// Register file with 32 x 32-bit registers; $0 is hardwired to zero.
// When the same register is written and read on the same clock edge, the read
// port bypasses straight to the write port. The pipeline needs this because an
// ID-stage read and a WB-stage write can happen in the same cycle.
module register_file (
    input  logic        clk,
    input  logic        rst,
    input  logic        reg_write,
    input  logic [4:0]  read_reg1,
    input  logic [4:0]  read_reg2,
    input  logic [4:0]  write_reg,
    input  logic [31:0] write_data,
    output logic [31:0] read_data1,
    output logic [31:0] read_data2
);
    logic [31:0] regs [32];

    logic bypass1, bypass2;
    assign bypass1 = reg_write && (write_reg != 5'd0) && (write_reg == read_reg1);
    assign bypass2 = reg_write && (write_reg != 5'd0) && (write_reg == read_reg2);

    assign read_data1 = (read_reg1 == 5'd0) ? 32'd0 :
                         bypass1             ? write_data :
                         regs[read_reg1];

    assign read_data2 = (read_reg2 == 5'd0) ? 32'd0 :
                         bypass2             ? write_data :
                         regs[read_reg2];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < 32; i++)
                regs[i] <= 32'd0;
        end else if (reg_write && write_reg != 5'd0) begin
            regs[write_reg] <= write_data;
        end
    end
endmodule

`default_nettype wire
