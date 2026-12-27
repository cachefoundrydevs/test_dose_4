`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC141 - TC160: ports that do not take answers, response FIFO limits, tracker order, stop and skid.
module tb_hard_order;
`include "tb_hard_common.vh"
    integer per, ph;
    reg [PORTS-1:0] re_mask;
    // the other ports run for c cycles while port 'held' takes nothing; every other port must get answers
    task held_run;
        input integer held, c;
        begin
            for (i = 0; i < 6; i = i + 1) for (j = 0; j < NB; j = j + 1) ldw(A(1 + i % 3, i / 3, j));
            quiesce(10); window_reset;
            if (held == VPU_PORT) vread_enable = 1'b0; else read_enable[held] = 1'b0;
            for (i = 0; i < c; i = i + 1) begin                  // the held port uses sets 0..1, the others sets 2..4
                if (held == VPU_PORT) begin if (can_send_vpu(0)) send_vpu(1'b0, A(1 + i % 3, i % 2, i % NB), 0, ev); end
                else if (held == ST_PORT) begin if (can_send(ST_PORT)) send(ST_PORT, K_ST, 1'b0, 2'd3, A(1 + i % 3, i % 2, i % NB), rv(0), OP_ADD, e2); end
                else if (can_send(held)) send(held, K_LD, 1'b0, 2'd3, A(1 + i % 3, i % 2, i % NB), 0, OP_ADD, e);
                if (held != 0 && can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(1 + i % 7, 2, (i + 1) % NB), 0, OP_ADD, e);
                if (held != 1 && can_send(1)) send(1, K_LD, 1'b0, 2'd3, A(1 + i % 7, 3, (i + 2) % NB), 0, OP_ADD, e);
                if (held != ST_PORT && can_send(ST_PORT)) send(ST_PORT, K_ST, 1'b0, 2'd3, A(1 + i % 7, 4, (i + 3) % NB), rv(0), OP_ADD, e2);
                if (held != VPU_PORT && can_send_vpu(0)) send_vpu(i % 2, A(1 + i % 5, 5, (i + 1) % NB), rl(0), ev);
                tick;
            end
            for (i = 0; i <= PORTS; i = i + 1) if (i != held && i != VPU_PORT && !(i == PORTS && held == VPU_PORT)) begin
                $display("  port %0d: %0d answers", (i == PORTS) ? VPU_PORT : i, window_answers[i]); check(window_answers[i] > c / 40, "a port that is not held keeps getting answers"); end
            tick; read_enable = {PORTS{1'b1}}; vread_enable = 1'b1;
        end
    endtask
    task run_case;
        input integer n;
        case (n)
        141: begin case_begin(n, "P0 takes no answers for 1500 cycles: P1, P2, P3 run in all banks"); held_run(0, 1500); fin; end
        142: begin case_begin(n, "P2 takes no store answers for 1500 cycles: loads and vectors run"); held_run(ST_PORT, 1500); fin; end
        143: begin case_begin(n, "P3 takes no vector answers for 1500 cycles: scalars run"); held_run(VPU_PORT, 1500); fin; end
        144: begin case_begin(n, "all ports held 300 cycles, then released together, 6 rounds");
            for (k = 0; k < 6; k = k + 1) begin
                read_enable = 0; vread_enable = 0;
                for (i = 0; i < 300; i = i + 1) begin
                    if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(1 + i % 5, 0, 0), 0, OP_ADD, e);
                    if (can_send(1)) send(1, K_LD, 1'b0, 2'd3, A(1 + i % 5, 1, 0), 0, OP_ADD, e);
                    if (can_send(2)) send(2, K_ST, 1'b0, 2'd3, A(1 + i % 5, 2, 0), rv(0), OP_ADD, e2);
                    if (can_send_vpu(0)) send_vpu(i % 2, A(1 + i % 5, 3, 0), rl(0), ev);
                    tick;
                end
                read_enable = {PORTS{1'b1}}; vread_enable = 1'b1; quiesce(0);
            end fin; end
        145: begin case_begin(n, "P0 ready 1 cycle in 5 - 14 (around the 7-cycle stuck limit), hits");
            for (per = 5; per <= 14; per = per + 1) for (i = 0; i < 240; i = i + 1) begin
                if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(1 + i % 3, 0, 0) + 8 * (i % 8), 0, OP_ADD, e);
                if (can_send(1)) send(1, K_LD, 1'b0, 2'd3, A(1 + i % 3, 1, 0) + 8 * (i % 8), 0, OP_ADD, e);
                if (can_send(2)) send(2, K_ST, 1'b0, 2'd3, A(1 + i % 3, i % 3 ? 2 : 3, 0) + 8 * (i % 8), rv(0), OP_ADD, e2);
                tick; read_enable[0] = (i % per == 0);
            end
            read_enable = {PORTS{1'b1}}; fin; end
        146: begin case_begin(n, "every port ready 1 cycle in 6 - 11 at its own phase, misses and hits");
            tr_tags = 10; tr_sets = 3; tr_banks = 1;
            for (per = 6; per <= 11; per = per + 1) for (k = 0; k < 300; k = k + 1) begin
                traffic(1); for (ph = 0; ph < 3; ph = ph + 1) read_enable[ph] = ((k + 2 * ph) % per == 0); vread_enable = ((k + 5) % per == 0); end
            read_enable = {PORTS{1'b1}}; vread_enable = 1'b1; fin; end
        147: begin case_begin(n, "FIFO full of hits when misses of the same port come back, sweep");
            for (off = 0; off < 40; off = off + 1) begin
                for (i = 0; i < 5; i = i + 1) ldw(A(1, i, 0)); quiesce(3); read_enable[0] = 1'b0;
                for (i = 0; i < 3; i = i + 1) ld(0, A(10 + (off + i) % 30, 5 + i, 0));
                for (i = 0; i < 5; i = i + 1) ld(0, A(1, i, 0) + 8);
                ticks(10 + 3 * off); read_enable[0] = 1'b1; tick; read_enable[0] = 1'b0; ticks(off % 9); read_enable[0] = 1'b1; quiesce(0);
            end fin; end
        148: begin case_begin(n, "4 ports, 1 bank, every cycle, stop seen one cycle late");
            stop_lag = 1; tr_banks = 1; tr_sets = 4; tr_tags = 3; tr_ld = 100; tr_st = 100; tr_amo = 5; tr_vld = 50; tr_vst = 50; traffic(3000); stop_lag = 0; fin; end
        149: begin case_begin(n, "chains of same-set requests from all ports, one held in the middle");
            for (k = 0; k < 20; k = k + 1) begin
                read_enable[k % 3] = 1'b0;
                for (i = 0; i < 6; i = i + 1) begin st(A(1 + i, 0, 1), rv(0)); tick; ld(0, A(1 + (i + 1) % 6, 0, 1)); ld(1, A(1 + i, 0, 1)); tick; vs(A(1 + (i + 2) % 6, 0, 1)); if (i == 3) begin ticks(k); read_enable = {PORTS{1'b1}}; end end
                read_enable = {PORTS{1'b1}};
            end fin; end
        150: begin case_begin(n, "store then overlapping load, all sizes and offsets, gap 1 - 7 cycles");
            ldw(A(1, 0, 0)); quiesce(0);
            for (off = 1; off < 8; off = off + 1) for (i = 0; i < 4; i = i + 1) for (j = 0; j < 4; j = j + 1) begin
                sts(i, A(1, 0, 0) + 8 * (off % 8) + ((3 * off) % 8 & ~((1 << i) - 1)), rv(0)); ticks(off);
                lds(j % 2, j, A(1, 0, 0) + 8 * (off % 8) + ((3 * off) % 8 & ~((1 << j) - 1))); end
            fin; end
        151: begin case_begin(n, "load, store, load, AMO, load of one dword at gap 1 - 12, line missing");
            for (off = 1; off <= 12; off = off + 1) begin
                ld(0, A(1 + off, 0, 2)); ticks(off); st(A(1 + off, 0, 2), rv(0)); ticks(off); ld(1, A(1 + off, 0, 2)); ticks(off);
                am(OP_ADD, 2'd3, A(1 + off, 0, 2), 64'd7); ticks(off); ld(0, A(1 + off, 0, 2)); end
            fin; end
        152: begin case_begin(n, "every seat waits for one missing line, 25 rounds");
            for (k = 0; k < 25; k = k + 1) begin stall_r(1);
                for (i = 0; i < 8; i = i + 1) begin ld(0, A(1 + k, 0, k % NB) + 8 * i); if (i < 4) begin ld(1, A(1 + k, 0, k % NB) + 8 * i + 0); tick; st(A(1 + k, 0, k % NB) + 8 * i, rv(0)); tick; end end
                ticks(20 + k); stall_r(0); quiesce(0); end
            fin; end
        153: begin case_begin(n, "two lines, four ports, reads and writes change sides every cycle");
            for (i = 0; i < 400; i = i + 1) begin
                ld(0, A(1 + i % 2, 0, 0) + 8 * (i % 8)); ld(1, A(1 + i % 2, 0, 0) + 8 * ((i + 1) % 8)); st(A(2 - i % 2, 0, 0) + 8 * (i % 8), rv(0)); if (i % 5 == 0) begin tick; vl(A(1 + i % 2, 0, 0)); end tick; end
            fin; end
        154: begin case_begin(n, "40 misses in flight on 4 ports, reads stalled in bursts");
            for (i = 0; i < 160; i = i + 1) begin ld(i % 2, A(1 + i % 40, i % 5, i % 2)); if (i % 3 == 0) st(A(1 + (i + 7) % 40, i % 5, i % 2), rv(0)); if (i % 4 == 0) vl(A(1 + (i + 9) % 40, i % 5, i % 2)); stall_r((i / 8) % 2); end
            stall_r(0); fin; end
        155: begin case_begin(n, "ROB index used again in the cycle after its answer, 600 loads");
            for (i = 0; i < 4; i = i + 1) ldw(A(1, 0, i)); quiesce(0); window_reset;
            for (i = 0; i < 600; i = i + 1) begin ld(0, A(1, 0, i % NB) + 8 * (i % 8)); ld(1, A(1, 0, (i + 2) % NB) + 8 * (i % 8)); if (i % 50 == 49) ticks(10); end
            quiesce(0); check(window_answers[0] == 600 && window_answers[1] == 600, "every load was answered once"); fin; end
        156: begin case_begin(n, "late stop on all ports with bank conflicts and slow answers");
            stop_lag = 1; tr_banks = 2; tr_tags = 7; tr_bp = 25; tr_ld = 100; tr_st = 90; tr_vld = 40; tr_vst = 40; traffic(4000); stop_lag = 0; fin; end
        157: begin case_begin(n, "one old load of P0 against a full stream of P1 and P2 in its bank");
            for (i = 0; i < 4; i = i + 1) ldw(A(1 + i, 0, 0)); quiesce(0); window_reset;
            for (i = 0; i < 800; i = i + 1) begin
                if (i % 40 == 0) ld(0, A(1, 0, 0));
                if (can_send(1)) send(1, K_LD, 1'b0, 2'd3, A(2, 0, 0) + 8 * (i % 8), 0, OP_ADD, e); if (can_send(2)) send(2, K_ST, 1'b0, 2'd3, A(3, 0, 0) + 8 * (i % 8), rv(0), OP_ADD, e2); tick; end
            quiesce(0); $display("  P0 worst latency %0d", window_max_latency[0]); check(window_max_latency[0] < 100, "P0 is not starved (limit 100 cycles)"); fin; end
        158: begin case_begin(n, "a refill against a full stream of hits in its bank");
            for (i = 0; i < 4; i = i + 1) ldw(A(1 + i, 0, 0)); quiesce(0); window_reset;
            for (i = 0; i < 1500; i = i + 1) begin
                if (i % 60 == 0 && can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(10 + i / 60, 1, 0), 0, OP_ADD, e);
                if (can_send(1)) send(1, K_LD, 1'b0, 2'd3, A(1 + i % 4, 0, 0), 0, OP_ADD, e); if (can_send_vpu(0)) send_vpu(1'b0, A(1 + i % 4, 0, 0), 0, ev); tick; end
            quiesce(0); $display("  worst miss latency %0d", window_max_latency[0]); check(window_max_latency[0] < 400, "misses finish (limit 400 cycles)"); fin; end
        159: begin case_begin(n, "answers taken 5 percent of the cycles, all request kinds"); tr_bp = 5; tr_tags = 8; traffic(8000); fin; end
        160: begin case_begin(n, "ready for one cycle every 25 cycles on all ports");
            for (k = 0; k < 4000; k = k + 1) begin traffic(1); read_enable = (k % 25 == 0) ? {PORTS{1'b1}} : 0; vread_enable = (k % 25 == 12); end
            read_enable = {PORTS{1'b1}}; vread_enable = 1'b1; fin; end
        endcase
    endtask
    initial hard_main(141, 160, "tb_hard_order");
endmodule
