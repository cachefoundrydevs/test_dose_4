`timescale 1ns/1ps
`include "l1d_defines.vh"
`include "tb_top_select.vh"
`define TEST_NAME "tb_evict"
`define TB_NO_ECC_EVENTS
module tb_evict;
`include "tb_dir_common.vh"
    localparam PKT_WIDTH     = 588;
    localparam PKT_KEEP_BIT  = 0;
    localparam PKT_PD_BIT    = 1;
    localparam PKT_RW_BIT    = 523;
    localparam PKT_ADDR_LSB  = 524;
    localparam LOG_MAX       = 2048;
    localparam LINE_SHIFT    = 6;
    localparam EXPECT_EVICT  = (`L1D_REPORT_CLEAN_EVICT != 0);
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
    integer      log_n = 0;
    integer      n_evict_all = 0;
    integer      mon_port;
    reg  [PKT_WIDTH-1:0] mon_packet;
    reg  [63:0]  mon_line;
    always @(posedge clk) begin : evict_monitor_proc
        if (!rst) begin
            for (mon_port = 0; mon_port < 4; mon_port = mon_port + 1) begin
                if (mon_req_valid[mon_port] && mon_req_ready[mon_port]) begin
                    mon_packet = mon_req_bus[mon_port*PKT_WIDTH +: PKT_WIDTH];
                    mon_line   = mon_packet[PKT_ADDR_LSB +: 64] >> LINE_SHIFT;
                    $display("EVICTMON cyc %0d port %0d %s line %h PD %b bit0 %b", cyc, mon_port,
                             !mon_packet[PKT_RW_BIT] ? "READ     " : (mon_packet[PKT_PD_BIT] ? "WRITEBACK" : "EVICT    "),
                             mon_line, mon_packet[PKT_PD_BIT], mon_packet[PKT_KEEP_BIT]);
                    if (mon_line[1:0] != mon_port[1:0]) begin
                        errors = errors + 1;
                        $display("ERROR %0t: line %h (bank %0d) sent on L2 bank port %0d", $time, mon_line, mon_line[1:0], mon_port);
                    end
                    if (!mon_packet[PKT_RW_BIT] && mon_packet[PKT_PD_BIT]) begin
                        errors = errors + 1;
                        $display("ERROR %0t: line %h read with PD 1", $time, mon_line);
                    end
                    if (mon_packet[PKT_RW_BIT] && !mon_packet[PKT_PD_BIT]) begin
                        n_evict_all = n_evict_all + 1;
                        if (mon_packet[PKT_KEEP_BIT]) begin
                            errors = errors + 1;
                            $display("ERROR %0t: evict of line %h with Keep 1 (a clean-walk line is always dirty)", $time, mon_line);
                        end
                        if (!EXPECT_EVICT) begin
                            errors = errors + 1;
                            $display("ERROR %0t: evict of line %h with REPORT_CLEAN_EVICT = 0", $time, mon_line);
                        end
                    end
                    if (log_n < LOG_MAX) begin
                        log_line[log_n] = mon_line;
                        log_rw[log_n]   = mon_packet[PKT_RW_BIT];
                        log_pd[log_n]   = mon_packet[PKT_PD_BIT];
                        log_bit0[log_n] = mon_packet[PKT_KEEP_BIT];
                    end
                    log_n = log_n + 1;
                end
            end
        end
    end
    always @(posedge clk) begin : offered_slot_monitor_proc
        if (!rst) begin
            if (dut.u_ports.u_dcache.g_bank[0].u_bank.u_victim_cache.wb_active &&
                dut.u_ports.u_dcache.g_bank[0].u_bank.u_victim_cache.slot_state[dut.u_ports.u_dcache.g_bank[0].u_bank.u_victim_cache.wb_slot] != 2'd3) begin
                errors = errors + 1; $display("ERROR %0t: bank 0 offers a victim-cache slot that is not WBPEND", $time);
            end
            if (dut.u_ports.u_dcache.g_bank[1].u_bank.u_victim_cache.wb_active &&
                dut.u_ports.u_dcache.g_bank[1].u_bank.u_victim_cache.slot_state[dut.u_ports.u_dcache.g_bank[1].u_bank.u_victim_cache.wb_slot] != 2'd3) begin
                errors = errors + 1; $display("ERROR %0t: bank 1 offers a victim-cache slot that is not WBPEND", $time);
            end
            if (dut.u_ports.u_dcache.g_bank[2].u_bank.u_victim_cache.wb_active &&
                dut.u_ports.u_dcache.g_bank[2].u_bank.u_victim_cache.slot_state[dut.u_ports.u_dcache.g_bank[2].u_bank.u_victim_cache.wb_slot] != 2'd3) begin
                errors = errors + 1; $display("ERROR %0t: bank 2 offers a victim-cache slot that is not WBPEND", $time);
            end
            if (dut.u_ports.u_dcache.g_bank[3].u_bank.u_victim_cache.wb_active &&
                dut.u_ports.u_dcache.g_bank[3].u_bank.u_victim_cache.slot_state[dut.u_ports.u_dcache.g_bank[3].u_bank.u_victim_cache.wb_slot] != 2'd3) begin
                errors = errors + 1; $display("ERROR %0t: bank 3 offers a victim-cache slot that is not WBPEND", $time);
            end
        end
    end
    task count_packets;
        input  [63:0]  line;
        input  integer kind;
        input  integer from;
        output integer count;
        integer k;
        begin
            count = 0;
            for (k = from; k < log_n && k < LOG_MAX; k = k + 1)
                if (log_line[k] == line &&
                    ((kind == 0 && !log_rw[k]) || (kind == 1 && log_rw[k] && log_pd[k]) || (kind == 2 && log_rw[k] && !log_pd[k])))
                    count = count + 1;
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
    task line_absent;
        input  [ADDR_WIDTH-1:0] a;
        output                  absent;
        reg [1:0] st_l;
        reg       found_l, dirty_l, shared_l;
        reg [2:0] vst_l;
        begin
            peek_state(a, st_l);
            peek_vc(a, found_l, vst_l, dirty_l, shared_l);
            absent = (st_l == STATE_INVALID) && !found_l;
        end
    endtask
    reg  [WDW-1:0]        rd;
    reg  [1:0]            st;
    reg                   absent, vc_found, vc_dirty, vc_shared;
    reg  [2:0]            vc_state;
    integer               mark, waited, k, n, n_wb, n_ev, n_ev_known, vc_line_k;
    reg  [ADDR_WIDTH-1:0] a_set [0:4];
    reg  [ADDR_WIDTH-1:0] a_vc  [0:2];
    reg  [ADDR_WIDTH-1:0] a_flush, a_fence, a_dirty;
    localparam [63:0] V_DIRTY = 64'hD1A7_0000_0000_00F0;
    initial begin
        a_set[0] = A(20, 1, 0); a_set[1] = A(27, 1, 0); a_set[2] = A(23, 1, 0); a_set[3] = A(34, 1, 0); a_set[4] = A(25, 1, 0);
        a_vc[0]  = A(40, 0, 3); a_vc[1]  = A(47, 0, 3); a_vc[2]  = A(43, 0, 3);
        a_flush = A(30, 2, 1);
        a_fence = A(31, 3, 2);
        a_dirty = A(50, 1, 2);
        repeat (5) @(negedge clk);
        rst = 1'b0;
        repeat (20) @(negedge clk);
        $display("tb_evict: REPORT_CLEAN_EVICT = %0d", `L1D_REPORT_CLEAN_EVICT);
        mark = log_n;
        for (k = 0; k < 5; k = k + 1) req(C_LD, 0, 3, a_set[k], 0, rd);
        idle(500);
        n_ev_known = 0;
        for (k = 0; k < 5; k = k + 1) begin
            count_packets(a_set[k] >> LINE_SHIFT, 1, mark, n_wb);
            check(n_wb == 0, "A: a clean line was written back with PD 1");
            count_packets(a_set[k] >> LINE_SHIFT, 2, mark, n_ev);
            if (n_ev > 0) begin
                n_ev_known = n_ev_known + n_ev;
                line_absent(a_set[k], absent);
                check(absent, "A: an evict was sent for a line that is still in L1D");
                $display("A: evict of line %h (line %0d of the set), absent from L1D %b", a_set[k] >> LINE_SHIFT, k, absent);
            end
        end
        if (EXPECT_EVICT) check(n_ev_known >= 1, "A: no evict of a clean victim once the victim cache was full");
        else              check(n_ev_known == 0, "A: evict with REPORT_CLEAN_EVICT = 0");
        $display("A: %0d evicts of the 5 lines", n_ev_known);
        req(C_LD, 0, 3, a_flush, 0, rd);
        idle(20);
        peek_state(a_flush, st);
        check(st != STATE_INVALID, "B: the loaded line is not in L1D before the flush");
        mark = log_n;
        maintenance(1'b1, waited);
        idle(50);
        count_packets(a_flush >> LINE_SHIFT, 1, mark, n_wb);
        count_packets(a_flush >> LINE_SHIFT, 2, mark, n_ev);
        check(n_wb == 0, "B: flush of a clean line sent a write-back (PD 1)");
        if (EXPECT_EVICT) check(n_ev == 1, "B: flush of a clean line did not send exactly one evict for it");
        else              check(n_ev == 0, "B: evict with REPORT_CLEAN_EVICT = 0");
        line_absent(a_flush, absent);
        check(absent, "B: the line is still in L1D after the flush");
        for (k = 0; k < 5; k = k + 1) begin
            count_packets(a_set[k] >> LINE_SHIFT, 1, mark, n_wb);
            check(n_wb == 0, "B: a clean line of A was written back with PD 1 by the flush");
        end
        $display("B: flush after %0d cycles; line %h: %0d write-backs, %0d evicts", waited, a_flush >> LINE_SHIFT, n_wb, n_ev);
        req(C_LD, 0, 3, a_fence, 0, rd);
        idle(20);
        mark = log_n;
        maintenance(1'b0, waited);
        idle(50);
        count_packets(a_fence >> LINE_SHIFT, 1, mark, n_wb);
        count_packets(a_fence >> LINE_SHIFT, 2, mark, n_ev);
        check(n_wb == 0 && n_ev == 0, "C: clean (fence.i) of a clean line sent a packet for it");
        n = 0;
        for (k = mark; k < log_n && k < LOG_MAX; k = k + 1) if (log_rw[k] && log_pd[k]) n = n + 1;
        check(n == 0, "C: clean of a cache without dirty lines sent a write-back");
        peek_state(a_fence, st);
        check(st != STATE_INVALID, "C: the clean walk dropped a clean line (it must keep it)");
        $display("C: clean after %0d cycles; line %h state %0d, %0d packets for it", waited, a_fence >> LINE_SHIFT, st, n_wb + n_ev);
        mark = log_n;
        for (k = 0; k < 3; k = k + 1) req(C_LD, 0, 3, a_vc[k], 0, rd);
        idle(50);
        vc_line_k = -1;
        for (k = 0; k < 3; k = k + 1) begin
            peek_vc(a_vc[k], vc_found, vc_state, vc_dirty, vc_shared);
            if (vc_found && vc_state == VC_SLOT_VALID && !vc_dirty && vc_line_k < 0) vc_line_k = k;
        end
        check(vc_line_k >= 0, "D: no clean VALID victim-cache slot holds one of the 3 lines (setup)");
        maintenance(1'b1, waited);
        idle(50);
        for (k = 0; k < 3; k = k + 1) begin
            count_packets(a_vc[k] >> LINE_SHIFT, 1, mark, n_wb);
            count_packets(a_vc[k] >> LINE_SHIFT, 2, mark, n_ev);
            check(n_wb == 0, "D: a clean line was written back with PD 1 by the flush");
            if (EXPECT_EVICT) check(n_ev == 1, (k == vc_line_k) ? "D: the clean victim-cache line was not evicted exactly once by the flush"
                                                                  : "D: a clean line of the arrays was not evicted exactly once by the flush");
            else              check(n_ev == 0, "D: evict with REPORT_CLEAN_EVICT = 0");
            line_absent(a_vc[k], absent);
            check(absent, "D: a line is still in L1D after the flush");
        end
        $display("D: flush after %0d cycles; the line in the victim cache was line %0d of the 3", waited, vc_line_k);
        for (k = 0; k < 5; k = k + 1) check(mem64(a_set[k]) == pat64(a_set[k]), "E: memory of an A line changed");
        for (k = 0; k < 3; k = k + 1) check(mem64(a_vc[k]) == pat64(a_vc[k]), "E: memory of a D line changed");
        check(mem64(a_flush) == pat64(a_flush), "E: memory of the B line changed");
        check(mem64(a_fence) == pat64(a_fence), "E: memory of the C line changed");
        for (k = 0; k < 5; k = k + 1) begin
            req(C_LD, 0, 3, a_set[k], 0, rd);
            check(rd == pat64(a_set[k]), "E: an A line reads back wrong after its evict");
        end
        for (k = 0; k < 3; k = k + 1) begin
            req(C_LD, 0, 3, a_vc[k], 0, rd);
            check(rd == pat64(a_vc[k]), "E: a D line reads back wrong after its evict");
        end
        req(C_LD, 0, 3, a_flush, 0, rd);
        check(rd == pat64(a_flush), "E: the B line reads back wrong after its evict");
        req(C_ST, 0, 3, a_dirty, V_DIRTY, rd);
        idle(20);
        mark = log_n;
        maintenance(1'b1, waited);
        idle(50);
        count_packets(a_dirty >> LINE_SHIFT, 1, mark, n_wb);
        count_packets(a_dirty >> LINE_SHIFT, 2, mark, n_ev);
        check(n_wb == 1, "F: the dirty line was not written back exactly once (PD 1)");
        check(n_ev == 0, "F: the dirty line was sent as an evict (PD 0)");
        for (k = mark; k < log_n && k < LOG_MAX; k = k + 1)
            if (log_rw[k] && log_bit0[k]) begin
                errors = errors + 1;
                $display("ERROR: F flush window: write of line %h with Keep 1 (packet %0d)", log_line[k], k);
            end
        check(mem64(a_dirty) == V_DIRTY, "F: memory does not hold the stored value after the flush write-back");
        check(dut.u_ports.u_dcache.g_bank[0].u_bank.u_victim_cache.all_slots_free &&
              dut.u_ports.u_dcache.g_bank[1].u_bank.u_victim_cache.all_slots_free &&
              dut.u_ports.u_dcache.g_bank[2].u_bank.u_victim_cache.all_slots_free &&
              dut.u_ports.u_dcache.g_bank[3].u_bank.u_victim_cache.all_slots_free,
              "F: a victim cache is not empty after flush_complete (an ack is missing)");
        line_absent(a_dirty, absent);
        check(absent, "F: the dirty line is still in L1D after the flush");
        $display("F: flush after %0d cycles; dirty line %h: %0d write-backs, %0d evicts", waited, a_dirty >> LINE_SHIFT, n_wb, n_ev);
        idle(50);
        $display("tb_evict: %0d request packets logged, %0d evicts, %0d errors", log_n, n_evict_all, errors);
        if (errors == 0) $display("TEST PASSED: %0s", `TEST_NAME);
        else             $display("TEST FAILED: %0s (%0d errors)", `TEST_NAME, errors);
        $finish;
    end
endmodule
