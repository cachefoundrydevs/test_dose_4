`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_mix;
`include "tb_hard_common.vh"
    localparam FIRST = 633, LAST = 692, PARTS = 8, FLIPS = 4, ERR_TAG = 40;
    integer kind, part, flipped;
    reg use_stall, use_data, use_tag, use_err;
    reg [ADDR_WIDTH-1:0] flip_line [0:FLIPS-1];
    integer flip_word [0:FLIPS-1];
    reg [ADDR_WIDTH-1:0] la;
    reg [8*72-1:0] title;
    task flip_some;
        integer q, x;
        reg     again;
        begin
            quiesce(20); flipped = 0;
            for (q = 0; q < 3 * FLIPS && flipped < FLIPS; q = q + 1) begin
                la = tr_line(0); again = 1'b0;
                for (x = 0; x < flipped; x = x + 1) if (flip_line[x] == la) again = 1'b1;
                where(la);
                fl_b = (la / LINE) % NB; fl_s = pr_s; fl_w = f_way;
                for (x = 0; x < flipped; x = x + 1) if (flip_word[x] == fl_s * NB * WAYS + fl_b * WAYS + fl_w) again = 1'b1;
                if (!again && f_way >= 0 && v_state[fl_b][2*fl_w +: 2] != 0 && v_tag[fl_b*WAYS + fl_w] == la / TAG_STRIDE) begin
                    fl_tag = use_tag && (!use_data || pct(50));
                    fl_bit = fl_tag ? {$random(seed)} % 57 : {$random(seed)} % 576;
                    -> fl_ev; #1; tick;
                    flip_line[flipped] = la; flip_word[flipped] = fl_s * NB * WAYS + fl_b * WAYS + fl_w; flipped = flipped + 1;
                end
            end
        end
    endtask
    task run_case;
        input integer n;
        begin
            seed = n * 7919; kind = (n - FIRST) % 6;
            use_stall = (kind == 1 || kind == 5); use_data = (kind == 2 || kind == 5); use_tag = (kind == 3 || kind == 5); use_err = (kind == 4 || kind == 5);
            $sformat(title, "random mix %0d, seed %0d", kind, seed); case_begin(n, title);
            tr_tags = 5 + n % 4; tr_sets = 1 + n % 3; tr_sn = 8; tr_ow = 40; tr_amo = 20; tr_vld = 20; tr_vst = 20;
            tr_bp = use_err ? 40 : 95;
            if (use_err) begin expect_mem_err = 1'b1; for (i = 0; i < 4; i = i + 1) err_set(i, A(ERR_TAG, i, i)); end
            for (part = 0; part < PARTS; part = part + 1) begin
                if (use_data || use_tag) flip_some;
                for (k = 0; k < 10; k = k + 1) begin
                    if (use_stall) begin stall_w(pct(30)); stall_b(pct(30)); stall_ar(pct(30)); stall_r(pct(30)); end
                    if (use_err && can_send(0)) begin send(0, K_LD, 1'b0, 2'd3, A(ERR_TAG, k % 4, k % 4) + 8 * (k % 8), 0, OP_ADD, e); out_chk[e] = 1'b0; end
                    traffic(20);
                end
                if (use_stall) begin stall_w(0); stall_b(0); stall_ar(0); stall_r(0); end
                if (use_data || use_tag) begin quiesce(5); for (k = 0; k < flipped; k = k + 1) vlw(flip_line[k]); end
            end
            quiesce(5); err_clear; fin;
        end
    endtask
    initial hard_main(FIRST, LAST, "tb_hard_mix");
endmodule
