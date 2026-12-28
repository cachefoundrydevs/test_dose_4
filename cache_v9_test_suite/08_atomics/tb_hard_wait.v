`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_hard_wait;
`include "tb_hard_common.vh"
    localparam FIRST = 693, LAST = 704, TRIES = 20, ENOUGH = 200, LONGEST = 2000;
    integer gap, idle_count, good, longest, started;
    reg     storm_on = 1'b0;
    reg [ADDR_WIDTH-1:0] la;
    reg [8*72-1:0] title;
    initial idle_count = 0;
    always @(negedge clk) begin
        idle_count = (bg_go || !storm_on) ? 0 : idle_count + 1;
        if (storm_on && !bg_go && idle_count > gap) begin bg_a = la; bg_inv = 1'b1; bg_ow = 1'b0; bg_go = 1'b1; idle_count = 0; end
    end
    task run_case;
        input integer n;
        begin
            case ((n - FIRST) % 6) 0: gap = 5; 1: gap = 20; 2: gap = 50; 3: gap = 100; 4: gap = 200; default: gap = 400; endcase
            $sformat(title, "%0s under invalidate snoops, %0d cycles between them", (n - FIRST) / 6 ? "LR / SC" : "AMO", gap);
            case_begin(n, title);
            la = A(1, 0, n % NB); stw(la, 64'd0); good = 0; longest = 0;
            storm_on = 1'b1;
            for (i = 0; i < TRIES; i = i + 1) begin
                started = cyc;
                if ((n - FIRST) / 6) begin lrw(i % 2, 2'd3, la); sc_check(la, 2'd3, rv(0), 0, "SC in the storm", ok); if (ok) good = good + 1; end
                else begin
                    am(OP_ADD, 2'd3, la, 64'd1); tick;
                    while (out_v[e2] && cyc - started < 4 * LONGEST) tick;
                    if (!out_v[e2]) good = good + 1; else begin storm_on = 1'b0; quiesce(0); storm_on = 1'b1; end
                end
                if (cyc - started > longest) longest = cyc - started;
            end
            storm_on = 1'b0; tick; sn_done; quiesce(5);
            $display("  WAIT gap %0d: %0d of %0d done, longest %0d cycles", gap, good, TRIES, longest);
            if (gap >= ENOUGH) begin check(good >= TRIES / 2, "at least half of the tries succeed"); check(longest < LONGEST, "no try takes longer than 2000 cycles"); end
            ldw(la); fin;
        end
    endtask
    initial hard_main(FIRST, LAST, "tb_hard_wait");
endmodule
