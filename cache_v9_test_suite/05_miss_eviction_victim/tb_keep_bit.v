`timescale 1ns/1ps
`include "l1d_defines.vh"
`include "tb_top_select.vh"
`define TEST_NAME "tb_keep_bit"
`define TB_NO_ECC_EVENTS
module tb_keep_bit;
`include "tb_dir_common.vh"
    localparam PKT_WIDTH     = 588;
    localparam PKT_KEEP_BIT  = 0;
    localparam PKT_PD_BIT    = 1;
    localparam PKT_RW_BIT    = 523;
    localparam PKT_ADDR_LSB  = 524;
    localparam LOG_MAX       = 1024;
    localparam LINE_SHIFT    = 6;
    wire [3:0]              mon_req_valid;
    wire [3:0]              mon_req_ready;
    wire [4*PKT_WIDTH-1:0]  mon_req_bus;
`ifdef L1D_SINGLE_PORT_TOP
    assign mon_req_valid = dut.l1_dcache_req_valid_bus;
    assign mon_req_ready = dut.s0_dcache_req_ready_bus;
    assign mon_req_bus   = dut.l1_dcache_req_bus;
`else
    assign mon_req_valid = dut.u_ports.l1_dcache_req_valid_bus;
    assign mon_req_ready = dut.u_ports.s0_dcache_req_ready_bus;
    assign mon_req_bus   = dut.u_ports.l1_dcache_req_bus;
