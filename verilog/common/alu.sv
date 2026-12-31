`default_nettype none

// MIPS ALU. alu_ctrl uses the classic Patterson & Hennessy encoding:
//   000 = AND, 001 = OR, 010 = ADD, 110 = SUB, 111 = SLT
//
// `overflow` is the signed arithmetic overflow flag needed by the Lab #3
// exception-handling bonus. It is asserted only for add/sub, when the operand
// signs make overflow possible and the result has an unexpected sign.
module alu (
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic [2:0]  alu_ctrl,
    output logic [31:0] result,
    output logic         zero,
    output logic         overflow
);
    always_comb begin
        unique case (alu_ctrl)
            3'b000:  result = a & b;
            3'b001:  result = a | b;
            3'b010:  result = a + b;
            3'b110:  result = a - b;
            3'b111:  result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
            default: result = 32'd0;
        endcase
    end

    assign zero = (result == 32'd0);

    logic ovf_add, ovf_sub;
    assign ovf_add = (a[31] == b[31]) && (result[31] != a[31]);
    assign ovf_sub = (a[31] != b[31]) && (result[31] != a[31]);

    assign overflow = (alu_ctrl == 3'b010) ? ovf_add :
                       (alu_ctrl == 3'b110) ? ovf_sub :
                       1'b0;
endmodule

`default_nettype wire
