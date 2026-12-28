`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_errpair;
`include "tb_hard_common.vh"
    localparam FIRST = 529, LAST = 582, OFFSETS = 12;
    integer first_event, second_event;
    reg [ADDR_WIDTH-1:0] la, other;
    reg [8*72-1:0] title;
    reg vany = 1'b0;
    always @* if (vany && vrsp_valid === 1'b1) vout_exp[vrsp_idx] = vrsp_data;
    task event_start;
        input integer kind, step;
        integer q;
        case (kind)
            0: begin ld(step % 2, la + 8 * (step % 8)); out_chk[e] = 1'b0; end
            1: st(la + 8 * ((step + 3) % 8), rv(0));
            2: begin am(step % 9, 2'd3, la, rv(0)); out_chk[e2] = 1'b0; end
            3: vl(la);
            4: vs(la);
            5: sn_start(la, 1'b0, 1'b0);
            6: sn_start(la, 1'b1, 1'b0);
            7: for (q = 0; q < 4; q = q + 1) ld(q % 2, A(20 + q, step, step % NB));
            default: st(other, rv(0));
        endcase
    endtask
    task run_case;
        input integer n;
        begin
            expect_mem_err = 1'b1;
            first_event = (n - FIRST) / 9; second_event = (n - FIRST) % 9;
            $sformat(title, "failed read of request %0d, event %0d 0 - 33 cycles later", first_event, second_event);
            case_begin(n, title);
            for (i = 0; i < OFFSETS; i = i + 1) begin
                la = A(1, i, i % NB); other = A(30, i, i % NB);
                fill(5, WAYS, i, i % NB, 1'b1); quiesce(5);
                quiesce(QUIET_CYCLES);
                sn(la, 1'b1, 1'b0); sn(other, 1'b1, 1'b0); quiesce(5);
                where(la); check(f_way < 0 && f_vc < 0, "setup: the line is not in the cache");
                err_set(0, la); err_set(1, other); vany = 1'b1;
                if (first_event == 5) begin send_when_free(0, K_LR, 1'b0, 2'd3, la, 0, OP_ADD, e); out_chk[e] = 1'b0; end
                else event_start(first_event, i);
                ticks(3 * i); event_start(second_event, i);
                tick; sn_done; quiesce(20);
                vany = 1'b0; err_clear; ref_from_mem(la); ref_from_mem(other);
                where(la); check(f_way < 0 && f_vc < 0, "the failed line was not kept");
                ldw(la); stw(la + 8, rv(0)); vlw(la); ldw(other);
                for (j = 0; j < WAYS; j = j + 1) ldw(A(5 + j, i, i % NB) + 8 * (j % 8));
            end
            fin;
        end
    endtask
    initial hard_main(FIRST, LAST, "tb_hard_errpair");
endmodule
