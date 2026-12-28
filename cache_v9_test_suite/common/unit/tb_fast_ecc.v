`timescale 1ns/1ps
`default_nettype none
module tb_fast_ecc;
    localparam RANDOM_WORDS = 20000;
    reg  [63:0] word;
    reg  [6:0]  syndrome;
    reg         fix_enable;
    wire [7:0]  check_fast_64, check_ref_64;
    wire [6:0]  check_fast_50, check_ref_50;
    wire [63:0] fixed_fast_64, fixed_ref_64;
    wire [49:0] fixed_fast_50, fixed_ref_50;
    l1d_ecc_enc     #(.DATA_WIDTH(64), .HAMMING_WIDTH(7)) u_enc_fast_64 (.data(word),       .check_bits(check_fast_64));
    l1d_ecc_enc_ref #(.DATA_WIDTH(64), .HAMMING_WIDTH(7)) u_enc_ref_64  (.data(word),       .check_bits(check_ref_64));
    l1d_ecc_enc     #(.DATA_WIDTH(50), .HAMMING_WIDTH(6)) u_enc_fast_50 (.data(word[49:0]), .check_bits(check_fast_50));
    l1d_ecc_enc_ref #(.DATA_WIDTH(50), .HAMMING_WIDTH(6)) u_enc_ref_50  (.data(word[49:0]), .check_bits(check_ref_50));
    l1d_ecc_fix     #(.DATA_WIDTH(64), .HAMMING_WIDTH(7)) u_fix_fast_64 (.data(word),       .syndrome(syndrome),      .fix_enable(fix_enable), .fixed_data(fixed_fast_64));
    l1d_ecc_fix_ref #(.DATA_WIDTH(64), .HAMMING_WIDTH(7)) u_fix_ref_64  (.data(word),       .syndrome(syndrome),      .fix_enable(fix_enable), .fixed_data(fixed_ref_64));
    l1d_ecc_fix     #(.DATA_WIDTH(50), .HAMMING_WIDTH(6)) u_fix_fast_50 (.data(word[49:0]), .syndrome(syndrome[5:0]), .fix_enable(fix_enable), .fixed_data(fixed_fast_50));
    l1d_ecc_fix_ref #(.DATA_WIDTH(50), .HAMMING_WIDTH(6)) u_fix_ref_50  (.data(word[49:0]), .syndrome(syndrome[5:0]), .fix_enable(fix_enable), .fixed_data(fixed_ref_50));
    integer errors, compares, step, seed;
    task compare;
        begin
            #1;
            compares = compares + 1;
            if (check_fast_64 !== check_ref_64 || check_fast_50 !== check_ref_50 || fixed_fast_64 !== fixed_ref_64 || fixed_fast_50 !== fixed_ref_50) begin
                errors = errors + 1;
                if (errors <= 10) $display("ERROR: word %h syndrome %h enable %b: check %b/%b %b/%b fixed %h/%h %h/%h", word, syndrome, fix_enable,
                    check_fast_64, check_ref_64, check_fast_50, check_ref_50, fixed_fast_64, fixed_ref_64, fixed_fast_50, fixed_ref_50);
            end
        end
    endtask
    initial begin
        errors = 0; compares = 0; seed = 1; syndrome = 7'd0; fix_enable = 1'b0;
        word = 64'd0; compare; word = ~64'd0; compare;
        for (step = 0; step < 64; step = step + 1) begin word = 64'd1 << step; compare; end
        for (step = 0; step < 256; step = step + 1) begin
            word = {$random(seed), $random(seed)}; {fix_enable, syndrome} = step; compare;
        end
        for (step = 0; step < RANDOM_WORDS; step = step + 1) begin
            word = {$random(seed), $random(seed)}; {fix_enable, syndrome} = $random(seed);
            if (step % 8 == 7) word[{$random(seed)} % 64] = 1'bx;
            if (step % 16 == 15) syndrome[{$random(seed)} % 7] = 1'bx;
            compare;
        end
        $display("%0d comparisons, %0d differences", compares, errors);
        if (errors == 0) $display("TEST PASSED: tb_fast_ecc"); else $display("TEST FAILED: tb_fast_ecc");
        $finish;
    end
endmodule
`default_nettype wire
