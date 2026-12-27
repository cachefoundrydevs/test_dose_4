`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC201 - TC220: whole-line loads and stores with the 2 vector-store slots per bank, misses, swaps and snoops.
module tb_hard_vpu;
`include "tb_hard_common.vh"
    integer count0;
    reg [LW-1:0] cp;
    task run_case;
        input integer n;
        case (n)
        201: begin case_begin(n, "both vector-store slots of a bank busy: scalars of that bank go on");
            for (i = 0; i < 3; i = i + 1) ldw(A(1 + i, 1, 0)); quiesce(4); stall_r(1); window_reset; vs(A(20, 0, 0)); vs(A(21, 0, 0)); ticks(10);
            for (i = 0; i < 60; i = i + 1) begin ld(0, A(1 + i % 2, 1, 0)); if (i % 2) st(A(3, 1, 0), rv(0)); ticks(2); end
            check(window_answers[0] >= 55 && window_answers[ST_PORT] >= 25, "scalar hits are answered"); vs(A(22, 0, 0)); ticks(20); stall_r(0); fin; end
        202: begin case_begin(n, "8 vector stores to cold lines of one bank, 2 slots, 15 rounds"); for (i = 0; i < 120; i = i + 1) vs(A(1 + i % 30, i % 3, 1)); fin; end
        203: begin case_begin(n, "vector-store misses held at L2 with scalar stores to the same lines");
            for (k = 0; k < 10; k = k + 1) begin stall_ar(1); vs(A(1 + k, 0, 2)); tick; st(A(1 + k, 0, 2) + 8 * (k % 8), rv(0)); tick; ld(0, A(1 + k, 0, 2) + 8 * (k % 8)); vs(A(20 + k, 0, 2)); tick; sts(2'd0, A(20 + k, 0, 2) + k, rv(0)); ticks(40); stall_ar(0); quiesce(0); vlw(A(1 + k, 0, 2)); vlw(A(20 + k, 0, 2)); end fin; end
        204: begin case_begin(n, "vector store, byte store into it, vector load, gap 1 - 8");
            for (off = 1; off <= 8; off = off + 1) for (i = 0; i < 8; i = i + 1) begin vs(A(1, 0, off % NB)); ticks(off); sts(2'd0, A(1, 0, off % NB) + 9 * (i % 7), rv(0)); ticks(off); vl(A(1, 0, off % NB)); end fin; end
        205: begin case_begin(n, "8 dword stores, vector load one cycle behind the last");
            for (k = 0; k < 20; k = k + 1) begin for (i = 0; i < 8; i = i + 1) st(A(1 + k % 6, 0, k % NB) + 8 * i, rv(0)); tick; vl(A(1 + k % 6, 0, k % NB)); end fin; end
        206: begin case_begin(n, "vector stores to every dirty line of the VC in a row");
            for (k = 0; k < 8; k = k + 1) begin fill(1, WAYS + 4, k, k % NB, 1'b1); for (i = 1; i <= WAYS + 4; i = i + 1) vs(A(i, k, k % NB)); quiesce(0); for (i = 1; i <= WAYS + 4; i = i + 1) vl(A(i, k, k % NB)); end fin; end
        207: begin case_begin(n, "line snooped away between the fetch and the write of a vector store");
            for (off = 0; off < 40; off = off + 1) begin vs(A(1 + off % 5, off, off % NB)); ticks(1 + off); sn(A(1 + off % 5, off, off % NB), 1'b1, 1'b0); quiesce(0); vlw(A(1 + off % 5, off, off % NB)); end fin; end
        208: begin case_begin(n, "vector answers held, scalar stores change the lines already read");
            for (k = 0; k < 12; k = k + 1) begin vread_enable = 1'b0; for (i = 0; i < 6; i = i + 1) begin vl(A(1 + i, 0, i % NB)); ticks(3); st(A(1 + i, 0, i % NB) + 8 * i, rv(0)); end ticks(30); vread_enable = 1'b1; quiesce(0); end fin; end
        209: begin case_begin(n, "vector store and AMO by turns on one line, gap 0 - 5");
            for (off = 0; off < 6; off = off + 1) for (i = 0; i < 12; i = i + 1) begin vs(A(1, 0, 0)); ticks(1 + off); am(i % 9, 2'd3, A(1, 0, 0) + 8 * (i % 8), rv(0)); ticks(1 + off); if (i % 3 == 0) vl(A(1, 0, 0)); tick; end fin; end
        210: begin case_begin(n, "vector loads to four banks every cycle, half of them miss"); for (i = 0; i < 240; i = i + 1) vl(A((i % 2) ? 1 : 2 + (i / 8) % 30, i % 5, i % NB)); fin; end
        211: begin case_begin(n, "vector store to shared lines, read snoop behind it");
            for (off = 0; off < 24; off = off + 1) begin mem_sh_mode = 2'd2; vlw(A(1, off, off % NB)); vs(A(1, off, off % NB)); ticks(1 + off); sn(A(1, off, off % NB), 1'b0, 1'b0); vs(A(1, off, off % NB)); quiesce(0); vlw(A(1, off, off % NB)); end fin; end
        212: begin case_begin(n, "copy 64 lines with vector load / store, source and target share sets");
            for (i = 0; i < 64; i = i + 1) begin if (i % 3 == 0) stw(line_addr(1, i / 8, i % NB) + 8 * (i % 8), rv(0)); vlw(line_addr(1 + i % 7, i / 8, i % NB)); cp = ref_line(line_addr(1 + i % 7, i / 8, i % NB)); vpu_send_when_free(1'b1, line_addr(20 + i % 9, i / 8, i % NB), cp, ev); end fin; end
        213: begin case_begin(n, "8 vector stores to one line without a gap: the last one stays"); for (k = 0; k < 20; k = k + 1) begin for (i = 0; i < 8; i = i + 1) vs(A(1 + k % 7, 0, k % NB)); vl(A(1 + k % 7, 0, k % NB)); end fin; end
        214: begin case_begin(n, "vector stores and loads when all miss entries are busy");
            for (k = 0; k < 8; k = k + 1) begin stall_ar(1); for (i = 0; i < MSHR; i = i + 1) ld(i % 2, A(10 + i + 4 * k, i % 4, 0)); ticks(20); vs(A(1 + k, 0, 0)); vl(A(2 + k, 1, 0)); vs(A(3 + k, 2, 0)); ticks(30); stall_ar(0); quiesce(0); end fin; end
        215: begin case_begin(n, "vector load swept over the eviction of its line");
            for (off = 0; off < 40; off = off + 1) begin fill(1, WAYS, off, off % NB, 1'b1); quiesce(3); ld(0, A(20, off, off % NB)); ticks(8 + off); for (j = 1; j <= WAYS; j = j + 1) vl(A(j, off, off % NB)); quiesce(0); end fin; end
        216: begin case_begin(n, "vector stores thrash one set: 25 dirty lines, 5 rounds"); for (i = 0; i < 125; i = i + 1) vs(A(1 + (i * 7) % 25, 0, 3)); for (i = 1; i <= 25; i = i + 1) vl(A(i, 0, 3)); fin; end
        217: begin case_begin(n, "vector unit sees stop one cycle late, stores only, slots full"); stop_lag = 1; tr_ld = 0; tr_st = 5; tr_vst = 100; tr_vld = 0; tr_banks = 1; tr_tags = 12; traffic(3000); stop_lag = 0; fin; end
        218: begin case_begin(n, "vector stores, clean, snoops: nothing dirty is left, lines still hit");
            for (i = 0; i < 16; i = i + 1) begin bl[i] = A(1 + i % 3, i / 12, i % NB); bi[i] = 1'b0; vs(bl[i]); end clean_and_compare("clean after vector stores"); count0 = answers_dirty; quiesce(20); for (i = 0; i < 12; i = i + 1) begin vlw(bl[i]); check(vpu_latency_of(ev) <= LAT1_LIMIT, "a cleaned line still hits"); end sn_burst_send(12); sn_burst_wait(12); check(answers_dirty == count0, "no dirty answer after a clean"); fin; end
        219: begin case_begin(n, "8 vector requests open, answers taken 8 percent of the time"); tr_vst = 50; tr_vld = 50; tr_bp = 8; tr_tags = 9; traffic(6000); fin; end
        220: begin case_begin(n, "vector-heavy random traffic with evictions, snoops, outside writes"); tr_vst = 45; tr_vld = 45; tr_tags = 9; tr_sn = 30; tr_ow = 50; tr_bp = 70; mem_sh_mode = 2'd0; traffic(6000); fin; end
        endcase
    endtask
    initial hard_main(201, 220, "tb_hard_vpu");
endmodule