`endif
    reg  [63:0]  log_line [0:LOG_MAX-1];
    reg          log_rw   [0:LOG_MAX-1];
    reg          log_pd   [0:LOG_MAX-1];
    reg          log_bit0 [0:LOG_MAX-1];
    integer      log_port [0:LOG_MAX-1];
    integer      log_cyc  [0:LOG_MAX-1];
    integer      log_n = 0;
    integer      mon_port;
    reg  [PKT_WIDTH-1:0] mon_packet;
    reg  [63:0]  mon_line;
    always @(posedge clk) begin : keep_monitor_proc
        if (!rst) begin
            for (mon_port = 0; mon_port < 4; mon_port = mon_port + 1) begin
                if (mon_req_valid[mon_port] && mon_req_ready[mon_port]) begin
                    mon_packet = mon_req_bus[mon_port*PKT_WIDTH +: PKT_WIDTH];
                    mon_line   = mon_packet[PKT_ADDR_LSB +: 64] >> LINE_SHIFT;
                    $display("KEEPMON cyc %0d port %0d %s line %h PD %b bit0 %b", cyc, mon_port,
                             mon_packet[PKT_RW_BIT] ? "WRITE" : "READ ", mon_line, mon_packet[PKT_PD_BIT], mon_packet[PKT_KEEP_BIT]);
                    if (mon_line[1:0] != mon_port[1:0]) begin
                        errors = errors + 1;
                        $display("ERROR %0t: line %h (bank %0d) sent on L2 bank port %0d", $time, mon_line, mon_line[1:0], mon_port);
                    end
                    if (!mon_packet[PKT_RW_BIT] && mon_packet[PKT_PD_BIT]) begin
                        errors = errors + 1;
                        $display("ERROR %0t: line %h read with PD 1", $time, mon_line);
                    end
                    if (mon_packet[PKT_RW_BIT] && !mon_packet[PKT_PD_BIT]) begin
                        if (mon_packet[PKT_KEEP_BIT] || (`L1D_REPORT_CLEAN_EVICT == 0)) begin
                            errors = errors + 1;
                            $display("ERROR %0t: line %h evict (RW 1, PD 0) with Keep %b (REPORT_CLEAN_EVICT %0d)", $time,
                                     mon_line, mon_packet[PKT_KEEP_BIT], `L1D_REPORT_CLEAN_EVICT);
                        end
                    end
                    if (log_n < LOG_MAX) begin
                        log_line[log_n] = mon_line;
                        log_rw[log_n]   = mon_packet[PKT_RW_BIT];
                        log_pd[log_n]   = mon_packet[PKT_PD_BIT];
                        log_bit0[log_n] = mon_packet[PKT_KEEP_BIT];
                        log_port[log_n] = mon_port;
                        log_cyc[log_n]  = cyc;
                    end
                    log_n = log_n + 1;
                end
            end
        end
    end
    task wait_packet;
        input  [63:0]  line;
        input          rw;
        input  integer from;
        input  integer max_cycles;
        output integer found;
        integer waited, k;
        begin
            found = -1; waited = 0;
            while (found < 0 && waited <= max_cycles) begin
                for (k = from; k < log_n && k < LOG_MAX; k = k + 1)
                    if (found < 0 && log_line[k] == line && log_rw[k] == rw) found = k;
                if (found < 0) begin @(negedge clk); waited = waited + 1; end
            end
        end
    endtask
    task maintenance;
        input          is_flush;
        output integer waited;
        begin
            @(negedge clk);
            if (is_flush) flush = 1'b1; else clean = 1'b1;
            @(negedge clk);
            flush = 1'b0; clean = 1'b0;
            waited = 0;
            while (!(is_flush ? flush_complete : clean_complete) && waited < 50000) begin @(negedge clk); waited = waited + 1; end
            check(waited < 50000, is_flush ? "flush_complete never came" : "clean_complete never came");
        end
    endtask
    reg  [WDW-1:0] rd;
    reg  [1:0]     st;
    integer        mark, found, waited, k, n_wb, n_wb_bad;
    reg  [ADDR_WIDTH-1:0] a_load, a_store, a_clean, ev_addr;
    localparam [63:0] V_CLEAN = 64'hC1EA_0000_0000_0003;
    localparam [63:0] V_FLUSH = 64'hF105_0000_0000_0004;
    initial begin
        a_load  = A(5, 1, 1);
        a_store = A(6, 2, 2);
        a_clean = A(7, 3, 3);
        repeat (5) @(negedge clk);
        rst = 1'b0;
        repeat (20) @(negedge clk);
        mark = log_n;
        req(C_LD, 0, 3, a_load, 0, rd);
        wait_packet(a_load >> LINE_SHIFT, 1'b0, mark, 200, found);
        check(found >= 0, "T1 load miss: no read packet for the line");
        if (found >= 0) check(log_bit0[found] == 1'b0, "T1 load miss: read with bit [0] (RU) = 1, expected 0 (Read)");
        $display("T1 load miss: read packet %0d, bit0 %b", found, (found >= 0) ? log_bit0[found] : 1'bx);
        mark = log_n;
        req(C_ST, 0, 3, a_store, 64'h5707_0000_0000_0002, rd);
        wait_packet(a_store >> LINE_SHIFT, 1'b0, mark, 200, found);
        check(found >= 0, "T2 store miss: no read packet for the line");
        if (found >= 0) check(log_bit0[found] == 1'b1, "T2 store miss: read with bit [0] (RU) = 0, expected 1 (ReadUnique)");
        $display("T2 store miss: read packet %0d, bit0 %b", found, (found >= 0) ? log_bit0[found] : 1'bx);
        req(C_ST, 0, 3, a_clean, V_CLEAN, rd);
        idle(20);
        mark = log_n;
        maintenance(1'b0, waited);
        wait_packet(a_clean >> LINE_SHIFT, 1'b1, mark, 2000, found);
        check(found >= 0, "T3 clean: no write-back of the stored line");
        if (found >= 0) begin
            check(log_pd[found] == 1'b1,   "T3 clean: write-back with PD = 0");
            check(log_bit0[found] == 1'b1, "T3 clean: write-back with bit [0] (Keep) = 0, expected 1 (clean walk keeps the line)");
        end
        $display("T3 clean: write-back packet %0d, bit0 %b (clean_complete after %0d cycles)", found, (found >= 0) ? log_bit0[found] : 1'bx, waited);
        wait_packet(a_store >> LINE_SHIFT, 1'b1, mark, 2000, found);
        check(found >= 0, "T3 clean: no write-back of the T2 line (dirty since T2)");
        if (found >= 0) check(log_bit0[found] == 1'b1, "T3 clean: T2 line written back with bit [0] = 0, expected 1");
        idle(200);
        for (k = mark; k < log_n && k < LOG_MAX; k = k + 1)
            if (log_rw[k] && log_pd[k] && !log_bit0[k]) begin
                errors = errors + 1;
                $display("ERROR: T3 clean window: write-back of line %h with Keep = 0 (packet %0d)", log_line[k], k);
            end
        check(mem64(a_clean) == V_CLEAN, "T3 clean: memory does not hold the stored value after the clean write-back");
        peek_state(a_clean, st);
        check(st != STATE_INVALID, "T3 clean: the line left L1D (a clean walk keeps it)");
        $display("T3 clean: line state after the clean %0d (expected valid, not modified)", st);
        req(C_ST, 0, 3, a_clean, V_FLUSH, rd);
        idle(20);
        mark = log_n;
        maintenance(1'b1, waited);
        wait_packet(a_clean >> LINE_SHIFT, 1'b1, mark, 2000, found);
        check(found >= 0, "T4 flush: no write-back of the stored line");
        if (found >= 0) begin
            check(log_pd[found] == 1'b1,   "T4 flush: write-back with PD = 0");
            check(log_bit0[found] == 1'b0, "T4 flush: write-back with bit [0] (Keep) = 1, expected 0 (flush: the line leaves)");
        end
        $display("T4 flush: write-back packet %0d, bit0 %b (flush_complete after %0d cycles)", found, (found >= 0) ? log_bit0[found] : 1'bx, waited);
        idle(200);
        for (k = mark; k < log_n && k < LOG_MAX; k = k + 1)
            if (log_rw[k] && log_bit0[k]) begin
                errors = errors + 1;
                $display("ERROR: T4 flush window: write-back of line %h with Keep = 1 (packet %0d)", log_line[k], k);
            end
        check(mem64(a_clean) == V_FLUSH, "T4 flush: memory does not hold the stored value after the flush write-back");
        peek_state(a_clean, st);
        check(st == STATE_INVALID, "T4 flush: the line is still in L1D after the flush");
        mark = log_n;
        for (k = 0; k < 8; k = k + 1) begin
            ev_addr = A(10 + k, 0, 0);
            req(C_ST, 0, 3, ev_addr, 64'hE000_0000_0000_0000 + k, rd);
        end
        idle(2000);
        n_wb = 0; n_wb_bad = 0;
        for (k = mark; k < log_n && k < LOG_MAX; k = k + 1)
            if (log_rw[k] && (log_pd[k] || log_bit0[k])) begin
                n_wb = n_wb + 1;
                if (log_bit0[k] || !log_pd[k]) begin
                    n_wb_bad = n_wb_bad + 1;
                    $display("ERROR: T5 eviction write-back of line %h with bit0 %b PD %b (expected bit0 0, PD 1)", log_line[k], log_bit0[k], log_pd[k]);
                end
            end
        errors = errors + n_wb_bad;
        check(n_wb >= 1, "T5 eviction: no write-back seen (8 dirty lines into 2 ways + 2 victim slots)");
        $display("T5 eviction: %0d write-backs, %0d with a wrong bit [0] / PD", n_wb, n_wb_bad);
        for (k = 0; k < 8; k = k + 1) begin
            ev_addr = A(10 + k, 0, 0);
            req(C_LD, 0, 3, ev_addr, 0, rd);
            check(rd == 64'hE000_0000_0000_0000 + k, "T5 eviction: a stored value was lost");
        end
        idle(50);
        $display("tb_keep_bit: %0d request packets logged, %0d errors", log_n, errors);
        if (errors == 0) $display("TEST PASSED: %0s", `TEST_NAME);
        else             $display("TEST FAILED: %0s (%0d errors)", `TEST_NAME, errors);
        $finish;
    end
endmodule
