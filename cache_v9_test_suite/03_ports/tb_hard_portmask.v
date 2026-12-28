`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_portmask;
`include "tb_hard_common.vh"
    localparam FIRST = 583, LAST = 624, HOLD = 800;
    integer hold_pattern, held;
    reg [8*72-1:0] title;
    reg blocked_now;
    function [ADDR_WIDTH-1:0] port_line;
        input integer p;
        port_line = A(1 + 4 * p + {$random(seed)} % 4, {$random(seed)} % 2, {$random(seed)} % NB);
    endfunction
    integer free_answers [0:3];
    task hold_run;
        input [3:0] ports;
        begin
            window_reset;
            for (i = 0; i < HOLD; i = i + 1) begin
                blocked_now = (hold_pattern == 1) ? (i % 35 < 30) : 1'b1;
                for (j = 0; j < 3; j = j + 1) read_enable[j] = !(ports[j] && blocked_now);
                vread_enable = !(ports[3] && blocked_now);
                if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, port_line(0) + 8 * (i % 8), 0, OP_ADD, e);
                if (can_send(1)) send(1, K_LD, 1'b0, 2'd3, port_line(1) + 8 * (i % 8), 0, OP_ADD, e);
                if (can_send(ST_PORT)) send(ST_PORT, (i % 7 == 0) ? K_AMO : K_ST, 1'b0, 2'd3, port_line(2) + 8 * (i % 8), rv(0), OP_ADD, e2);
                if (can_send_vpu(0)) send_vpu(i % 2, port_line(3), rl(0), ev);
                if (hold_pattern == 2 && !bg_go && i % 25 == 0) begin bg_a = port_line(i / 25 % 4); bg_inv = pct(50); bg_ow = 1'b0; bg_go = 1'b1; end
                tick;
            end
            $display("  held %b: answers P0 %0d, P1 %0d, P2 %0d, P3 %0d", ports, window_answers[0], window_answers[1], window_answers[2], window_answers[PORTS]);
        end
    endtask
    task run_case;
        input integer n;
        begin
            hold_pattern = (n - FIRST) / 14; held = (n - FIRST) % 14 + 1;
            $sformat(title, "held ports P3..P0 = %b, pattern %0d", held[3:0], hold_pattern);
            case_begin(n, title);
            hold_run(4'b0000);
            for (j = 0; j < 4; j = j + 1) free_answers[j] = window_answers[(j == 3) ? PORTS : j];
            sn_done; quiesce(50); check(free_answers[0] > 3 && free_answers[1] > 3 && free_answers[2] > 3 && free_answers[3] > 3, "setup: every port gets answers when none is held");
            hold_run(held[3:0]);
            for (j = 0; j < 4; j = j + 1)
                if (!held[j]) check(3 * window_answers[(j == 3) ? PORTS : j] >= free_answers[j], "a free port gets at least a third of the answers it gets when no port is held");
            read_enable = {PORTS{1'b1}}; vread_enable = 1'b1;
            fin;
        end
    endtask
    initial hard_main(FIRST, LAST, "tb_hard_portmask");
endmodule
