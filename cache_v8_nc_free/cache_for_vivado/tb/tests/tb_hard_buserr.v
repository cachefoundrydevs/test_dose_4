`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC261 - TC280: L2 answers with an error. Contract checked: every request is answered exactly once with its own answer type, the bad
// line is not kept, mem_err is set, and nothing (miss entry, tracker seat, vector-store slot) is lost.
module tb_hard_buserr;
`include "tb_hard_common.vh"
    reg [ADDR_WIDTH-1:0] la;
    reg vany = 1'b0;                                                        // 1: the data of a failed vector load is not checked
    always @* if (vany && vrsp_valid === 1'b1) vout_exp[vrsp_idx] = vrsp_data;
    task nochk; input integer x; out_chk[x] = 1'b0; endtask                 // the data of a failed read is not checked
    task good_again; input [ADDR_WIDTH-1:0] a; begin err_clear; quiesce(20); ref_from_mem(a); where(a); check(f_way < 0 && f_vc < 0, "the failed line was not kept"); ldw(a); stw(a + 8, rv(0)); vlw(a); end endtask
    task run_case;
        input integer n;
        begin expect_mem_err = 1'b1;
        case (n)
        261: begin case_begin(n, "load miss with a bus error: answered, not kept, next load is right"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); ld(i % 2, la); nochk(e); quiesce(0); good_again(la); end fin; end
        262: begin case_begin(n, "store miss with a bus error: acknowledged once, line not kept"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); st(la, rv(0)); quiesce(0); good_again(la); end fin; end
        263: begin case_begin(n, "AMO miss with a bus error: answered once, no write"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); am(OP_ADD, 2'd3, la, 64'd1); nochk(e2); quiesce(0); good_again(la); end fin; end
        264: begin case_begin(n, "LR miss with a bus error, then an SC: no hang, data exact"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); send_when_free(0, K_LR, 1'b0, 2'd3, la, 0, OP_ADD, e); nochk(e); quiesce(0); err_clear; sc_check(la, 2'd3, rv(0), 0, "SC after a failed LR", ok); ldw(la); end fin; end
        265: begin case_begin(n, "vector load miss with a bus error: answered once"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); vany = 1'b1; vl(la); quiesce(0); vany = 1'b0; good_again(la); end fin; end
        266: begin case_begin(n, "vector store miss with a bus error: answered once, as a write"); la = A(1, 0, 0); err_set(0, la); vs(la); quiesce(0); good_again(la); fin; end
        267: begin case_begin(n, "two vector stores of a bank fail, then 6 good ones: all are answered"); for (i = 0; i < 2; i = i + 1) begin la = A(1 + i, 0, 1); err_set(i, la); vs(la); end quiesce(0); err_clear; ref_from_mem(A(1, 0, 1)); ref_from_mem(A(2, 0, 1)); check(!v_vec_used[1], "the slots of the failed stores are free again"); wd_limit = cycles + 60000; for (i = 0; i < 6; i = i + 1) begin vs(A(3 + i, 0, 1)); tick; end fin; end
        268: begin case_begin(n, "7 loads wait for a line whose read fails: each is answered"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); for (j = 0; j < 7; j = j + 1) begin ld(j % 2, la + 8 * j); nochk(e); end quiesce(0); good_again(la); end fin; end
        269: begin case_begin(n, "error on one beat only: first, second, third, last"); for (err_beat = 0; err_beat < 4; err_beat = err_beat + 1) begin la = A(1, err_beat, 1); err_set(0, la); ld(0, la); nochk(e); quiesce(0); err_clear; quiesce(10); where(la); check(f_way < 0, "a line with one bad beat is not kept"); ldw(la); end err_beat = -1; fin; end
        270: begin case_begin(n, "failed reads while the port takes no answers"); for (k = 0; k < 6; k = k + 1) begin read_enable[0] = 1'b0; for (i = 0; i < 6; i = i + 1) begin err_set(i, A(1 + i, k, 0)); ld(0, A(1 + i, k, 0)); nochk(e); end ticks(300); read_enable[0] = 1'b1; quiesce(0); err_clear; for (i = 0; i < 6; i = i + 1) ldw(A(1 + i, k, 0)); end fin; end
        271: begin case_begin(n, "failed read into a set full of dirty lines: nothing is evicted or lost"); for (i = 0; i < 4; i = i + 1) begin fill(1, WAYS, i, i, 1'b1); quiesce(5); err_set(0, A(20, i, i)); ld(0, A(20, i, i)); nochk(e); quiesce(20); err_clear; for (j = 1; j <= WAYS; j = j + 1) begin where(A(j, i, i)); check(f_way >= 0, "the dirty lines are still in the cache"); end end fin; end
        272: begin case_begin(n, "8 misses at once, every second one fails"); for (k = 0; k < 6; k = k + 1) begin for (i = 0; i < 4; i = i + 1) err_set(i, A(2 + 2 * i, k, i)); for (i = 0; i < 8; i = i + 1) begin ld(i % 2, A(1 + i, k, (i / 2) % NB)); if (i % 2) nochk(e); end quiesce(0); err_clear; for (i = 0; i < 8; i = i + 1) ldw(A(1 + i, k, (i / 2) % NB)); end fin; end
        273: begin case_begin(n, "write-back answered with an error: reported, no hang, slot free again"); err_b = 1'b1; for (i = 0; i < 40; i = i + 1) st(A(1 + i, 0, 0), rv(0)); quiesce(100); err_b = 1'b0; fin; end
        274: begin case_begin(n, "answer code DECERR is an error too, the line is not kept"); err_code = 2'd3; la = A(1, 0, 0); err_set(0, la); ld(0, la); nochk(e); quiesce(0); good_again(la); err_code = 2'd2; fin; end
        275: begin case_begin(n, "answer code EXOKAY is no error: data right, line kept"); err_code = 2'd1; for (i = 0; i < 4; i = i + 1) begin err_set(0, A(1, i, i)); ldw(A(1, i, i)); quiesce(10); where(A(1, i, i)); check(f_way >= 0, "the line was kept"); end check(mem_err === 1'b0, "mem_err stays 0"); err_code = 2'd2; expect_mem_err = 1'b0; fin; end
        276: begin case_begin(n, "store and AMO upgrades of shared lines fail: the old copy is not reused"); for (i = 0; i < 4; i = i + 1) begin mem_sh_mode = 2'd2; la = A(1, i, i); ldw(la); quiesce(5); err_set(0, la); if (i % 2) begin am(OP_ADD, 2'd3, la, 64'd1); nochk(e2); end else st(la, rv(0)); quiesce(0); good_again(la); end fin; end
        277: begin case_begin(n, "snoop of a line whose read failed: not present"); for (i = 0; i < 4; i = i + 1) begin la = A(1, i, i); err_set(0, la); ld(0, la); nochk(e); quiesce(10); err_clear; sn_expect(la, i % 2, 1'b0, 1'b0, "a failed line is not present"); end fin; end
        278: begin case_begin(n, "failed store with younger stores and loads of the line waiting"); for (i = 0; i < 8; i = i + 1) begin la = A(1, i, i % NB); stall_r(1); err_set(0, la); st(la, rv(0)); tick; st(la + 8, rv(0)); tick; ld(0, la + 8); nochk(e); ticks(40); stall_r(0); quiesce(0); err_clear; ticks(5); where(la); check(f_way < 0, "no request found a usable line"); ref_from_mem(la); ldw(la); end fin; end
        279: begin case_begin(n, "one vector store fails in every bank, vector traffic goes on"); for (i = 0; i < NB; i = i + 1) begin err_set(i, A(1, 0, i)); vs(A(1, 0, i)); end quiesce(0); err_clear; for (i = 0; i < NB; i = i + 1) ref_from_mem(A(1, 0, i)); check(v_vec_used == 0, "no slot is lost"); wd_limit = cycles + 100000; tr_vst = 80; tr_vld = 20; traffic(1500); fin; end
        280: begin case_begin(n, "random traffic in which 4 read-only lines always fail"); for (i = 0; i < 4; i = i + 1) err_set(i, A(40, i, i)); for (k = 0; k < 400; k = k + 1) begin if (can_send(0)) begin send(0, K_LD, 1'b0, 2'd3, A(40, k % 4, k % 4) + 8 * (k % 8), 0, OP_ADD, e); nochk(e); end tr_ld = 40; tr_tags = 9; traffic(8); end err_clear; fin; end
        endcase end
    endtask
    initial hard_main(261, 280, "tb_hard_buserr");
endmodule
