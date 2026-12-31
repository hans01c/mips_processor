`default_nettype none

// Main control unit. Purely combinational: every cycle it decodes the opcode
// (and, for the R-type/`jr` family, the funct field) of the instruction
// currently in ID.
//
// alu_op encoding (3 bits, widened from 2 so that andi/ori/addi get their own
// codes instead of reusing the lw/sw "add" or the R-type funct decode path,
// neither of which gives the right operation for them):
//   000 = add, non-trapping   (lw, sw address calculation)
//   001 = sub                 (beq, bne comparison)
//   010 = R-type, decoded via funct (add/sub/and/or/slt) - only this one and
//         101 below can raise the overflow exception
//   011 = and                 (andi)
//   100 = or                  (ori)
//   101 = add, TRAPPING       (addi - matches real MIPS: addi traps on
//         overflow just like add, unlike addu/addiu)
//
// `illegal` (docs/improvement.md #4): asserted for any opcode this decoder does
// not recognize, including an R-type instruction (opcode 000000) whose funct is
// not one of the known values. Unknown functs used to fall silently into
// alu_control.sv's default (treated as "add"), which was a real correctness
// hole; they now raise an exception instead.
//
// `is_eret` (docs/improvement.md #4): opcode 010000 is reserved for the real
// MIPS `eret` encoding (32'h42000018). No other COP0 instruction is implemented,
// so checking the opcode alone is enough. It resolves in ID like a jump (see
// mips_pipeline.sv); its target is EPC+4, i.e. execution resumes right after the
// instruction that trapped.
//
// `jr` (funct 001000) deliberately no longer has its own output signal (see
// docs/design_notes.md #15). It used to resolve in ID like `j`; now its target
// is predicted at fetch by the return-address stack and verified in EX against
// the forwarded value of $rs, using the same generic datapath as every other
// instruction's first ALU operand. All control_unit has to do is NOT trap on it
// (it is a real, recognized funct) and NOT give it any other side effect (no
// register write, no memory access, no branch/jump). In other words, every
// signal keeps its default value.
module control_unit (
    input  logic [5:0] opcode,
    input  logic [5:0] funct,
    output logic        reg_dst,
    output logic        branch,
    output logic        branch_ne,
    output logic        mem_read,
    output logic        mem_to_reg,
    output logic [2:0]  alu_op,
    output logic        mem_write,
    output logic        alu_src,
    output logic        imm_zero_ext,
    output logic        reg_write,
    output logic        jump,
    output logic        jal,
    output logic        illegal,
    output logic        is_eret
);
    always_comb begin
        // Defaults (nop / unrecognized opcode)
        reg_dst      = 1'b0;
        branch       = 1'b0;
        branch_ne    = 1'b0;
        mem_read     = 1'b0;
        mem_to_reg   = 1'b0;
        alu_op       = 3'b000;
        mem_write    = 1'b0;
        alu_src      = 1'b0;
        imm_zero_ext = 1'b0;
        reg_write    = 1'b0;
        jump         = 1'b0;
        jal          = 1'b0;
        illegal      = 1'b0;
        is_eret      = 1'b0;

        case (opcode)
            6'b000000: begin // R-type family - further decoded by funct
                case (funct)
                    6'b001000: begin
                        // jr: no effect at the control-unit level - see the module
                        // comment above. Target prediction/verification is handled
                        // entirely in mips_pipeline.sv.
                    end
                    6'b000000: begin
                        // sll (shift left logical) - real shift semantics are not
                        // implemented, but funct=0 with shamt=0 is the standard
                        // MIPS NOP encoding (`sll $0,$0,0` == the all-zero word),
                        // used throughout this project for nops, bubbles and
                        // unfilled memory. It must NEVER trap: send it down the
                        // same harmless R-type ALU path as add/sub etc. (the
                        // garbage result targets $0, and the register file
                        // discards writes to $0 anyway).
                        reg_dst   = 1'b1;
                        alu_op    = 3'b010;
                        reg_write = 1'b1;
                    end
                    6'b100000, 6'b100010, 6'b100100, 6'b100101, 6'b101010: begin
                        // add, sub, and, or, slt
                        reg_dst   = 1'b1;
                        alu_op    = 3'b010;
                        reg_write = 1'b1;
                    end
                    default: illegal = 1'b1;
                endcase
            end
            6'b100011: begin // lw
                mem_read   = 1'b1;
                mem_to_reg = 1'b1;
                alu_src    = 1'b1;
                reg_write  = 1'b1;
            end
            6'b101011: begin // sw
                mem_write = 1'b1;
                alu_src   = 1'b1;
            end
            6'b000100: begin // beq
                branch = 1'b1;
                alu_op = 3'b001;
            end
            6'b000101: begin // bne
                branch    = 1'b1;
                branch_ne = 1'b1;
                alu_op    = 3'b001;
            end
            6'b000010: begin // j
                jump = 1'b1;
            end
            6'b000011: begin // jal: jump and link ($ra = PC+4)
                jump      = 1'b1;
                jal       = 1'b1;
                reg_write = 1'b1;
            end
            6'b001000: begin // addi (trapping add, as in real MIPS)
                alu_src   = 1'b1;
                alu_op    = 3'b101;
                reg_write = 1'b1;
            end
            6'b001100: begin // andi (zero-extended immediate)
                alu_src      = 1'b1;
                imm_zero_ext = 1'b1;
                alu_op       = 3'b011;
                reg_write    = 1'b1;
            end
            6'b001101: begin // ori (zero-extended immediate)
                alu_src      = 1'b1;
                imm_zero_ext = 1'b1;
                alu_op       = 3'b100;
                reg_write    = 1'b1;
            end
            6'b010000: begin // eret
                jump    = 1'b1;
                is_eret = 1'b1;
            end
            default: illegal = 1'b1; // unrecognized opcode
        endcase
    end
endmodule

`default_nettype wire
