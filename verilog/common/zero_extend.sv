`default_nettype none

// Zero-extends a 16-bit immediate to 32 bits. Needed by `andi`/`ori`: unlike
// `addi`/`lw`/`sw`/branches, MIPS zero-extends the immediate of logical
// operations. Sign extension would be wrong whenever bit 15 is 1 (e.g.
// `andi $t0,$t1,0xFF00` should AND with 0x0000FF00, but would AND with
// 0xFFFFFF00 instead).
module zero_extend (
    input  logic [15:0] in,
    output logic [31:0] out
);
    assign out = {16'b0, in};
endmodule

`default_nettype wire
