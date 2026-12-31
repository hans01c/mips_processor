`default_nettype none

// A small direct-mapped data cache in front of data_mem.sv. It introduces the
// project's first real STRUCTURAL hazard: a load miss takes MISS_LATENCY
// cycles, during which `ready` drops and mips_pipeline.sv must freeze the front
// of the pipeline (see mem_stall there) instead of advancing.
//
// Policy: only reads are cached. Writes are always write-through to the backing
// store and always finish in 1 cycle (if the line is cached it is updated too,
// so a write never leaves a stale hit behind). Writes never stall; only load
// misses do.
module data_cache #(
    parameter int INDEX_BITS   = 3,  // 8 lines, 1 word per line
    parameter int MISS_LATENCY = 3   // cycles needed to service a miss (>=1)
) (
    input  logic        clk,
    input  logic        rst,
    input  logic [7:0]  addr,
    input  logic [31:0] write_data,
    input  logic        mem_read,
    input  logic        mem_write,
    output logic [31:0] read_data,
    output logic        ready, // 0 while a load miss is being serviced
    output logic        hit    // debug/statistics: did this cycle's read hit? (only meaningful when mem_read is set)
);
    localparam int DEPTH    = 1 << INDEX_BITS;
    localparam int TAG_BITS = 8 - INDEX_BITS;
    localparam int CNT_BITS = (MISS_LATENCY <= 1) ? 1 : $clog2(MISS_LATENCY);

    logic                valid_mem [DEPTH];
    logic [TAG_BITS-1:0] tag_mem   [DEPTH];
    logic [31:0]         line_mem  [DEPTH];

    logic [INDEX_BITS-1:0] idx;
    logic [TAG_BITS-1:0]   tag;
    assign idx = addr[INDEX_BITS-1:0];
    assign tag = addr[7:INDEX_BITS];

    logic cache_hit;
    assign cache_hit = valid_mem[idx] && (tag_mem[idx] == tag);
    assign hit        = cache_hit;

    logic        servicing_miss;
    logic [CNT_BITS-1:0] miss_counter;
    logic        completing; // the cycle in which the miss finishes and delivers its data
    assign completing = servicing_miss && (miss_counter == (MISS_LATENCY - 1));

    assign ready     = mem_write || !mem_read || (cache_hit && !servicing_miss) || completing;
    assign read_data = completing ? backing_read_data : line_mem[idx];

    logic [31:0] backing_read_data;
    data_mem u_backing (
        .clk(clk),
        .addr(addr),
        .write_data(write_data),
        .mem_read(mem_read),
        .mem_write(mem_write),
        .read_data(backing_read_data)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            servicing_miss <= 1'b0;
            miss_counter    <= '0;
            for (int i = 0; i < DEPTH; i++) begin
                valid_mem[i] <= 1'b0;
                tag_mem[i]   <= '0;
            end
        end else if (mem_write) begin
            if (cache_hit)
                line_mem[idx] <= write_data; // write-through + update-on-hit
        end else if (mem_read) begin
            if (servicing_miss) begin
                if (completing) begin
                    servicing_miss <= 1'b0;
                    valid_mem[idx]  <= 1'b1;
                    tag_mem[idx]    <= tag;
                    line_mem[idx]   <= backing_read_data;
                end else begin
                    miss_counter <= miss_counter + 1'b1;
                end
            end else if (!cache_hit) begin
                servicing_miss <= 1'b1;
                miss_counter    <= '0;
            end
        end
    end
endmodule

`default_nettype wire
