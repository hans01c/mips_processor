`default_nettype none

// Data memory: 256 x 32-bit RAM, word-addressed (addr = ALUResult[7:0]).
// Combinational read, synchronous write. Preloaded per the Lab #2 handout
// (example data MIF in section 5.1): mem(0)=0x55, mem(1)=0xAA.
module data_mem (
    input  logic        clk,
    input  logic [7:0]  addr,
    input  logic [31:0] write_data,
    input  logic        mem_read,
    input  logic        mem_write,
    output logic [31:0] read_data
);
    logic [31:0] mem [256];

    initial begin
        for (int i = 0; i < 256; i++)
            mem[i] = 32'h00000000;
        mem[0] = 32'h00000055;
        mem[1] = 32'h000000AA;
    end

    assign read_data = mem[addr];

    always_ff @(posedge clk) begin
        if (mem_write)
            mem[addr] <= write_data;
    end
endmodule

`default_nettype wire
