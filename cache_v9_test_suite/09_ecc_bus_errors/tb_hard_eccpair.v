`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_eccpair;
`include "tb_hard_common.vh"
    localparam FIRST = 401, LAST = 528, OFFSETS = 10;
    integer wrong_kind, first_event, second_event;
    reg [ADDR_WIDTH-1:0] la;
    reg [8*72-1:0] title;
    task fill_set;
        input integer step;
        begin
            stw(la + 8 * (step % 8), rv(0));
            for (j = 2; j <= WAYS; j = j + 1) ldw(A(j, step, step % NB));
            quiesce(5);
        end
    endtask
    task event_start;
        input integer kind, step;
        integer q;
        case (kind)
            0: ld(step % 2, la + 8 * (step % 8));
            1: st(la + 8 * ((step + 3) % 8), rv(0));
            2: am(step % 9, 2'd3, la + 8 * ((step + 5) % 8), rv(0));
            3: vl(la);
            4: vs(la);
            5: sn_start(la, 1'b0, 1'b0);
            6: sn_start(la, 1'b1, 1'b0);
            default: for (q = 0; q < WAYS; q = q + 1) ld(q % 2, A(10 + q, step, step % NB));
        endcase
    endtask
    task run_case;
        input integer n;
        begin
            wrong_kind = (n - FIRST) / 64; first_event = ((n - FIRST) / 8) % 8; second_event = (n - FIRST) % 8;
            $sformat(title, "wrong %0s bit, event %0d then event %0d, 0 - 9 cycles apart", wrong_kind ? "data" : "tag", first_event, second_event);
            case_begin(n, title);
            for (i = 0; i < OFFSETS; i = i + 1) begin
                la = A(1, i, i % NB);
                fill_set(i);
                where(la);
                if (f_way < 0) begin quiesce(QUIET_CYCLES); fill_set(i); end
                if (wrong_kind) flip(la, 1'b0, (61 * i + 8 * first_event + second_event) % 576);
                else            flip(la, 1'b1, (7 * i + 8 * first_event + second_event) % 57);
                event_start(first_event, i); ticks(i); event_start(second_event, i + 1 - (second_event == 7));
                tick; sn_done; quiesce(3);
                vlw(la);
            end
            fin;
        end
    endtask
    initial hard_main(FIRST, LAST, "tb_hard_eccpair");
endmodule
