`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_tag_two_bits;
`include "tb_hard_common.vh"
    localparam TAG_BITS = TAGW + 7;
    integer bit_a, bit_b;
    integer round;
    reg [ADDR_WIDTH-1:0] line_x, line_y;
    task damage;
        input [ADDR_WIDTH-1:0] a;
        input integer first_bit, second_bit;
        begin
            flip(a, 1'b1, first_bit);
            fl_bit = second_bit; -> fl_ev; #1; tick;
        end
    endtask
    task expect_one_read;
        begin quiesce(5); check(watch_reads == 1, "the damaged line was read from L2 once"); end
    endtask
    task watch_only;
        input [ADDR_WIDTH-1:0] a;
        begin count_reads_reset; watch_line_add(a); end
    endtask
    task run_case;
        input integer n;
        begin
        expect_ecc_unc = 1'b1;
        case (n)
        305: begin
            case_begin(n, "clean line, two wrong tag bits: the load is answered with the right data");
            for (round = 0; round < 8; round = round + 1) begin
                line_x = A(1, round, round % NB);
                ldw(line_x); damage(line_x, round, 49 - round); watch_only(line_x);
                ldw(line_x + 8 * round); expect_one_read;
                watch_only(line_x); ldw(line_x); quiesce(5); check(watch_reads == 0, "after that the line hits again");
            end
            fin;
        end
        306: begin
            case_begin(n, "every kind of request to a clean damaged line is answered");
            for (round = 0; round < 12; round = round + 1) begin
                line_x = A(1, round, round % NB);
                ldw(line_x); damage(line_x, 2 + round, 20 + round);
                case (round % 6)
                    0: ldw(line_x + 16);
                    1: stw(line_x + 16, rv(0));
                    2: amw(OP_ADD, 2'd3, line_x + 16, rv(0));
                    3: vlw(line_x);
                    4: vsw(line_x);
                    default: begin lrw(0, 2'd3, line_x); sc_check(line_x, 2'd3, rv(0), 1, "SC after an LR that met the damage", ok); end
                endcase
                ldw(line_x + 16); vlw(line_x);
            end
            fin;
        end
        307: begin
            case_begin(n, "a request to a healthy line of the set is answered from the cache");
            for (round = 0; round < 8; round = round + 1) begin
                line_x = A(1, round, round % NB); line_y = A(2, round, round % NB);
                ldw(line_x); stw(line_y, rv(0)); damage(line_x, 5, 6 + round); watch_only(line_y);
                ldw(line_y); quiesce(5); check(watch_reads == 0, "the healthy dirty line still hits");
                ldw(line_x);
            end
            fin;
        end
        308: begin
            case_begin(n, "dirty damaged line: its new data is lost, the request gets what memory holds");
            for (round = 0; round < 9; round = round + 1) begin
                line_x = A(1, round, round % NB);
                stw(line_x + 8, rv(0)); quiesce(20); damage(line_x, 10 + round, 30); ref_from_mem(line_x);
                case (round % 3)
                    0: ldw(line_x + 8);
                    1: stw(line_x + 16, rv(0));
                    default: amw(OP_ADD, 2'd3, line_x + 8, 64'd5);
                endcase
                ldw(line_x + 8); ldw(line_x + 16);
            end
            fin;
        end
        309: begin
            case_begin(n, "every way of the set damaged at once");
            for (round = 0; round < 4; round = round + 1) begin
                for (i = 0; i < WAYS; i = i + 1) ldw(A(1 + i, round, round));
                quiesce(20);
                for (i = 0; i < WAYS; i = i + 1) begin where(A(1 + i, round, round)); if (f_way >= 0) damage(A(1 + i, round, round), 3 + i, 40 - i); end
                for (i = 0; i < WAYS; i = i + 1) ldw(A(1 + i, round, round));
            end
            fin;
        end
        310: begin
            case_begin(n, "one way with two wrong bits and one with a single wrong bit, dirty");
            for (round = 0; round < 8; round = round + 1) begin
                line_x = A(1, round, round % NB); line_y = A(2, round, round % NB);
                if (round % 2) begin stw(line_y, rv(0)); ldw(line_x); end else begin ldw(line_x); stw(line_y, rv(0)); end
                quiesce(5); damage(line_x, 7, 8); flip(line_y, 1'b1, 4 + round); watch_only(line_y);
                if (round % 4 < 2) ldw(line_x); else ldw(line_y);
                ldw(line_y); ldw(line_x); quiesce(5); check(watch_reads == 0, "the line with the single wrong bit was repaired, not lost");
            end
            fin;
        end
        311: begin
            case_begin(n, "120 pairs of tag and check bits");
            line_x = A(1, 0, 1);
            for (round = 0; round < 120; round = round + 1) begin
                bit_a = (round * 23) % TAG_BITS; bit_b = (bit_a + 1 + (round * 7) % (TAG_BITS - 1)) % TAG_BITS;
                ldw(line_x); damage(line_x, bit_a, bit_b); ldw(line_x + 8 * (round % 8));
            end
            fin;
        end
        312: begin
            case_begin(n, "damage between LR and SC");
            for (round = 0; round < 6; round = round + 1) begin
                line_x = A(1, round, round % NB);
                ldw(line_x); lrw(0, 2'd3, line_x); damage(line_x, 12, 13 + round);
                sc_check(line_x, 2'd3, rv(0), 0, "SC on a line that was thrown away", ok); ldw(line_x);
            end
            fin;
        end
        313: begin
            case_begin(n, "loads of all ports back to back while ways of their sets are damaged");
            tr_tags = WAYS; tr_sets = 2; tr_st = 0; tr_amo = 0; tr_vst = 0; tr_vld = 40; tr_ld = 90;
            traffic(300);
            for (round = 0; round < 80; round = round + 1) begin
                line_x = tr_line(0); quiesce(3); ldw(line_x); quiesce(30); where(line_x);
                if (f_way >= 0) damage(line_x, round % 50, (round + 11) % 50);
                traffic(40);
            end
            fin;
        end
        default: begin
            case_begin(n, "a load burst from both load ports to the damaged line and its set");
            for (round = 0; round < 12; round = round + 1) begin
                line_x = A(1, round, round % NB); line_y = A(2, round, round % NB);
                ldw(line_x); ldw(line_y); damage(line_x, 1, 2 + round);
                ld(0, line_x); ld(1, line_y); ld(0, line_x + 8); ld(1, line_x + 16); ld(0, line_y + 8); st(line_y + 24, rv(0)); ld(1, line_y + 24);
                quiesce(5);
            end
            fin;
        end
        endcase
        end
    endtask
    initial hard_main(305, 314, "tb_tag_two_bits");
endmodule
