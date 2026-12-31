`default_nettype none

// Sign-extends a 16-bit immediate to 32 bits
module sign_extend (
    input  logic [15:0] in,
    output logic [31:0] out
);
    assign out = {{16{in[15]}}, in};
endmodule

`default_nettype wire
