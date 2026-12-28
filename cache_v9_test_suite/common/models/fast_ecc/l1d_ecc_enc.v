`ifndef L1D_ECC_ENC_V
`define L1D_ECC_ENC_V
`default_nettype none
module l1d_ecc_enc #(
    parameter DATA_WIDTH    = 64,
    parameter HAMMING_WIDTH = 7
) (
    input  wire [DATA_WIDTH-1:0]  data,
    output wire [HAMMING_WIDTH:0] check_bits
);
    function [(HAMMING_WIDTH+1)*DATA_WIDTH-1:0] build_masks;
        input integer unused_input;
        integer code_position;
        integer data_bit;
        integer hamming_bit;
        begin
            build_masks = {((HAMMING_WIDTH+1)*DATA_WIDTH){1'b0}};
            data_bit    = 0;
            for (code_position = 1; code_position <= DATA_WIDTH + HAMMING_WIDTH; code_position = code_position + 1)
                if ((code_position & (code_position - 1)) != 0 && data_bit < DATA_WIDTH) begin
                    build_masks[HAMMING_WIDTH*DATA_WIDTH + data_bit] = 1'b1;
                    for (hamming_bit = 0; hamming_bit < HAMMING_WIDTH; hamming_bit = hamming_bit + 1)
                        if (((code_position >> hamming_bit) & 1) != 0) begin
                            build_masks[hamming_bit*DATA_WIDTH + data_bit]   = 1'b1;
                            build_masks[HAMMING_WIDTH*DATA_WIDTH + data_bit] = ~build_masks[HAMMING_WIDTH*DATA_WIDTH + data_bit];
                        end
                    data_bit = data_bit + 1;
                end
        end
    endfunction
    localparam [(HAMMING_WIDTH+1)*DATA_WIDTH-1:0] MASKS = build_masks(0);
    genvar check_bit_idx;
    generate
        for (check_bit_idx = 0; check_bit_idx <= HAMMING_WIDTH; check_bit_idx = check_bit_idx + 1) begin : g_check_bit
            assign check_bits[check_bit_idx] = ^(data & MASKS[check_bit_idx*DATA_WIDTH +: DATA_WIDTH]);
        end
    endgenerate
endmodule
`default_nettype wire
`endif
