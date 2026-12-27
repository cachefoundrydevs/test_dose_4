`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC121 - TC140: snoops against stores, AMOs, swaps, write-backs, refills, flush and clean.
module tb_hard_snoop;
`include "tb_hard_common.vh"
    integer count0, late;
    reg [ADDR_WIDTH-1:0] la;
    task run_case;
        input integer n;
        case (n)
        121: begin case_begin(n, "invalidate snoop 0 - 23 cycles after a store hit to the line");
            for (off = 0; off < 24; off = off + 1) begin
                ldw(A(1, off, off % NB)); quiesce(3);
                st(A(1, off, off % NB) + 8 * (off % 8), rv(0)); tick; repeat (off) tick;
                sn(A(1, off, off % NB), 1'b1, 1'b1); ldw(A(1, off, off % NB) + 8 * (off % 8));
            end fin; end
        122: begin case_begin(n, "read snoop 0 - 23 cycles after an AMO hit, then a second AMO");
            for (off = 0; off < 24; off = off + 1) begin
                stw(A(1, off, 0), rv(0)); quiesce(3);
                am(OP_ADD, 2'd3, A(1, off, 0), 64'd3); ticks(1 + off);
                sn_start(A(1, off, 0), 1'b0, 1'b0); am(OP_XOR, 2'd3, A(1, off, 0), rv(0)); sn_done; ldw(A(1, off, 0));
            end fin; end
        123: begin case_begin(n, "invalidate and read snoops of dirty lines that sit in the VC");
            for (i = 0; i < 6; i = i + 1) begin
                fill(1, WAYS + 2, i, i % NB, 1'b1); where(A(1, i, i % NB)); check(f_vc >= 0 && f_vcd, "setup: line 1 is dirty in the VC");
                sn_expect(A(1, i, i % NB), i % 2, 1'b1, 1'b1, "a dirty VC line answers dirty");
                sn_expect(A(1, i, i % NB), 1'b1, !(i % 2), 1'b0, "the second snoop: present only after a read snoop, never dirty");
            end fin; end
        124: begin case_begin(n, "read snoop of a dirty VC line, then store: upgraded, new data goes out");
            fill(1, WAYS + 3, 0, 0, 1'b1);
            for (i = 1; i <= 3; i = i + 1) begin sn_expect(A(i, 0, 0), 1'b0, 1'b1, 1'b1, "read snoop of a dirty VC line"); end
            quiesce(20); count_reads_reset; watch_line_add(A(1, 0, 0));
            stw(A(1, 0, 0) + 16, rv(0)); check(watch_reads == 1, "the store had to ask L2 again (shared copy)");
            sn_expect(A(1, 0, 0), 1'b1, 1'b1, 1'b1, "the new store is seen by the next snoop"); fin; end
        125: begin case_begin(n, "invalidate snoops of lines queued for write-back, writes stalled");
            // lines already at the write port are left out: TC126 covers them
            stall_w(1); fill(1, WAYS + VCS, 0, 0, 1'b1); st(A(30, 0, 0), rv(0)); ticks(40); k = 0;
            for (i = 1; i <= VCS; i = i + 1) begin
                where(A(i, 0, 0));
                if (f_vc >= 0 && !f_vcfly) begin k = k + 1; sn_expect(A(i, 0, 0), 1'b1, 1'b1, 1'b1, "a queued write-back gives its data to the snoop"); end
            end
            check(k >= 3, "at least 3 lines were still queued"); ticks(50); stall_w(0); fin; end
        126: begin case_begin(n, "snoop of a line whose write-back is at L2: waits, then finds nothing");
            for (i = 0; i < 4; i = i + 1) begin
                stall_b(1); fill(1, WAYS + VCS, i, i, 1'b1); st(A(30, i, i), rv(0)); ticks(80);
                late = -1;
                for (j = 1; j <= WAYS + VCS; j = j + 1) begin where(A(j, i, i)); if (f_vc >= 0 && f_vcst == 3'd3 && late < 0) late = j; end
                check(late > 0, "setup: a write-back is under way");
                if (late > 0) begin
                    sn_start(A(late, i, i), i % 2, 1'b0); ticks(100); count0 = bg_go; stall_b(0); sn_done;
                    check(count0, "the snoop waited for the write answer"); check(!snoop_dirty, "nothing dirty after the write-back");
                end quiesce(20);
            end fin; end
        127: begin case_begin(n, "burst of 32 snoops to one bank, all lines dirty, no gap");
            for (i = 0; i < 32; i = i + 1) begin bl[i] = A(1 + i % WAYS, i / WAYS, 2); bi[i] = i % 3 != 0; stw(bl[i] + 8 * (i % 8), rv(0)); end
            quiesce(20); count0 = answers_dirty; sn_burst_send(32); sn_burst_wait(32);
            check(answers_dirty == count0 + 32, "all 32 answers are dirty"); fin; end
        128: begin case_begin(n, "24 snoops of one line back to back, read and invalidate mixed");
            for (j = 0; j < 4; j = j + 1) begin
                stw(A(1, j, j), rv(0)); quiesce(10); count0 = answers_dirty;
                for (i = 0; i < 24; i = i + 1) begin bl[i] = A(1, j, j); bi[i] = (i >= 6 * j); end
                sn_burst_send(24); sn_burst_wait(24);
                check(answers_dirty == count0 + 1, "exactly one answer of 24 is dirty");
                check(log_d[burst_first % LOGN] && log_data[burst_first % LOGN] == ref_line(A(1, j, j)), "it is the first one, with the latest data");
                check(!log_p[(burst_first + 23) % LOGN], "the last one finds nothing");
            end fin; end
        129: begin case_begin(n, "snoop answers not taken for 600 cycles: hits in all banks go on");
            for (i = 0; i < 16; i = i + 1) begin bl[i] = A(1 + i / NB, 0, i % NB); bi[i] = 1'b1; stw(bl[i], rv(0)); end
            for (i = 0; i < NB; i = i + 1) stw(A(9, 1, i), rv(0));
            quiesce(20); direct_answer_ready = 1'b0; window_reset;
            fork sn_burst_send(16); begin repeat (5) @(negedge clk); end join_any
            for (i = 0; i < 200; i = i + 1) begin
                if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(9, 1, i % NB), 0, OP_ADD, e);
                if (can_send(ST_PORT) && !rule_r3_clash(A(9, 1, (i + 1) % NB), 1'b1)) send(ST_PORT, K_ST, 1'b0, 2'd3, A(9, 1, (i + 1) % NB), rv(0), OP_ADD, e2);
                ticks(3);
            end
            check(window_answers[0] > 150 && window_answers[ST_PORT] > 150, "the CPU ports kept running");
            direct_answer_ready = 1'b1; wait fork; sn_burst_wait(16); fin; end
        130: begin case_begin(n, "snoop swept over the swap of the same line from the VC to the cache");
            for (off = 0; off < 24; off = off + 1) begin
                fill(1, WAYS + 1, off, off % NB, 1'b1); quiesce(5);
                st(A(1, off, off % NB) + 8, rv(0)); ticks(1 + off / 2);
                sn(A(1, off, off % NB), off % 2, off % 2); ldw(A(1, off, off % NB) + 8);
            end fin; end
        131: begin case_begin(n, "snoop swept over the refill that pushes the same line into the VC");
            for (off = 0; off < 40; off = off + 1) begin
                fill(1, WAYS, off, off % NB, 1'b1); quiesce(5);
                ld(0, A(20, off, off % NB)); ticks(8 + off); sn(A(1, off, off % NB), 1'b1, 1'b1);
                for (j = 1; j <= WAYS; j = j + 1) ld(j % 2, A(j, off, off % NB)); quiesce(0);
            end fin; end
        132: begin case_begin(n, "invalidate snoops while a flush walks over dirty lines");
            for (off = 0; off < 6; off = off + 1) begin
                for (i = 0; i < 24; i = i + 1) stw(line_addr(1 + i % WAYS, i / WAYS, off % NB), rv(0));
                quiesce(5);
                fork pulse_and_wait(1'b1); begin repeat (20 + 37 * off) @(negedge clk); for (j = 0; j < 8; j = j + 1) begin bg_a = line_addr(1 + j % WAYS, j / 2 + off, off % NB); bg_inv = 1'b1; bg_ow = 1'b1; bg_go = 1'b1; wait (!bg_go); @(negedge clk); end end join
                check_whole_memory("a flush with snoops in between");
            end fin; end
        133: begin case_begin(n, "read and invalidate snoops while a clean walks over dirty lines");
            for (off = 0; off < 6; off = off + 1) begin
                for (i = 0; i < 24; i = i + 1) stw(line_addr(1 + i % WAYS, i / WAYS, off % NB), rv(0));
                quiesce(5);
                fork pulse_and_wait(1'b0); begin repeat (20 + 37 * off) @(negedge clk); for (j = 0; j < 8; j = j + 1) begin bg_a = line_addr(1 + j % WAYS, j / 2 + off, off % NB); bg_inv = j[0]; bg_ow = 1'b1; bg_go = 1'b1; wait (!bg_go); @(negedge clk); end end join
                check_whole_memory("a clean with snoops in between");
                for (i = 0; i < 24; i = i + 1) ld(i % 2, line_addr(1 + i % WAYS, i / WAYS, off % NB)); quiesce(0);
            end fin; end
        134: begin case_begin(n, "endless snoops of one bank: loads, stores, misses still finish");
            for (i = 0; i < 40; i = i + 1) begin bl[i] = A(30 + i % 8, 5, 0); bi[i] = 1'b0; end
            window_reset;
            fork for (j = 0; j < 12; j = j + 1) sn_burst_send(40);
                 for (i = 0; i < 60; i = i + 1) begin st(A(1 + i % 12, i % 3, 0), rv(0)); ld(i % 2, A(1 + (i + 5) % 12, i % 3, 0)); tick; end join
            quiesce(100); $display("  worst latency under snoops: P0 %0d P1 %0d P2 %0d", window_max_latency[0], window_max_latency[1], window_max_latency[2]);
            check(window_max_latency[0] < 1500 && window_max_latency[ST_PORT] < 1500, "no request starved (limit 1500 cycles)"); fin; end
        135: begin case_begin(n, "invalidate snoop between a vector store and a vector load of the line");
            for (off = 0; off < 20; off = off + 1) begin
                vs(A(1, off, off % NB)); ticks(1 + off); sn_start(A(1, off, off % NB), 1'b1, 1'b0);
                ticks(off % 5); vl(A(1, off, off % NB)); quiesce(0); sn_done;
            end fin; end
        136: begin case_begin(n, "store to a shared line with a snoop of that line 0 - 19 cycles behind"); late = 0;
            for (off = 0; off < 20; off = off + 1) begin
                la = A(1 + (off * off) % 7, (off * 7) % 23, 1);                       // no fixed step: a prefetch for a store would read the line unique
                mem_sh_mode = 2'd2; ldw(la); quiesce(5); where(la); if (f_state == 2'd1) late = late + 1;
                st(la + 24, rv(0)); ticks(1 + off); sn(la, off % 2, 1'b0); ldw(la + 24);
            end check(late >= 12, "setup: at least 12 of the 20 lines were shared"); fin; end
        137: begin case_begin(n, "line snooped away while loads of it keep coming, 40 rounds");
            for (i = 0; i < 40; i = i + 1) begin
                st(A(1, 0, 3) + 8 * (i % 8), rv(0)); sn_start(A(1, 0, 3), 1'b1, 1'b1);
                for (j = 0; j < 6; j = j + 1) begin ld(j % 2, A(1, 0, 3) + 8 * j); ticks(i % 4); end
            end fin; end
        138: begin case_begin(n, "snoop bursts over four banks: every answer belongs to its line");
            for (j = 0; j < 4; j = j + 1) begin
                for (i = 0; i < 32; i = i + 1) begin bl[i] = A(1 + i % 3, i / 12, i % NB); bi[i] = j[0]; if (i % 5 != 0) st(bl[i], rv(0)); end
                quiesce(20); sn_burst_send(32); sn_burst_wait(32);
                for (i = 0; i < 32; i = i + 1) if (log_d[(burst_first + i) % LOGN])
                    if (log_data[(burst_first + i) % LOGN] !== ref_line(log_line[(burst_first + i) % LOGN])) check(1'b0, "a dirty answer carries the data of another line");
            end fin; end
        139: begin case_begin(n, "miss entries full, VC full, writes stalled: snoops are still answered");
            stall_w(1); fill(1, WAYS + VCS, 0, 0, 1'b1); stall_ar(1);
            for (i = 0; i < 6; i = i + 1) ld(i % 2, A(20 + i, 1, 0)); ticks(60);
            sn_expect(A(WAYS + VCS, 0, 0), 1'b1, 1'b1, 1'b1, "a dirty line of the cache"); sn_expect(A(50, 2, 0), 1'b1, 1'b0, 1'b0, "a line that is nowhere");
            check(snoop_latency < 200, "the snoop did not wait for the stalled channels");
            stall_w(0); stall_ar(0); fin; end
        140: begin case_begin(n, "snoops, outside writes, evictions and all request kinds, 6000 cycles");
            tr_tags = 9; tr_sets = 2; tr_sn = 60; tr_ow = 60; tr_bp = 80; mem_sh_mode = 2'd0; traffic(6000);
            $display("  %0d snoop answers, %0d present, %0d dirty", answer_count, answers_present, answers_dirty); fin; end
        endcase
    endtask
    initial hard_main(121, 140, "tb_hard_snoop");
endmodule
