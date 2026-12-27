`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC281 - TC300: long random mixes. Each case has its own address pool, request mix, snoop rate, answer rate and memory behaviour.
module tb_hard_storm;
`include "tb_hard_common.vh"
    integer q;
    task pool; input integer t, s, b; begin tr_tags = t; tr_sets = s; tr_banks = b; end endtask
    task mix; input integer l, s, a, vload, vstore; begin tr_ld = l; tr_st = s; tr_amo = a; tr_vld = vload; tr_vst = vstore; end endtask
    task run_case;
        input integer n;
        case (n)
        281: begin case_begin(n, "one set, one bank, 13 tags: every request fights for 4 ways"); pool(13, 1, 1); mix(80, 80, 10, 20, 20); traffic(6000); fin; end
        282: begin case_begin(n, "stores only, one bank, 20 tags, memory writes stalled by turns"); pool(20, 2, 1); mix(5, 100, 0, 0, 5); for (q = 0; q < 60; q = q + 1) begin stall_w(q % 3 == 0); stall_b(q % 5 == 0); traffic(80); end stall_w(0); stall_b(0); fin; end
        283: begin case_begin(n, "shared lines only: every write is an upgrade, with snoops"); mem_sh_mode = 2'd2; pool(4, 3, 4); tr_sn = 50; tr_ow = 40; mix(70, 60, 20, 15, 15); traffic(6000); fin; end
        284: begin case_begin(n, "snoop pressure at its limit on 8 lines"); pool(2, 1, 4); tr_sn = 100; tr_ow = 80; mix(60, 60, 20, 10, 10); traffic(6000); fin; end
        285: begin case_begin(n, "true sharing: 2 lines, all ports, all kinds"); pool(2, 1, 1); mix(100, 80, 40, 40, 40); traffic(5000); fin; end
        286: begin case_begin(n, "late stop, slow answers, one bank, evictions"); stop_lag = 1; pool(9, 2, 1); tr_bp = 15; mix(100, 80, 20, 30, 30); traffic(6000); stop_lag = 0; fin; end
        287: begin case_begin(n, "read data stalled in bursts of 100 cycles, 30 tags"); pool(30, 4, 4); for (q = 0; q < 40; q = q + 1) begin stall_r(q % 2); traffic(100); end stall_r(0); fin; end
        288: begin case_begin(n, "read requests stalled in bursts, snoops and swaps go on"); pool(8, 1, 2); tr_sn = 0; for (q = 0; q < 40; q = q + 1) begin stall_ar(q % 2); traffic(60); end stall_ar(0); tr_sn = 40; traffic(2000); fin; end
        289: begin case_begin(n, "clean in the middle of traffic every 300 cycles"); pool(7, 3, 4); tr_sn = 20; for (q = 0; q < 14; q = q + 1) begin traffic(300); tick; clean = 1; tick; clean = 0; end ticks(3000); fin; end
        290: begin case_begin(n, "flush in the middle of traffic every 300 cycles"); pool(7, 3, 4); tr_sn = 20; tr_ow = 30; for (q = 0; q < 14; q = q + 1) begin traffic(300); tick; flush = 1; tick; flush = 0; end ticks(3000); fin; end
        291: begin case_begin(n, "byte and halfword traffic in one dword of 6 lines"); pool(6, 1, 1); tr_words = 1; mix(100, 100, 0, 5, 5); traffic(6000); fin; end
        292: begin case_begin(n, "vector and AMO only, 10 tags in one set of each bank"); pool(10, 1, 4); mix(0, 1, 70, 50, 50); tr_bp = 50; traffic(6000); fin; end
        293: begin case_begin(n, "the last set and the first set side by side"); case_number = 293; tr_sets = 2; tr_tags = 9; for (q = 0; q < 1500; q = q + 1) begin if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, line_addr(1 + q % 9, (q % 2) ? SETS - 1 : 0, (q / 2) % NB), 0, OP_ADD, e); tick; if (can_send(2)) send(2, K_ST, 1'b0, 2'd3, line_addr(1 + (q * 5) % 9, (q % 3) ? SETS - 1 : 0, (q / 3) % NB) + 8 * (q % 8), rv(0), OP_ADD, e2); tick; end fin; end
        294: begin case_begin(n, "P0 held for long times at random while everything else runs"); pool(8, 3, 4); for (q = 0; q < 300; q = q + 1) begin traffic(12); read_enable[0] = 1'b0; ticks({$random(seed)} % 24); end read_enable = {PORTS{1'b1}}; fin; end
        295: begin case_begin(n, "snoops with answers taken slowly"); pool(8, 2, 4); tr_sn = 80; fork traffic(5000); begin for (q = 0; q < 1200; q = q + 1) begin direct_answer_ready = (q % 4 == 0); repeat (4) @(negedge clk); end direct_answer_ready = 1'b1; end join fin; end
        296: begin case_begin(n, "half of the lines shared, upgrades, evictions, outside writes"); mem_sh_mode = 2'd0; pool(10, 2, 2); tr_sn = 40; tr_ow = 70; for (q = 0; q < 60; q = q + 1) begin mem_sh_mode = (q % 2) ? 2'd2 : 2'd1; traffic(100); end fin; end
        297: begin case_begin(n, "ports idle and busy by turns: 30 cycles full, 30 cycles nothing"); pool(12, 2, 4); mix(100, 100, 10, 40, 40); for (q = 0; q < 100; q = q + 1) begin traffic(30); ticks(30); end fin; end
        298: begin case_begin(n, "sequential walks (prefetcher) crossing random writes and snoops"); for (q = 0; q < 700; q = q + 1) begin ld(0, 64'h8000 + 64 * (q % 350)); if (q % 3 == 0) st(64'h8000 + 64 * ({$random(seed)} % 350) + 8, rv(0)); if (q % 7 == 0) vl(64'h8000 + 64 * ((q + 40) % 350)); if (q % 11 == 0) sn_start(64'h8000 + 64 * ((q + 3) % 350), 1'b1, 1'b1); ticks(q % 5); end fin; end
        299: begin case_begin(n, "every knob drawn again every 200 cycles"); for (q = 0; q < 40; q = q + 1) begin pool(1 + {$random(seed)} % 20, 1 + {$random(seed)} % 4, 1 + {$random(seed)} % NB); mix({$random(seed)} % 101, 1 + {$random(seed)} % 100, {$random(seed)} % 40, 1 + {$random(seed)} % 50, {$random(seed)} % 50); tr_bp = 5 + {$random(seed)} % 96; tr_sn = {$random(seed)} % 60; tr_ow = {$random(seed)} % 100; tr_words = 1 + {$random(seed)} % 8; mem_sh_mode = {$random(seed)} % 3; if (mem_sh_mode == 0) mem_sh_mode = 2'd1; traffic(200); end fin; end
        300: begin case_begin(n, "20000 cycles of everything with stalls on all memory channels"); pool(11, 3, 4); tr_bp = 70; tr_sn = 15; tr_ow = 50; for (q = 0; q < 400; q = q + 1) begin stall_w(pct(10)); stall_b(pct(10)); stall_ar(pct(10) && !bg_go); stall_r(1'b0); traffic(50); stall_w(0); stall_b(0); stall_ar(0); end fin; end
        endcase
    endtask
    initial hard_main(281, 300, "tb_hard_storm");
endmodule
