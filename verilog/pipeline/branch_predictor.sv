`default_nettype none

// Direct-mapped branch target buffer (BTB). Each entry uses a 2-bit saturating
// counter to predict taken/not-taken (0,1 = predict not-taken; 2,3 = predict
// taken) and is tag-checked against the rest of the PC, so an aliased entry
// always reports "no prediction" and falls back to not-taken. It never returns
// a wrong target; at worst it guesses the direction wrong.
//
// Replaces the old static predict-not-taken scheme in mips_pipeline.sv: IF does
// a combinational lookup with the current PC every cycle and, on a taken
// prediction, speculatively fetches from `predict_target` instead of PC+4. Once
// the branch actually resolves in EX, EX verifies the guess and retrains the
// table every time, whether the guess was right or wrong.
module branch_predictor #(
    parameter int INDEX_BITS = 6
) (
    input  logic        clk,
    input  logic        rst,

    // Lookup - IF stage, combinational
    input  logic [31:0] lookup_addr,
    output logic         predict_taken,
    output logic [31:0]  predict_target,

    // Update - EX stage, once per resolved branch
    input  logic         update_en,
    input  logic [31:0]  update_addr,
    input  logic         update_taken,
    input  logic [31:0]  update_target
);
    localparam int DEPTH    = 1 << INDEX_BITS;
    localparam int TAG_BITS = 32 - INDEX_BITS - 2; // the low 2 bits are always 0 (word-aligned)

    logic                valid_mem   [DEPTH];
    logic [TAG_BITS-1:0] tag_mem     [DEPTH];
    logic [1:0]          counter_mem [DEPTH];
    logic [31:0]         target_mem  [DEPTH];

    logic [INDEX_BITS-1:0] lookup_idx, update_idx;
    logic [TAG_BITS-1:0]   lookup_tag, update_tag;

    assign lookup_idx = lookup_addr[INDEX_BITS+1:2];
    assign lookup_tag = lookup_addr[31:INDEX_BITS+2];
    assign update_idx = update_addr[INDEX_BITS+1:2];
    assign update_tag = update_addr[31:INDEX_BITS+2];

    logic lookup_hit;
    assign lookup_hit     = valid_mem[lookup_idx] && (tag_mem[lookup_idx] == lookup_tag);
    assign predict_taken  = lookup_hit && counter_mem[lookup_idx][1]; // counter >= 2
    assign predict_target = target_mem[lookup_idx];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < DEPTH; i++) begin
                valid_mem[i]   <= 1'b0;
                tag_mem[i]     <= '0;
                counter_mem[i] <= 2'b00;
                target_mem[i]  <= 32'd0;
            end
        end else if (update_en) begin
            valid_mem[update_idx]   <= 1'b1;
            tag_mem[update_idx]     <= update_tag;
            target_mem[update_idx]  <= update_target;
            counter_mem[update_idx] <= update_taken
                ? ((counter_mem[update_idx] == 2'b11) ? 2'b11 : counter_mem[update_idx] + 2'b01)
                : ((counter_mem[update_idx] == 2'b00) ? 2'b00 : counter_mem[update_idx] - 2'b01);
        end
    end
endmodule

`default_nettype wire
