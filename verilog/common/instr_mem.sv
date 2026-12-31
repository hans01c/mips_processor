`default_nettype none

// Instruction memory: 256 x 32-bit ROM, word-addressed (addr = PC[9:2]).
// Preloaded with the short test program from the Lab #2 handout (example MIF
// in section 5.1). To load a different program from a file, replace the
// initial block with $readmemh.
module instr_mem (
    input  logic [7:0]  addr,
    output logic [31:0] instr
);
    logic [31:0] mem [256];

    initial begin
        for (int i = 0; i < 256; i++)
            mem[i] = 32'h00000000; // nop (add $0,$0,$0)

        mem[0] = 32'h8C020000; // lw   $2, 0($0)   ; $2 = mem(0)  = 0x55
        mem[1] = 32'h8C030001; // lw   $3, 1($0)   ; $3 = mem(1)  = 0xAA
        mem[2] = 32'h00430820; // add  $1, $2, $3
        mem[3] = 32'hAC010003; // sw   $1, 3($0)   ; mem(3) = $1
        mem[4] = 32'h1022FFFF; // beq  $1, $2, -4  (branches to itself)
        mem[5] = 32'h1021FFFA; // beq  $1, $1, -24 (branches back to instruction 0)
    end

    assign instr = mem[addr];
endmodule

`default_nettype wire
