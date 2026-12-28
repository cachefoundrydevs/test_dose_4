`ifndef L1D_ECC_FIX_V
`define L1D_ECC_FIX_V
`default_nettype none
module l1d_ecc_fix #(
    parameter DATA_WIDTH    = 64,
    parameter HAMMING_WIDTH = 7
) (
    input  wire [DATA_WIDTH-1:0]    data,
    input  wire [HAMMING_WIDTH-1:0] syndrome,
    input  wire                     fix_enable,
    output wire [DATA_WIDTH-1:0]    fixed_data
);
    function [DATA_WIDTH*HAMMING_WIDTH-1:0] build_positions;
        input integer unused_input;
        integer code_position;
        integer data_bit;
        begin
            build_positions = {(DATA_WIDTH*HAMMING_WIDTH){1'b0}};
            data_bit        = 0;
            for (code_position = 1; code_position <= DATA_WIDTH + HAMMING_WIDTH; code_position = code_position + 1)
                if ((code_position & (code_position - 1)) != 0 && data_bit < DATA_WIDTH) begin
                    build_positions[data_bit*HAMMING_WIDTH +: HAMMING_WIDTH] = code_position;
                    data_bit = data_bit + 1;
                end
        end
    endfunction
    localparam [DATA_WIDTH*HAMMING_WIDTH-1:0] POSITIONS = build_positions(0);
    localparam SYNDROME_LOW_WIDTH = HAMMING_WIDTH / 2;
    wire [(1 << SYNDROME_LOW_WIDTH)-1:0] syndrome_low_onehot;
    wire [(1 << (HAMMING_WIDTH - SYNDROME_LOW_WIDTH))-1:0] syndrome_high_onehot;
    wire [DATA_WIDTH-1:0] flip_mask;
    genvar low_value, high_value, data_bit_idx;
    generate
        for (low_value = 0; low_value < (1 << SYNDROME_LOW_WIDTH); low_value = low_value + 1) begin : g_syndrome_low
            assign syndrome_low_onehot[low_value] = (syndrome[SYNDROME_LOW_WIDTH-1:0] == low_value);
        end
        for (high_value = 0; high_value < (1 << (HAMMING_WIDTH - SYNDROME_LOW_WIDTH)); high_value = high_value + 1) begin : g_syndrome_high
            assign syndrome_high_onehot[high_value] = (syndrome[HAMMING_WIDTH-1:SYNDROME_LOW_WIDTH] == high_value);
        end
        for (data_bit_idx = 0; data_bit_idx < DATA_WIDTH; data_bit_idx = data_bit_idx + 1) begin : g_flip_bit
            assign flip_mask[data_bit_idx] = fix_enable
                & syndrome_low_onehot [POSITIONS[data_bit_idx*HAMMING_WIDTH +: SYNDROME_LOW_WIDTH]]
                & syndrome_high_onehot[POSITIONS[data_bit_idx*HAMMING_WIDTH + SYNDROME_LOW_WIDTH +: HAMMING_WIDTH - SYNDROME_LOW_WIDTH]];
        end
    endgenerate
    assign fixed_data = data ^ flip_mask;
endmodule
`default_nettype wire
`endif
