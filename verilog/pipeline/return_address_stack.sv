`default_nettype none

// A small LIFO that predicts the target of `jr` at fetch, aimed at the common
// pattern "jr $ra returns from the jal that just pushed this address".
// `jal` pushes (the return address, PC+4, in the cycle it resolves in ID); a
// `jr` being fetched in IF peeks/pops. The prediction is only ever a
// *speculative hint*: mips_pipeline.sv always re-verifies it in EX against the
// real, forwarded value of $rs and corrects a wrong guess (2-stage flush, just
// like a branch misprediction). A wrong or missing prediction is therefore
// never a correctness bug, only a missed chance at a stall-free return (see
// docs/design_notes.md #15).
//
// push_en and pop_en can be asserted in the same cycle (a jal resolving in ID
// while an unrelated jr is being fetched in IF). In that case the pushed value
// simply replaces the current top and the depth does not change, which is the
// correct LIFO behavior for "pop, then push" in one cycle.
//
// The depth is small and saturating: a push beyond DEPTH overwrites the
// top-of-stack entry instead of growing further (as real hardware RASes do).
// This only means that, for calls nested deeper than DEPTH, the return-address
// prediction degrades to "no prediction", which EX catches and corrects like
// any other mispredict. It never affects correctness.
module return_address_stack #(
    parameter int DEPTH = 8
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        push_en,
    input  logic [31:0] push_addr,
    input  logic        pop_en,
    output logic [31:0] top_addr,
    output logic        valid
);
    localparam int PTR_W = $clog2(DEPTH + 1);

    logic [31:0]      mem [DEPTH];
    logic [PTR_W-1:0] sp; // number of valid entries; the top is mem[sp-1]

    // Clamped so that an empty stack (sp==0) reads mem[0] instead of wrapping
    // around to an out-of-range index. It makes no practical difference, because
    // `valid` (which gates every use of `top_addr`) is always 0 in that case.
    logic [PTR_W-1:0] top_idx;
    assign top_idx  = (sp == '0) ? '0 : (sp - 1'b1);
    assign valid    = (sp != '0);
    assign top_addr = mem[top_idx];

    always_ff @(posedge clk) begin
        if (rst) begin
            sp <= '0;
        end else if (push_en && pop_en) begin
            // Net depth unchanged: replace the current top (if the stack was
            // empty, this degenerates into a plain push)
            if (sp == '0) begin
                mem[0] <= push_addr;
                sp     <= sp + 1'b1;
            end else begin
                mem[sp - 1'b1] <= push_addr;
            end
        end else if (push_en) begin
            if (sp != DEPTH) begin
                mem[sp] <= push_addr;
                sp      <= sp + 1'b1;
            end else begin
                mem[sp - 1'b1] <= push_addr; // saturated: overwrite the top
            end
        end else if (pop_en) begin
            if (sp != '0) sp <= sp - 1'b1;
        end
    end
endmodule

`default_nettype wire
