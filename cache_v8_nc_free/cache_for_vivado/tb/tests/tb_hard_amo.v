`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC181 - TC200: AMO arithmetic corners and AMOs inside pipeline races.
module tb_hard_amo;
`include "tb_hard_common.vh"
    function [63:0] corner;
        input integer q;
        case (q % 12)
            0: corner = 64'd0;                    1: corner = 64'd1;                    2: corner = ~64'd0;
            3: corner = 64'h8000_0000_0000_0000;  4: corner = 64'h7fff_ffff_ffff_ffff;  5: corner = 64'h0000_0000_8000_0000;
            6: corner = 64'h0000_0000_7fff_ffff;  7: corner = 64'hffff_ffff_0000_0000;  8: corner = 64'h0000_0000_ffff_ffff;
            9: corner = 64'h8000_0000_8000_0000; 10: corner = 64'h7fff_ffff_8000_0000;  default: corner = 64'h0000_0001_0000_0000;
        endcase
    endfunction
    task cross_op; input [3:0] op; input [1:0] sz;                  // all 144 pairs of corner values
        for (i = 0; i < 12; i = i + 1) for (j = 0; j < 12; j = j + 1) begin
            st(A(1, 0, i % NB) + 8 * (j % 8), corner(i)); am(op, sz, A(1, 0, i % NB) + 8 * (j % 8) + ((sz == 2'd2) ? 4 * (i % 2) : 0), corner(j)); ld(j % 2, A(1, 0, (i + 1) % NB) + 8 * (j % 8)); end
    endtask
    task run_case;
        input integer n;
        case (n)
        181: begin case_begin(n, "AMOADD.D, 144 pairs of corner values"); cross_op(OP_ADD, 2'd3); fin; end
        182: begin case_begin(n, "AMOMIN.D, 144 pairs of corner values"); cross_op(OP_MIN, 2'd3); fin; end
        183: begin case_begin(n, "AMOMAX.D, 144 pairs of corner values"); cross_op(OP_MAX, 2'd3); fin; end
        184: begin case_begin(n, "AMOMINU.D and AMOMAXU.D, 144 pairs of corner values each"); cross_op(OP_MINU, 2'd3); cross_op(OP_MAXU, 2'd3); fin; end
        185: begin case_begin(n, "AMOMIN.W and AMOMAX.W with misleading upper halves"); cross_op(OP_MIN, 2'd2); cross_op(OP_MAX, 2'd2); fin; end
        186: begin case_begin(n, "AMOMINU.W and AMOMAXU.W with misleading upper halves"); cross_op(OP_MINU, 2'd2); cross_op(OP_MAXU, 2'd2); fin; end
        187: begin case_begin(n, "AMOSWAP / ADD / XOR / AND / OR .W: the other word never changes"); for (k = 0; k < 5; k = k + 1) cross_op(k, 2'd2); fin; end
        188: begin case_begin(n, "AMOADD carry through every one of the 64 bit positions");
            for (i = 0; i < 64; i = i + 1) begin st(A(1, 0, 0), (64'd1 << i) - 1); am(OP_ADD, 2'd3, A(1, 0, 0), 64'd1); am(OP_ADD, 2'd3, A(1, 0, 0), 64'd1 << i); st(A(1, 0, 0) + 8, ~64'd0 << i); am(OP_ADD, 2'd3, A(1, 0, 0) + 8, 64'd1 << i); end
            for (i = 0; i < 400; i = i + 1) am(OP_ADD, 2'd3, A(1, 0, 0), rv(0) >> (i % 64)); fin; end
        189: begin case_begin(n, "64 chained AMOs of all kinds to one dword without a gap");
            stw(A(1, 0, 1), rv(0)); for (k = 0; k < 6; k = k + 1) begin for (i = 0; i < 64; i = i + 1) am((i * 5 + k) % 9, 2'd3, A(1, 0, 1), rv(0)); ld(0, A(1, 0, 1)); end fin; end
        190: begin case_begin(n, "AMOs to four banks in a row with loads of the results next cycle");
            for (i = 0; i < 200; i = i + 1) begin am(i % 9, 2'd3, A(1 + i % 3, 0, i % NB), rv(0)); tick; ld(0, A(1 + i % 3, 0, i % NB)); ld(1, A(1 + (i + 2) % 3, 0, (i + 3) % NB)); end fin; end
        191: begin case_begin(n, "AMO swept over the refill that evicts the AMO line");
            for (off = 0; off < 40; off = off + 1) begin fill(1, WAYS, off, off % NB, 1'b1); quiesce(4); ld(0, A(20, off, off % NB)); ticks(8 + off); for (j = 1; j <= WAYS; j = j + 1) am(OP_ADD, 2'd3, A(j, off, off % NB), 64'd1); quiesce(0); for (j = 1; j <= WAYS; j = j + 1) ld(j % 2, A(j, off, off % NB)); end fin; end
        192: begin case_begin(n, "AMO, then load / store / vector load / vector store at gap 1 - 7");
            stw(A(1, 0, 0), rv(0)); for (off = 1; off < 8; off = off + 1) for (j = 0; j < 4; j = j + 1) begin am(OP_ADD, 2'd3, A(1, 0, 0) + 8 * j, 64'd9); ticks(off); case (j) 0: ld(0, A(1, 0, 0)); 1: sts(2'd1, A(1, 0, 0) + 10, rv(0)); 2: vl(A(1, 0, 0)); default: vs(A(1, 0, 0)); endcase ticks(off); vl(A(1, 0, 0)); end fin; end
        193: begin case_begin(n, "snoop 0 - 20 cycles behind an AMO: carries the AMO result");
            for (off = 0; off <= 20; off = off + 1) begin stw(A(1, off, 2), rv(0)); quiesce(4); am(OP_ADD, 2'd3, A(1, off, 2), 64'd1); ticks(1 + off); sn(A(1, off, 2), 1'b1, 1'b0); check(!snoop_dirty || total_out != 0 || snoop_data == ref_line(A(1, off, 2)), "the snoop data holds the AMO result"); ldw(A(1, off, 2)); end fin; end
        194: begin case_begin(n, "AMO upgrades a shared line, invalidate snoop close behind");
            mem_sh_mode = 2'd2; for (off = 0; off < 20; off = off + 1) begin ldw(A(1, off, 1)); am(OP_MAXU, 2'd3, A(1, off, 1), rv(0)); ticks(1 + off); sn(A(1, off, 1), 1'b1, off % 2); ldw(A(1, off, 1)); end fin; end
        195: begin case_begin(n, "AMO misses when every miss entry is busy, reads stalled");
            for (k = 0; k < 6; k = k + 1) begin stall_ar(1); for (i = 0; i < MSHR; i = i + 1) ld(i % 2, A(10 + i + 5 * k, i % 4, 0)); ticks(30); for (i = 0; i < 4; i = i + 1) am(OP_ADD, 2'd3, A(1 + k, i, 0), 64'd1); ticks(30 + 7 * k); stall_ar(0); quiesce(0); end fin; end
        196: begin case_begin(n, "AMO and store by turns on two lines of one set, one bank");
            for (i = 0; i < 300; i = i + 1) begin if (i % 2) st(A(1 + (i / 2) % 2, 0, 0) + 8 * (i % 8), rv(0)); else am(i % 9, 2'd2 + i[1], A(1 + (i / 2 + 1) % 2, 0, 0) + 8 * (i % 7), rv(0)); if (i % 3 == 0) begin tick; ld(0, A(1 + i % 2, 0, 0) + 8 * (i % 8)); end end fin; end
        197: begin case_begin(n, "P2 takes no answers while AMOs wait: none runs twice");
            stw(A(1, 0, 3), 64'd0); for (k = 0; k < 20; k = k + 1) begin read_enable[ST_PORT] = 1'b0; for (i = 0; i < 8; i = i + 1) am(OP_ADD, 2'd3, A(1, 0, 3), 64'd1); ticks(20 + 3 * k); read_enable[ST_PORT] = 1'b1; quiesce(0); end ldw(A(1, 0, 3)); check(got_d[e] == 64'd160, "160 increments give 160"); fin; end
        198: begin case_begin(n, "AMOs at the first and last dword / word of lines, first and last set");
            for (i = 0; i < 32; i = i + 1) begin am(i % 9, 2'd3, line_addr(1 + i % 5, (i[0]) ? SETS - 1 : 0, i[1] ? NB - 1 : 0) + (i[2] ? 56 : 0), rv(0)); am(i % 9, 2'd2, line_addr(1 + i % 5, (i[0]) ? SETS - 1 : 0, i[1] ? NB - 1 : 0) + (i[2] ? 60 : 0), rv(0)); end fin; end
        199: begin case_begin(n, "AMOs to dirty VC lines, write channel stalled");
            stall_w(1); fill(1, WAYS + VCS - 2, 0, 0, 1'b1); for (i = 0; i < 24; i = i + 1) am(i % 9, 2'd3, A(1 + (i * 5) % (WAYS + VCS - 2), 0, 0) + 8 * (i % 8), rv(0)); ticks(300); check(total_out == 0, "the AMOs need no write channel"); stall_w(0); fin; end
        200: begin case_begin(n, "AMO-heavy random traffic with evictions, snoops and slow answers"); tr_amo = 90; tr_st = 10; tr_tags = 8; tr_words = 2; tr_sn = 20; tr_bp = 60; traffic(6000); fin; end
        endcase
    endtask
    initial hard_main(181, 200, "tb_hard_amo");
endmodule
