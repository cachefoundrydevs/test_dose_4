`timescale 1ns/1ps
`include "l1d_defines.vh"
`include "tb_top_select.vh"
`define TEST_NAME "tb_l1d_merge"
module tb_l1d_merge;
`include "tb_dir_common.vh"
    reg  [WDW-1:0] d, w;
    reg  [1:0]     st;
    reg  [63:0]    expw [0:7];
    integer        sz, off, t, k, n, b;
    reg  [ADDR_WIDTH-1:0] base;
    initial begin
        errors = 0;
        repeat (16) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        n = 0;
        for (sz = 0; sz < 4; sz = sz + 1)
            for (off = 0; off < LINE; off = off + (1 << sz)) begin
                t    = 8 + n;
                base = A(t % 64, n % SETS, (n / SETS) % NB);
                for (k = 0; k < 8; k = k + 1) expw[k] = mem64(base + 8 * k);
                w = {$random, $random};
                req(C_ST, 0, sz[1:0], base + off, w, d);
                for (b = 0; b < (1 << sz); b = b + 1)
                    expw[(off + b) / 8][((off + b) % 8) * 8 +: 8] = w[b*8 +: 8];
                peek_state(base, st);
                check(st == STATE_MODIFIED, "store miss installs M");
                for (k = 0; k < 8; k = k + 1) begin
                    req(C_LD, 0, 2'd3, base + 8 * k, 0, d);
                    if (d !== expw[k]) begin
                        errors = errors + 1;
                        $display("ERROR size %0d offset %0d: word %0d = %h, expected %h", sz, off, k, d, expw[k]);
                    end
                end
                n = n + 1;
            end
        $display("%0d store misses checked", n);
        if (errors == 0) $display("TEST PASSED: tb_l1d_merge");
        else             $display("TEST FAILED: tb_l1d_merge (%0d errors)", errors);
        $finish;
    end
endmodule
