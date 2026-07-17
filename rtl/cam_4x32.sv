// -----------------------------------------------------------------------------
// File        : cam_4x32.sv
// Module      : cam_4x32
// Description : 4-entry, 32-bit Content Addressable Memory (CAM).
//
//               A CAM is a memory that is searched by *content* rather than by
//               address: the caller presents a 32-bit data word and the CAM
//               returns whether that word is currently stored in any of its
//               entries (a "match" / "hit"), and if so, at which entry index
//               (0-3). If no stored, valid entry equals the search word, the
//               CAM asserts "miss".
//
//               Typical use case (relevant to data-flow integrity work): a
//               small tightly-coupled CAM can hold a working set of tagged
//               addresses/values (e.g. a shadow-stack, a set of "tainted"
//               addresses, or a capability list) that must be checked on
//               every access with single-cycle latency.
//
// Interface   :
//   Write port  - synchronous, single entry per cycle, direct-addressed by
//                 write_addr (so the CAM behaves like a normal 4x32 register
//                 file on the write side).
//   Search port - combinational (zero-latency) content search. All 4 entries
//                 are compared against search_data in parallel every cycle
//                 that search_en is high.
//   Invalidate  - clears a single entry's valid bit without disturbing the
//                 stored data (useful for cache/CAM-line eviction).
//
// Match policy: if more than one valid entry matches the search data
//               (duplicate values were written), the LOWEST index wins
//               (fixed-priority encoder, entry 0 has highest priority).
//
// Reset       : active-low, synchronous. Clears all valid bits (stored data
//               is don't-care after reset, matching typical CAM/TCAM
//               behaviour where only the valid bit is reset for area/power
//               reasons).
//
// License     : MIT (see LICENSE)
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module cam_4x32 #(
    parameter int DEPTH      = 4,
    parameter int WIDTH      = 32,
    parameter int ADDR_WIDTH = $clog2(DEPTH)
) (
    input  logic                    clk,
    input  logic                    rst_n,        // active-low, synchronous

    // Write / maintenance port
    input  logic                    write_en,
    input  logic [ADDR_WIDTH-1:0]   write_addr,
    input  logic [WIDTH-1:0]        write_data,

    input  logic                    invalidate_en,
    input  logic [ADDR_WIDTH-1:0]   invalidate_addr,

    // Search (lookup) port - combinational
    input  logic                    search_en,
    input  logic [WIDTH-1:0]        search_data,

    output logic                    match,        // 1 = hit
    output logic                    miss,         // 1 = no valid entry matched
    output logic [ADDR_WIDTH-1:0]   match_addr,   // index of matching entry (LSB priority)
    output logic [DEPTH-1:0]        match_onehot  // one-hot match vector, one bit per entry
);

    // -------------------------------------------------------------------
    // Storage arrays
    // -------------------------------------------------------------------
    logic [WIDTH-1:0] cam_data  [DEPTH];
    logic              cam_valid [DEPTH];

    // -------------------------------------------------------------------
    // Write / invalidate (synchronous)
    // -------------------------------------------------------------------
    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < DEPTH; i++) begin
                cam_valid[i] <= 1'b0;
                // cam_data left as-is; only the valid bit gates a match.
            end
        end else begin
            if (write_en) begin
                cam_data[write_addr]  <= write_data;
                cam_valid[write_addr] <= 1'b1;
            end
            // invalidate_en takes effect the same cycle as (or after) a write
            // to a *different* address; if both target the same address in
            // the same cycle, write wins (invalidate is checked first, then
            // overwritten by the write below via blocking priority in code
            // order -- kept as two independent always blocks would race, so
            // we make the precedence explicit here).
            if (invalidate_en && !(write_en && (invalidate_addr == write_addr))) begin
                cam_valid[invalidate_addr] <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------
    // Parallel compare (combinational) - the defining feature of a CAM
    // -------------------------------------------------------------------
    logic [DEPTH-1:0] hit_vec;
    genvar g;
    generate
        for (g = 0; g < DEPTH; g++) begin : gen_compare
            assign hit_vec[g] = cam_valid[g] && search_en &&
                                 (cam_data[g] == search_data);
        end
    endgenerate

    assign match_onehot = hit_vec;
    assign match         = search_en && (|hit_vec);
    assign miss          = search_en && !(|hit_vec);

    // Fixed-priority encoder: lowest matching index wins.
    always_comb begin
        match_addr = '0;
        for (int k = DEPTH - 1; k >= 0; k--) begin
            if (hit_vec[k]) match_addr = k;
        end
    end

endmodule
