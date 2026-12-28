`timescale 1ns/1ps
`include "l1d_defines.vh"
// TC301 - TC304: a port that takes no answers (its response FIFO is full) must not stop the other ports of the same bank.
//   TC301, 302, 304: the answers of the other port are MISS answers (bug B-6). TC303: they are hits (bug B-3, like TC36 of tb_spec_assoc).
module tb_hard_ports;
`include "tb_hard_common.vh"
    localparam HOLD_WAIT = 1500;               // cycles the other port gets to be answered (below STALL_MAX, when the held port is freed)
    integer first_e [0:7];                     // entries of the requests that must be answered during the hold
    integer left;                              // how many of them are still open
    // held port p: 8 load misses to bank b, answers not taken; then time for the line reads
    task hold_port;
        input integer p, b;
        integer q;
        begin
            read_enable[p] = 1'b0;
            for (q = 0; q < 8; q = q + 1) send_when_free(p, K_LD, 1'b0, 2'd3, A(1 + q % 2, q / 2, b), 0, OP_ADD, e);
            ticks(300);
        end
    endtask
    task run_case;
        input integer n;
        case (n)
        301: begin
            case_begin(n, "P0 holds 8 miss answers: 3 load misses of P1 in the same bank are answered");
            hold_port(0, 1);
            for (i = 0; i < 3; i = i + 1) send_when_free(1, K_LD, 1'b0, 2'd3, A(5, i, 1), 0, OP_ADD, first_e[i]);
            left = 3;
            for (j = 0; j < HOLD_WAIT && left != 0; j = j + 1) begin
                tick; left = 0; for (i = 0; i < 3; i = i + 1) if (out_v[first_e[i]]) left = left + 1; end
            $display("  after %0d cycles: %0d of 3 answers still missing", j, left);
            check(left == 0 && !read_enable[0], "P1 was answered while P0 was held");
            read_enable[0] = 1'b1; fin; end
        302: begin
            case_begin(n, "P1 holds 8 miss answers: a vector load miss in the same bank is answered");
            hold_port(1, 2);
            vl(A(5, 1, 2)); left = 1;
            for (j = 0; j < HOLD_WAIT && left != 0; j = j + 1) begin tick; left = vout_v[ev]; end
            $display("  after %0d cycles: %0d of 1 answers still missing", j, left);
            check(left == 0 && !read_enable[1], "the vector port was answered while P1 was held");
            read_enable[1] = 1'b1; fin; end
        303: begin
            case_begin(n, "P1 holds hit answers: load hits of P0 and stores of P2 in the same bank go on");
            for (i = 0; i < 3; i = i + 1) ldw(A(1, i, 3));
            quiesce(100); window_reset;
            read_enable[1] = 1'b0;
            for (i = 0; i < 8; i = i + 1) send_when_free(1, K_LD, 1'b0, 2'd3, A(1, 0, 3) + 8 * i, 0, OP_ADD, e);
            for (i = 0; i < 600; i = i + 1) begin
                if (can_send(0)) send(0, K_LD, 1'b0, 2'd3, A(1, 1, 3) + 8 * (i % 8), 0, OP_ADD, e);
                if (can_send(ST_PORT)) send(ST_PORT, K_ST, 1'b0, 2'd3, A(1, 2, 3) + 8 * (i % 8), rv(0), OP_ADD, e2);
                tick;
            end
            $display("  during the hold: P0 %0d answers, P2 %0d answers", window_answers[0], window_answers[ST_PORT]);
            check(window_answers[0] >= 75 && window_answers[ST_PORT] >= 75 && !read_enable[1], "P0 and P2 were answered while P1 was held");
            read_enable[1] = 1'b1; fin; end
        304: begin
            case_begin(n, "P0 holds 8 miss answers: 3 store misses of P2 in the same bank are answered");
            hold_port(0, 0);
            for (i = 0; i < 3; i = i + 1) send_when_free(ST_PORT, K_ST, 1'b0, 2'd3, A(5, i, 0), rv(0), OP_ADD, first_e[i]);
            left = 3;
            for (j = 0; j < HOLD_WAIT && left != 0; j = j + 1) begin
                tick; left = 0; for (i = 0; i < 3; i = i + 1) if (out_v[first_e[i]]) left = left + 1; end
            $display("  after %0d cycles: %0d of 3 answers still missing", j, left);
            check(left == 0 && !read_enable[0], "P2 was answered while P0 was held");
            read_enable[0] = 1'b1; fin; end
        endcase
    endtask
    initial hard_main(301, 304, "tb_hard_ports");
endmodule
