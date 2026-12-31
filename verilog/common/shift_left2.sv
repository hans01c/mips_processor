`default_nettype none

// Shifts a 32-bit value left by 2 bits (word -> byte offset conversion)
module shift_left2 (
    input  logic [31:0] in,
    output logic [31:0] out
);
    assign out = in << 2;
endmodule

`default_nettype wire
