`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_pftag;
`include "tb_hard_common.vh"
    localparam FIRST = 625, LAST = 632, RUN = 24, DIRTY_FROM = 8, DIRTY_N = 8;
    integer option, reads_before;
    reg [8*72-1:0] title;
    reg [ADDR_WIDTH-1:0] base;
    function [ADDR_WIDTH-1:0] run_line;
        input integer k;
        run_line = base + (option[0] ? (RUN - 1 - k) : k) * (option[1] ? 2 : 1) * LINE;
    endfunction
    task run_case;
        input integer n;
        begin
            option = n - FIRST;
            $sformat(title, "loads towards dirty lines with a wrong %0s bit (option %b)", option[2] ? "data" : "tag", option[2:0]);
            case_begin(n, title);
            base = A(3, 0, 0);
            for (i = DIRTY_FROM; i < DIRTY_FROM + DIRTY_N; i = i + 1) stw(run_line(i) + 8 * (i % 8), rv(0));
            quiesce(QUIET_CYCLES);
            count_reads_reset;
            for (i = DIRTY_FROM; i < DIRTY_FROM + DIRTY_N; i = i + 1) begin
                flip(run_line(i), !option[2], 5 * i % 50); watch_line_add(run_line(i)); end
            reads_before = axi_reads_seen;
            for (i = 0; i < DIRTY_FROM; i = i + 1) begin ldw(run_line(i)); ticks(4); end
            quiesce(QUIET_CYCLES);
            $display("  %0d line reads for %0d loads, %0d of them for the dirty lines", axi_reads_seen - reads_before, DIRTY_FROM, watch_reads);
            check(watch_reads == 0, "no line read for a dirty line that is in the cache");
            for (i = DIRTY_FROM; i < DIRTY_FROM + DIRTY_N; i = i + 1) vlw(run_line(i));
            fin;
        end
    endtask
    integer axi_reads_seen = 0;
    always @(posedge clk) if (!rst && u_mem.arvalid === 1'b1 && u_mem.arready === 1'b1) axi_reads_seen = axi_reads_seen + 1;
    initial hard_main(FIRST, LAST, "tb_hard_pftag");
endmodule
