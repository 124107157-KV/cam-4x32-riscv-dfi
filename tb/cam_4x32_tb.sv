// -----------------------------------------------------------------------------
// File        : cam_4x32_tb.sv
// Testbench   : cam_4x32_tb
// Description : Self-checking testbench for cam_4x32.
//
//               Coverage:
//                 1. Reset behaviour            - all entries invalid, any
//                                                  search misses.
//                 2. Basic write + hit          - write 4 distinct entries,
//                                                  search for each, expect
//                                                  match + correct match_addr.
//                 3. Miss                       - search for a value that was
//                                                  never written.
//                 4. Overwrite                  - rewrite an existing entry
//                                                  with new data; old data
//                                                  must no longer match, new
//                                                  data must.
//                 5. Duplicate values / priority - write the same value into
//                                                  two entries, confirm the
//                                                  lowest index is reported
//                                                  and match_onehot reflects
//                                                  both entries.
//                 6. Invalidate                 - invalidate an entry, confirm
//                                                  it can no longer be matched.
//                 7. search_en gating           - confirm match/miss are both
//                                                  deasserted when search_en=0
//                                                  even if data would match.
//
//               Each check is scoreboarded with a pass/fail counter and the
//               simulation ends with a PASS/FAIL summary; $fatal-free so the
//               full suite always runs to completion and reports every
//               failure, not just the first.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module cam_4x32_tb;

    localparam int DEPTH = 4;
    localparam int WIDTH = 32;
    localparam int AW    = $clog2(DEPTH);

    logic              clk;
    logic              rst_n;
    logic              write_en;
    logic [AW-1:0]     write_addr;
    logic [WIDTH-1:0]  write_data;
    logic              invalidate_en;
    logic [AW-1:0]     invalidate_addr;
    logic              search_en;
    logic [WIDTH-1:0]  search_data;
    logic              match;
    logic              miss;
    logic [AW-1:0]     match_addr;
    logic [DEPTH-1:0]  match_onehot;

    int pass_count = 0;
    int fail_count = 0;

    // -------------------------------------------------------------------
    // DUT
    // -------------------------------------------------------------------
    cam_4x32 #(
        .DEPTH (DEPTH),
        .WIDTH (WIDTH)
    ) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .write_en        (write_en),
        .write_addr      (write_addr),
        .write_data      (write_data),
        .invalidate_en   (invalidate_en),
        .invalidate_addr (invalidate_addr),
        .search_en       (search_en),
        .search_data     (search_data),
        .match           (match),
        .miss            (miss),
        .match_addr      (match_addr),
        .match_onehot    (match_onehot)
    );

    // -------------------------------------------------------------------
    // Clock: 10ns period
    // -------------------------------------------------------------------
    always #5 clk = ~clk;

    // -------------------------------------------------------------------
    // Helper tasks
    // -------------------------------------------------------------------
    task automatic do_write(input [AW-1:0] addr, input [WIDTH-1:0] data);
        @(negedge clk);
        write_en   = 1'b1;
        write_addr = addr;
        write_data = data;
        @(negedge clk);
        write_en   = 1'b0;
    endtask

    task automatic do_invalidate(input [AW-1:0] addr);
        @(negedge clk);
        invalidate_en   = 1'b1;
        invalidate_addr = addr;
        @(negedge clk);
        invalidate_en   = 1'b0;
    endtask

    task automatic do_search(input [WIDTH-1:0] data);
        search_en   = 1'b1;
        search_data = data;
        #1; // allow combinational logic to settle
    endtask

    task automatic clear_search();
        search_en   = 1'b0;
        search_data = '0;
        #1;
    endtask

    task automatic check(input string name, input logic cond);
        if (cond) begin
            pass_count++;
            $display("[PASS] %s", name);
        end else begin
            fail_count++;
            $display("[FAIL] %s", name);
        end
    endtask

    // -------------------------------------------------------------------
    // Stimulus
    // -------------------------------------------------------------------
    initial begin
        // Initialize
        clk             = 1'b0;
        rst_n           = 1'b0;
        write_en        = 1'b0;
        write_addr      = '0;
        write_data      = '0;
        invalidate_en   = 1'b0;
        invalidate_addr = '0;
        search_en       = 1'b0;
        search_data     = '0;

        // ---- 1. Reset behaviour ----
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        do_search(32'hDEAD_BEEF);
        check("reset: search on empty CAM misses", (miss === 1'b1) && (match === 1'b0));
        clear_search();

        // ---- 2. Basic write + hit ----
        do_write(2'd0, 32'h1111_1111);
        do_write(2'd1, 32'h2222_2222);
        do_write(2'd2, 32'h3333_3333);
        do_write(2'd3, 32'h4444_4444);

        do_search(32'h1111_1111);
        check("basic: entry 0 hits", match && (match_addr == 2'd0));
        clear_search();

        do_search(32'h3333_3333);
        check("basic: entry 2 hits", match && (match_addr == 2'd2));
        clear_search();

        do_search(32'h4444_4444);
        check("basic: entry 3 hits", match && (match_addr == 2'd3));
        clear_search();

        // ---- 3. Miss ----
        do_search(32'h9999_9999);
        check("miss: unwritten value misses", miss && !match);
        clear_search();

        // ---- 4. Overwrite ----
        do_write(2'd1, 32'hAAAA_AAAA); // entry 1 was 0x2222_2222

        do_search(32'h2222_2222);
        check("overwrite: old value no longer matches", miss && !match);
        clear_search();

        do_search(32'hAAAA_AAAA);
        check("overwrite: new value matches at entry 1", match && (match_addr == 2'd1));
        clear_search();

        // ---- 5. Duplicate values / priority (lowest index wins) ----
        do_write(2'd2, 32'h5555_5555);
        do_write(2'd3, 32'h5555_5555); // same value as entry 2, but entry 2 < 3

        do_search(32'h5555_5555);
        check("duplicate: lowest index (2) wins priority", match && (match_addr == 2'd2));
        check("duplicate: onehot shows both entries 2 and 3",
              match_onehot == (4'b0100 | 4'b1000));
        clear_search();

        // ---- 6. Invalidate ----
        do_invalidate(2'd0); // entry 0 held 0x1111_1111

        do_search(32'h1111_1111);
        check("invalidate: invalidated entry no longer matches", miss && !match);
        clear_search();

        // Re-write the same address after invalidation should work again
        do_write(2'd0, 32'h1111_1111);
        do_search(32'h1111_1111);
        check("invalidate: entry usable again after re-write", match && (match_addr == 2'd0));
        clear_search();

        // ---- 7. search_en gating ----
        search_en   = 1'b0;
        search_data = 32'hAAAA_AAAA; // would match entry 1 if search_en were 1
        #1;
        check("gating: match/miss both low when search_en=0", !match && !miss);

        // -------------------------------------------------------------
        // Summary
        // -------------------------------------------------------------
        $display("--------------------------------------------------");
        $display("TEST SUMMARY: %0d passed, %0d failed", pass_count, fail_count);
        if (fail_count == 0)
            $display("RESULT: ALL TESTS PASSED");
        else
            $display("RESULT: FAILURES PRESENT");
        $display("--------------------------------------------------");

        $finish;
    end

    // Safety timeout
    initial begin
        #10000;
        $display("[FAIL] Testbench timeout - simulation did not finish");
        $finish;
    end

    // Optional waveform dump for debugging
    initial begin
        $dumpfile("cam_4x32_tb.vcd");
        $dumpvars(0, cam_4x32_tb);
    end

endmodule
