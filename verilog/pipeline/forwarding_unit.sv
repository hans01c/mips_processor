`default_nettype none

// EX-stage forwarding unit (the classic P&H figure 4.60). Selects the source of
// each ALU operand: the register file (00), the EX/MEM result (01, highest
// priority because it is the newest), or the MEM/WB result (10).
module forwarding_unit (
    input  logic [4:0] id_ex_rs,
    input  logic [4:0] id_ex_rt,
    input  logic       ex_mem_reg_write,
    input  logic [4:0] ex_mem_write_reg,
    input  logic       mem_wb_reg_write,
    input  logic [4:0] mem_wb_write_reg,
    output logic [1:0] forward_a,
    output logic [1:0] forward_b
);
    always_comb begin
        if (ex_mem_reg_write && (ex_mem_write_reg != 5'd0) && (ex_mem_write_reg == id_ex_rs))
            forward_a = 2'b01;
        else if (mem_wb_reg_write && (mem_wb_write_reg != 5'd0) && (mem_wb_write_reg == id_ex_rs))
            forward_a = 2'b10;
        else
            forward_a = 2'b00;

        if (ex_mem_reg_write && (ex_mem_write_reg != 5'd0) && (ex_mem_write_reg == id_ex_rt))
            forward_b = 2'b01;
        else if (mem_wb_reg_write && (mem_wb_write_reg != 5'd0) && (mem_wb_write_reg == id_ex_rt))
            forward_b = 2'b10;
        else
            forward_b = 2'b00;
    end
endmodule

`default_nettype wire
