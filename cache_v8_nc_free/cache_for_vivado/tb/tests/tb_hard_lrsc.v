`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC161 - TC180: LR / SC against evictions, swaps, snoops, other atomics and maintenance.
module tb_hard_lrsc;
`include "tb_hard_common.vh"
    integer good, tries, count0;
    reg [63:0] cnt;
    task push_out; input integer t0, s, b, c; for (j = 0; j < c; j = j + 1) ldw(A(t0 + j, s, b)); endtask
    task run_case;
        input integer n;
        case (n)
        161: begin case_begin(n, "LR, 0 - 30 idle cycles, SC: succeeds every time");
            for (off = 0; off <= 30; off = off + 1) begin lrw(off % 2, 2'd3, A(1, off, off % NB)); ticks(off); sc_check(A(1, off, off % NB), 2'd3, rv(0), 1, "SC after an undisturbed LR", ok); end fin; end
        162: begin case_begin(n, "reserved line pushed out into the VC: SC fails, nothing written");
            for (i = 0; i < 4; i = i + 1) begin lrw(0, 2'd3, A(1, i, i)); push_out(10, i, i, WAYS); where(A(1, i, i)); check(f_way < 0, "setup: the line left the cache"); sc_check(A(1, i, i), 2'd3, rv(0), 2, "SC after the reserved line was evicted", ok); ldw(A(1, i, i)); end fin; end
        163: begin case_begin(n, "reserved line pushed out and loaded back: SC still fails");
            for (i = 0; i < 4; i = i + 1) begin lrw(1, 2'd3, A(1, i, i)); push_out(10, i, i, WAYS + (i % 2) * VCS); ldw(A(1, i, i)); quiesce(10); sc_check(A(1, i, i), 2'd3, rv(0), 2, "SC after evict and reload", ok); end fin; end
        164: begin case_begin(n, "snoops of other lines of the same set and bank keep the reservation");
            for (i = 0; i < 8; i = i + 1) begin stw(A(2, i, 0), rv(0)); lrw(0, 2'd3, A(1, i, 0)); sn(A(2, i, 0), 1'b1, 1'b0); sn(A(3, i, 0), i % 2, 1'b0); sc_check(A(1, i, 0), 2'd3, rv(0), 1, "SC after snoops of other lines", ok); end fin; end
        165: begin case_begin(n, "LR, then an SC with an invalidate snoop 0 - 24 cycles around it");
            good = 0;
            for (off = 0; off < 25; off = off + 1) begin lrw(0, 2'd3, A(1, off, 2)); quiesce(4); sn_start(A(1, off, 2), 1'b1, 1'b0); ticks(off / 2); sc_check(A(1, off, 2), 2'd3, rv(0), 0, "SC racing an invalidate snoop", ok); if (ok) good = good + 1; sn_done; ldw(A(1, off, 2)); end
            $display("  %0d of 25 succeeded", good); fin; end
        166: begin case_begin(n, "LR, invalidate snoop and outside write, SC: must fail, outside data kept");
            for (i = 0; i < 10; i = i + 1) begin lrw(i % 2, 2'd3, A(1, i, i % NB)); sn(A(1, i, i % NB), 1'b1, 1'b1); sc_check(A(1, i, i % NB), 2'd3, rv(0), 2, "SC after an outside write", ok); vlw(A(1, i, i % NB)); end fin; end
        167: begin case_begin(n, "LR, AMO of the same hart to the line, SC (either outcome, data exact)");
            for (i = 0; i < 6; i = i + 1) begin lrw(0, 2'd3, A(1, i, 0)); amw(OP_ADD, 2'd3, A(1, i, 0), 64'd5); sc_check(A(1, i, 0), 2'd3, rv(0), 0, "SC after an own AMO", ok); ldw(A(1, i, 0)); end fin; end
        168: begin case_begin(n, "LR A, stores and AMOs to other lines, SC A succeeds");
            for (i = 0; i < 6; i = i + 1) begin lrw(0, 2'd3, A(1, i, i % NB)); stw(A(2, i, i % NB), rv(0)); amw(OP_XOR, 2'd3, A(3, i, (i + 1) % NB), rv(0)); sc_check(A(1, i, i % NB), 2'd3, rv(0), 1, "SC after writes to other lines", ok); end fin; end
        169: begin case_begin(n, "LR, vector store to the line, SC: never loses the vector data");
            for (i = 0; i < 6; i = i + 1) begin lrw(0, 2'd3, A(1, i, 0)); vsw(A(1, i, 0)); sc_check(A(1, i, 0) + 8, 2'd3, rv(0), 0, "SC after an own vector store", ok); vlw(A(1, i, 0)); end fin; end
        170: begin case_begin(n, "LR on P0 and LR on P1 in one cycle, two banks: at most one SC succeeds");
            for (i = 0; i < 16; i = i + 1) begin ldw(A(1, i, 0)); ldw(A(2, i, 1)); quiesce(4);
                send_when_free(0, K_LR, 1'b0, 2'd3, A(1, i, 0), 0, OP_ADD, e); if (i > 7) ticks(i - 7); send_when_free(1, K_LR, 1'b0, 2'd3, A(2, i, 1), 0, OP_ADD, e); quiesce(3);
                sc_check(i % 2 ? A(1, i, 0) : A(2, i, 1), 2'd3, rv(0), 0, "first SC", ok); sc_check(i % 2 ? A(2, i, 1) : A(1, i, 0), 2'd3, rv(0), 0, "second SC", ok2);
                check(!(ok && ok2), "two SCs may not both succeed on one reservation"); end fin; end
        171: begin case_begin(n, "LR A, LR B in the same set: SC A fails, and kills the reservation of B");
            for (i = 0; i < 6; i = i + 1) begin lrw(0, 2'd3, A(1, i, 1)); lrw(1, 2'd3, A(2, i, 1)); sc_check(A(1, i, 1), 2'd3, rv(0), 2, "SC to the older LR", ok); sc_check(A(2, i, 1), 2'd3, rv(0), 2, "SC B after a failed SC A", ok); end fin; end
        172: begin case_begin(n, "LR.W / SC.W in all 16 words: only 4 bytes change");
            for (i = 0; i < 16; i = i + 1) begin lrw(i % 2, 2'd2, A(1, 0, 3) + 4 * i); sc_check(A(1, 0, 3) + 4 * i, 2'd2, rv(0), 1, "SC.W", ok); vlw(A(1, 0, 3)); end fin; end
        173: begin case_begin(n, "SC without a reservation to a cold line: fails and reads nothing");
            count_reads_reset; watch_line_add(A(1, 0, 0)); sc_check(A(1, 0, 0), 2'd3, rv(0), 2, "SC without LR", ok); quiesce(100); check(watch_reads == 0, "no L2 read for a failed SC");
            lrw(0, 2'd3, A(2, 0, 0)); sc_check(A(1, 0, 0), 2'd3, rv(0), 2, "SC to another line of the set", ok); quiesce(100); check(watch_reads == 0, "no L2 read for a failed SC"); fin; end
        174: begin case_begin(n, "two and three SCs without a gap after one LR: only the first may win");
            for (i = 0; i < 8; i = i + 1) begin lrw(0, 2'd3, A(1, i, 0)); quiesce(3);
                send_when_free(ST_PORT, K_SC, 1'b0, 2'd3, A(1, i, 0), 64'h11 + i, OP_ADD, e); send_when_free(ST_PORT, K_SC, 1'b0, 2'd3, A(1, i, 0), 64'h22 + i, OP_ADD, e2); quiesce(0);
                check(got_d[e] == 0 && got_d[e2] != 0, "first SC succeeds, second fails"); if (got_d[e] == 0) ref_write(A(1, i, 0), 2'd3, 64'h11 + i); ldw(A(1, i, 0)); end fin; end
        175: begin case_begin(n, "LR, clean, SC: outcome free, line stays right; LR, flush, SC fails");
            for (i = 0; i < 4; i = i + 1) begin stw(A(1, i, i), rv(0)); lrw(0, 2'd3, A(1, i, i)); quiesce(0); pulse_and_wait(i % 2); sc_check(A(1, i, i), 2'd3, rv(0), (i % 2) ? 2 : 0, "SC after clean / flush", ok); ldw(A(1, i, i)); end fin; end
        176: begin case_begin(n, "LR of a shared line gets it unique: SC succeeds, one upgrade read");
            mem_sh_mode = 2'd2;
            for (i = 0; i < 6; i = i + 1) begin ldw(A(1, i, 2)); quiesce(4); where(A(1, i, 2)); check(f_state == 2'd1, "setup: shared"); lrw(1, 2'd3, A(1, i, 2)); sc_check(A(1, i, 2), 2'd3, rv(0), 1, "SC after LR of a shared line", ok); end fin; end
        177: begin case_begin(n, "200 LR/SC increments under snoops of the counter: exact count");
            stw(A(1, 0, 0), 64'd0); good = 0; tries = 0;
            while (good < 200 && tries < 4000) begin tries = tries + 1; if (pct(35)) sn_start(A(1, 0, 0), pct(70), 1'b0); lrw(tries % 2, 2'd3, A(1, 0, 0)); cnt = got_d[e]; sc_check(A(1, 0, 0), 2'd3, cnt + 1, 0, "increment", ok); if (ok) good = good + 1; end
            sn_done; ldw(A(1, 0, 0)); $display("  %0d successes in %0d tries", good, tries); check(good == 200 && got_d[e] == 64'd200, "the counter equals the number of successful SCs"); fin; end
        178: begin case_begin(n, "both load ports LR the same line in one cycle, then SC");
            for (i = 0; i < 8; i = i + 1) begin if (i % 2) ldw(A(1, i, 0)); quiesce(3); send_when_free(0, K_LR, 1'b0, 2'd3, A(1, i, 0), 0, OP_ADD, e); send_when_free(1, K_LR, 1'b0, 2'd3, A(1, i, 0), 0, OP_ADD, e2); quiesce(3); sc_check(A(1, i, 0), 2'd3, rv(0), 1, "SC after a double LR", ok); end fin; end
        179: begin case_begin(n, "LR of a line that sits dirty in the VC, then SC");
            for (i = 0; i < 8; i = i + 1) begin fill(1, WAYS + 2, i, i % NB, 1'b1); lrw(0, 2'd3, A(1, i, i % NB)); quiesce(20); where(A(1, i, i % NB)); check(f_way >= 0, "the LR brought the line back into the cache"); sc_check(A(1, i, i % NB), 2'd3, rv(0), 1, "SC after an LR from the VC", ok); end fin; end
        180: begin case_begin(n, "LR/SC lock with an AMO counter while the set is thrashed and snooped");
            stw(A(1, 0, 1), 64'd0); stw(A(2, 0, 1), 64'd0); good = 0; tries = 0;
            while (good < 40 && tries < 3000) begin tries = tries + 1;
                ld(1, A(5 + tries % 11, 0, 1)); if (pct(20)) sn_start(A(1 + tries % 2, 0, 1), pct(50), 1'b0);
                lrw(0, 2'd3, A(1, 0, 1)); cnt = got_d[e]; if (cnt == 0) begin sc_check(A(1, 0, 1), 2'd3, 64'd1, 0, "lock", ok); if (ok) begin good = good + 1; am(OP_ADD, 2'd3, A(2, 0, 1), 64'd1); stw(A(1, 0, 1), 64'd0); end end end
            sn_done; ldw(A(2, 0, 1)); check(good == 40 && got_d[e] == 64'd40, "40 critical sections, counter is 40"); fin; end
        endcase
    endtask
    initial hard_main(161, 180, "tb_hard_lrsc");
endmodule
