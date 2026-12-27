`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC101 - TC120: victim cache, swaps and write-backs under stalled memory channels.
module tb_hard_evict;
`include "tb_hard_common.vh"
    integer late;                              // TC115: bit i = line i is at the write port
    // full set of dirty lines (tags 1..WAYS) with n more dirty lines (tags 1 .. n) already pushed into the victim cache
    task setup_vc; input integer n, s, b; fill(1, WAYS + n, s, b, 1'b1); endtask
    task run_case;
        input integer n;
        case (n)
        101: begin case_begin(n, "write channel stalled: VC full of dirty lines, still served, no loss");
            stall_w(1);
            for (i = 0; i < WAYS + VCS; i = i + 1) stw(A(1 + i, 0, 0), rv(0));
            for (i = 0; i < WAYS + VCS; i = i + 1) begin ldw(A(1 + i, 0, 0)); end
            for (i = 0; i < 6; i = i + 1) st(A(30 + i, 0, 0), rv(0));           // these need slots that only a write-back can free
            ticks(400); stall_w(0); fin; end
        102: begin case_begin(n, "write answer stalled: load, store, AMO to the line being written back");
            for (j = 0; j < 3; j = j + 1) begin
                stall_b(1);
                fill(1, WAYS + VCS, j, 1, 1'b1);
                st(A(20, j, 1), rv(0)); ticks(60);
                for (i = 1; i <= WAYS + VCS; i = i + 1) ld(i % 2, A(i, j, 1));
                am(OP_ADD, 2'd3, A(1, j, 1), rv(0)); st(A(2, j, 1) + 8, rv(0));
                ticks(200); stall_b(0); quiesce(20);
            end fin; end
        103: begin case_begin(n, "load of a VC line swept over a refill that evicts into the VC");
            for (off = 0; off < 32; off = off + 1) begin
                setup_vc(2, off, off % NB); quiesce(10);
                st(A(20, off, off % NB), rv(0)); ticks(1 + off);
                ld(0, A(1, off, off % NB)); ld(1, A(2, off, off % NB)); quiesce(5);
            end fin; end
        104: begin case_begin(n, "store to a VC line swept over a refill that evicts into the VC");
            for (off = 0; off < 32; off = off + 1) begin
                setup_vc(2, off, off % NB); quiesce(10);
                ld(0, A(20, off, off % NB)); ticks(1 + off);
                st(A(1, off, off % NB) + 8, rv(0)); tick; ld(1, A(1, off, off % NB) + 8); st(A(2, off, off % NB) + 16, rv(0)); quiesce(5);
            end fin; end
        105: begin case_begin(n, "WAYS + 2 lines of one set swap in and out 200 times");
            fill(1, WAYS + 2, 0, 2, 1'b1);
            for (i = 0; i < 200; i = i + 1) begin
                st(A(1 + i % (WAYS + 2), 0, 2) + 8 * (i % 8), rv(0));
                ld(i % 2, A(1 + (i + 3) % (WAYS + 2), 0, 2) + 8 * (i % 8));
            end fin; end
        106: begin case_begin(n, "AMO to a VC line swept over another swap in the same set");
            for (off = 0; off < 24; off = off + 1) begin
                setup_vc(3, off, 3); quiesce(10);
                ld(0, A(1, off, 3)); ticks(off + 1);
                am(OP_ADD, 2'd3, A(2, off, 3), 64'd1); am(OP_XOR, 2'd3, A(1, off, 3), ~64'd0); ld(1, A(3, off, 3)); quiesce(5);
            end fin; end
        107: begin case_begin(n, "vector store to a VC line swept over a refill of the same set");
            for (off = 0; off < 24; off = off + 1) begin
                setup_vc(2, off, 0); quiesce(10);
                st(A(20, off, 0), rv(0)); ticks(off + 1);
                vs(A(1, off, 0)); tick; ld(0, A(1, off, 0) + 56); vl(A(1, off, 0)); quiesce(5);
            end fin; end
        108: begin case_begin(n, "loads of every size and vector loads from slots queued for write-back");
            stall_w(1); fill(1, WAYS + VCS, 0, 0, 1'b1); st(A(30, 0, 0), rv(0)); ticks(30);
            for (i = 1; i <= VCS; i = i + 1) begin
                vl(A(i, 0, 0)); for (j = 0; j < 4; j = j + 1) lds(j % 2, j, A(i, 0, 0) + 8 * j + (8 - (1 << j)));
            end
            ticks(100); stall_w(0); fin; end
        109: begin case_begin(n, "all miss entries busy, then stores to VC lines: they wait, then go on");
            setup_vc(3, 0, 0); quiesce(10); stall_ar(1);
            for (i = 0; i < MSHR; i = i + 1) ld(i % 2, A(20 + i, 1 + i % 3, 0));
            ticks(40);
            st(A(1, 0, 0), rv(0)); st(A(2, 0, 0), rv(0)); am(OP_MAXU, 2'd3, A(3, 0, 0), rv(0));
            ticks(100); check(total_out > 0, "the misses are held"); stall_ar(0); fin; end
        110: begin case_begin(n, "8 misses fill the bank: a VC load waits; with 7 it is answered at once");
            // 8 misses hold all 8 tracker seats of the bank as well, so nothing new gets in. One seat free: a VC line needs no miss entry.
            setup_vc(3, 0, 1); quiesce(10); stall_ar(1);
            for (i = 0; i < MSHR; i = i + 1) vl(A(20 + i, 1 + i % 3, 1));
            ticks(60); check(dut.u_dcache.g_bank[1].u_bank.tracker_free_cnt == 0, "setup: the bank has no free tracker seat");
            ld(0, A(1, 0, 1)); ticks(200); check(n_out[0] == 1, "the VC load waits while the bank is full");
            stall_ar(0); quiesce(20); check(n_out[0] == 0, "it is answered after the misses");
            for (i = 2; i <= 3; i = i + 1) begin where(A(i, 0, 1)); check(f_vc >= 0, "setup: the line is in the VC"); end
            stall_ar(1);
            for (i = 0; i < LSU_BUF - 1; i = i + 1) vl(A(30 + i, 1 + i % 3, 1));
            ticks(60);
            for (i = 2; i <= 3; i = i + 1) begin ldw(A(i, 0, 1)); check(latency_of(e) < 60, "a VC load is answered while 7 misses wait"); end
            stall_ar(0); fin; end
        111: begin case_begin(n, "clean lines only: 6 x VC lines through one set, every one read back");
            writes_seen = l2_writeback_count;
            for (i = 0; i < 6 * VCS; i = i + 1) ld(i % 2, A(1 + i, 0, 0));
            for (i = 0; i < 6 * VCS; i = i + 1) ld(i % 2, A(1 + i, 0, 0) + 24);
            quiesce(50); check(l2_writeback_count == writes_seen, "no write-back for unchanged lines"); fin; end
        112: begin case_begin(n, "dirty and clean lines by turns leave four banks at the same time");
            for (i = 0; i < 40; i = i + 1) for (j = 0; j < NB; j = j + 1)
                if ((i + j) % 2) st(A(1 + i, 0, j) + 8 * (i % 8), rv(0)); else ld(j % 2, A(1 + i, 0, j));
            fin; end
        113: begin case_begin(n, "single-byte stores in 64 lanes survive VC, swap, VC and write-back");
            for (i = 0; i < 64; i = i + 1) begin
                sts(2'd0, A(1, 0, 0) + i, rv(0));
                if (i % 4 == 3) begin quiesce(0); fill(2 + (i / 4) % 3 * WAYS, WAYS, 0, 0, i[2]); end   // out to the VC, back with the next store
            end fin; end
        114: begin case_begin(n, "one line written, pushed out to L2 and fetched again, 40 rounds");
            for (i = 0; i < 40; i = i + 1) begin
                stall_b(i % 2); st(A(1, 0, 3) + 8 * (i % 8), rv(0)); quiesce(0);
                for (j = 0; j < WAYS + VCS + 1; j = j + 1) begin ld(j % 2, A(2 + j + 13 * (i % 2), 0, 3)); if (j == WAYS + 2) stall_b(0); end
                ld(0, A(1, 0, 3) + 8 * (i % 8)); ticks(i % 7);
            end fin; end
        115: begin case_begin(n, "VC full, writes stalled, every slot asked back by a store at once");
            // Stores of one bank stay in order: a store to a line at the write port waits for the write answer and holds the later ones.
            // So the lines that are only queued come first: they are swapped back without the write channel. The others follow and wait.
            stall_w(1); fill(1, WAYS + VCS, 0, 0, 1'b1); ticks(20); k = 0; late = 0;
            for (i = 1; i <= VCS; i = i + 1) begin where(A(i, 0, 0)); if (f_vc >= 0 && f_vcfly) begin k = k + 1; late = late | (1 << i); end end
            check(k > 0 && k < VCS, "setup: some write-backs are at the port, not all");
            for (i = 1; i <= VCS; i = i + 1) if (!late[i]) st(A(i, 0, 0) + 48, rv(0));
            tick; ticks(300); check(total_out == 0, "queued lines are swapped back while writes are stalled");
            for (i = 1; i <= VCS; i = i + 1) if (late[i]) st(A(i, 0, 0) + 48, rv(0));
            tick; ticks(300); check(total_out == k, "stores to lines at the write port wait"); stall_w(0); fin; end
        116: begin case_begin(n, "a hot line is hit every 3 cycles while its set is thrashed");
            stw(A(1, 0, 2), rv(0)); window_reset;
            for (i = 0; i < 300; i = i + 1) begin
                if (can_send(0) && !rule_r3_clash(A(1, 0, 2), 1'b0)) send(0, K_LD, 1'b0, 2'd3, A(1, 0, 2) + 8 * (i % 8), 0, OP_ADD, e);
                if (i % 9 == 0) st(A(2 + (i / 9) % 14, 0, 2), rv(0));
                if (i % 50 == 25) st(A(1, 0, 2) + 8 * (i % 8), rv(0));
                ticks(3);
            end
            quiesce(0); check(window_answers[0] > 200, "the hot line was answered all the time"); fin; end
        117: begin case_begin(n, "every set of every bank turned over with dirty lines");
            for (j = 1; j <= WAYS + 2; j = j + 1) for (i = 0; i < SETS * NB; i = i + 1) st(line_addr(j, i / NB, i % NB) + 8 * (j % 8), rv(0));
            for (i = 0; i < SETS * NB; i = i + 1) ld(i % 2, line_addr(1, i / NB, i % NB) + 8);
            fin; end
        118: begin case_begin(n, "store to each way swept over the cycle in which that way is the victim");
            for (off = 0; off < 30; off = off + 1) for (j = 0; j < WAYS; j = j + 1) begin
                fill(1 + 6 * (off % 5), WAYS, off, j, 1'b0); quiesce(4);
                ld(0, A(40 + off % 5, off, j)); ticks(12 + off);
                st(A(1 + 6 * (off % 5) + j, off, j) + 8 * j, rv(0)); tick; ld(1, A(1 + 6 * (off % 5) + j, off, j) + 8 * j); quiesce(0);
            end fin; end
        119: begin case_begin(n, "8 misses at once into one set full of dirty lines, 12 rounds");
            for (j = 0; j < 12; j = j + 1) begin
                for (i = 0; i < 8; i = i + 1) if (i % 2) st(A(1 + (j * 8 + i) % 40, 0, 1), rv(0)); else ld((i / 2) % 2, A(1 + (j * 8 + i) % 40, 0, 1));
                if (j % 3 == 0) quiesce(0);
            end fin; end
        120: begin case_begin(n, "reads and writes stalled in turn while one set is thrashed");
            tr_tags = 14; tr_sets = 1; tr_banks = 1;
            for (i = 0; i < 24; i = i + 1) begin
                stall_w(i % 2); stall_ar(i % 3 == 0); stall_b(i % 5 == 0); stall_r(i % 4 == 1); traffic(60);
            end
            stall_w(0); stall_ar(0); stall_b(0); stall_r(0); fin; end
        endcase
    endtask
    integer writes_seen;
    initial hard_main(101, 120, "tb_hard_evict");
endmodule
