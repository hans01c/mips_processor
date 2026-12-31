`default_nettype none

// Decodes ALUOp (from the main control unit) and the funct field (for R-type
// instructions) into the 3-bit ALU control code used by alu.sv.
module alu_control (
    input  logic [2:0] alu_op,
    input  logic [5:0] funct,
    output logic [2:0] alu_ctrl
);
    always_comb begin
        unique case (alu_op)
            3'b000: alu_ctrl = 3'b010; // lw / sw -> add
            3'b001: alu_ctrl = 3'b110; // beq / bne -> sub
            3'b010: begin              // R-type -> decode funct
                unique case (funct)
                    6'b100000: alu_ctrl = 3'b010; // add
                    6'b100010: alu_ctrl = 3'b110; // sub
                    6'b100100: alu_ctrl = 3'b000; // and
                    6'b100101: alu_ctrl = 3'b001; // or
                    6'b101010: alu_ctrl = 3'b111; // slt (set on less than)
                    default:   alu_ctrl = 3'b010;
                endcase
            end
            3'b011:  alu_ctrl = 3'b000; // andi -> and
            3'b100:  alu_ctrl = 3'b001; // ori  -> or
            3'b101:  alu_ctrl = 3'b010; // addi -> add (traps on overflow)
            default: alu_ctrl = 3'b010;
        endcase
    end
endmodule

`default_nettype wire
