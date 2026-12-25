`ifndef L1D_BANK_S3_V
`define L1D_BANK_S3_V
`default_nettype none
`include "l1d_defines.vh"
module l1d_bank_s3 #(
    `L1D_PARAMS,
    parameter BANK_ID = 0
) (
    clk, rst,
    s3_amo_valid, s3_old_line, s3_amo_byte_en, s3_amo_rotate_onehot, s3_amo_new_word, s2_store_or_refill_line, encoded_line, encoded_line_check,
    s2_rsp_valid, s2_rsp_packet, s2_seat,
    mshr_rsp_valid, mshr_rsp_packet, mshr_rsp_seat, mshr_rsp_port_onehot, mshr_rsp_taken,
    miss_rsp_push_ok, lsu_response_fifo_free_0, lsu_response_fifo_free_1, lsu_response_fifo_free_2, lsu_response_fifo_free_3,
    lsu_response_valid, lsu_response_packet, own_response_push_port, done_valid, done_seat,
    mshr_rd_valid, mshr_rd_ready, mshr_rd_line_addr, mshr_rd_entry_id, mshr_rd_unique,
    vc_wr_valid, vc_wr_ready, vc_wr_line_addr, vc_wr_slot_id, vc_wr_data, vc_wr_keep, vc_wr_dirty,
    axi_read_req_valid, axi_read_req_ready, axi_read_req_addr, axi_read_req_burst_len,
    axi_read_req_sub_id, axi_read_req_unique,
    axi_write_req_valid, axi_write_req_ready, axi_write_req_addr, axi_write_req_burst_len, axi_write_req_size,
    axi_write_req_sub_id, axi_write_req_data, axi_write_req_keep, axi_write_req_dirty
);
    `include "l1d_encodings.vh"
    `include "l1d_fields.vh"
    localparam [7:0]          LINE_BURST_LEN  = AXI_BURST_LEN;
    localparam [2:0]          FULL_BEAT_SIZE = AXI_BURST_SIZE[2:0];
    localparam LINE_CHECK_WIDTH   = GRANULES * (DATA_HAMMING_WIDTH + 1);
    localparam [OFFSET_WIDTH-1:0] ZERO_LINE_OFFSET   = {OFFSET_WIDTH{1'b0}};
    input  wire                        clk;
    input  wire                        rst;
    input  wire [LINE_WIDTH-1:0]           s3_old_line;
    input  wire [LINE_BYTES-1:0]       s3_amo_byte_en;
    input  wire [WRITE_DATA_WIDTH/8-1:0]   s3_amo_rotate_onehot;
    input  wire [WRITE_DATA_WIDTH-1:0] s3_amo_new_word;
    input  wire                        s3_amo_valid;
    input  wire [LINE_WIDTH-1:0]       s2_store_or_refill_line;
    output reg  [LINE_WIDTH-1:0]       encoded_line;
    output wire [LINE_CHECK_WIDTH-1:0] encoded_line_check;
    input  wire                        s2_rsp_valid;
    input  wire [RSP_WIDTH-1:0]           s2_rsp_packet;
    input  wire [SEAT_IDX_WIDTH-1:0]           s2_seat;
    input  wire                        mshr_rsp_valid;
    input  wire [RSP_WIDTH-1:0]           mshr_rsp_packet;
    input  wire [SEAT_IDX_WIDTH-1:0]           mshr_rsp_seat;
    input  wire [LSU_PORTS-1:0]        mshr_rsp_port_onehot;
    output wire                        mshr_rsp_taken;
    input  wire                        miss_rsp_push_ok;
    input  wire [RSP_FREE_CNT_WIDTH-1:0]           lsu_response_fifo_free_0;
    input  wire [RSP_FREE_CNT_WIDTH-1:0]           lsu_response_fifo_free_1;
    input  wire [RSP_FREE_CNT_WIDTH-1:0]           lsu_response_fifo_free_2;
    input  wire [RSP_FREE_CNT_WIDTH-1:0]           lsu_response_fifo_free_3;
    wire [4*RSP_FREE_CNT_WIDTH-1:0] rsp_fifo_free_all = {lsu_response_fifo_free_3, lsu_response_fifo_free_2, lsu_response_fifo_free_1, lsu_response_fifo_free_0};
    output wire                        lsu_response_valid;
    output wire [RSP_WIDTH-1:0]           lsu_response_packet;
    output wire [LSU_PORTS-1:0]        own_response_push_port;
    output reg                         done_valid;
    output reg  [SEAT_IDX_WIDTH-1:0]           done_seat;
    input  wire                        mshr_rd_valid;
    output wire                        mshr_rd_ready;
    input  wire [LINE_ADDR_WIDTH-1:0]      mshr_rd_line_addr;
    input  wire [MSHR_ID_WIDTH-1:0]        mshr_rd_entry_id;
    input  wire                        mshr_rd_unique;
    input  wire                        vc_wr_valid;
    output wire                        vc_wr_ready;
    input  wire [LINE_ADDR_WIDTH-1:0]      vc_wr_line_addr;
    input  wire [VC_ID_WIDTH-1:0]          vc_wr_slot_id;
    input  wire [LINE_WIDTH-1:0]           vc_wr_data;
    input  wire                        vc_wr_keep;
    input  wire                        vc_wr_dirty;
    output wire                        axi_read_req_valid;
    input  wire                        axi_read_req_ready;
    output wire [AXI_ADDR_WIDTH-1:0]       axi_read_req_addr;
    output wire [7:0]                  axi_read_req_burst_len;
    output wire [AXI_SUB_ID_WIDTH-1:0]      axi_read_req_sub_id;
    output wire                        axi_read_req_unique;
    output wire                        axi_write_req_valid;
    input  wire                        axi_write_req_ready;
    output wire [AXI_ADDR_WIDTH-1:0]       axi_write_req_addr;
    output wire [7:0]                  axi_write_req_burst_len;
    output wire [2:0]                  axi_write_req_size;
    output wire [AXI_SUB_ID_WIDTH-1:0]      axi_write_req_sub_id;
    output wire [LINE_WIDTH-1:0]           axi_write_req_data;
    output wire                        axi_write_req_keep;
    output wire                        axi_write_req_dirty;
    localparam WORD_BYTES        = WRITE_DATA_WIDTH / 8;
    reg  [WRITE_DATA_WIDTH-1:0]   word_rotated;
    integer rotate_byte_idx;
    integer start_byte_idx;
    always @* begin : amo_rotate_proc
        word_rotated = {WRITE_DATA_WIDTH{1'b0}};
        for (rotate_byte_idx = 0; rotate_byte_idx < WORD_BYTES; rotate_byte_idx = rotate_byte_idx + 1)
            for (start_byte_idx = 0; start_byte_idx < WORD_BYTES; start_byte_idx = start_byte_idx + 1)
                word_rotated[rotate_byte_idx*8 +: 8] = word_rotated[rotate_byte_idx*8 +: 8]
                    | ({8{s3_amo_rotate_onehot[start_byte_idx]}} & s3_amo_new_word[((rotate_byte_idx + WORD_BYTES - start_byte_idx) % WORD_BYTES)*8 +: 8]);
    end
    integer merge_byte_idx;
    always @* begin : amo_merge_proc
        for (merge_byte_idx = 0; merge_byte_idx < LINE_BYTES; merge_byte_idx = merge_byte_idx + 1)
            encoded_line[merge_byte_idx*8 +: 8] =
                ({8{s3_amo_valid &&  s3_amo_byte_en[merge_byte_idx]}} & word_rotated[(merge_byte_idx % WORD_BYTES)*8 +: 8]) |
                ({8{s3_amo_valid && !s3_amo_byte_en[merge_byte_idx]}} & s3_old_line[merge_byte_idx*8 +: 8]) |
                ({8{!s3_amo_valid}}                                   & s2_store_or_refill_line[merge_byte_idx*8 +: 8]);
    end
    generate
        if (HAS_ECC != 0) begin : g_line_ecc
            genvar check_granule_idx;
            for (check_granule_idx = 0; check_granule_idx < GRANULES; check_granule_idx = check_granule_idx + 1) begin : g_check_granule
                l1d_ecc_enc #(.DATA_WIDTH(GRANULE_DATA_WIDTH), .HAMMING_WIDTH(DATA_HAMMING_WIDTH)) u_line_ecc_enc (
                    .data       (encoded_line[check_granule_idx*GRANULE_DATA_WIDTH +: GRANULE_DATA_WIDTH]),
                    .check_bits (encoded_line_check[check_granule_idx*(DATA_HAMMING_WIDTH+1) +: DATA_HAMMING_WIDTH+1])
                );
            end
        end else begin : g_no_line_ecc
            assign encoded_line_check = {LINE_CHECK_WIDTH{1'b0}};
        end
    endgenerate
    wire s2_rsp_push = s2_rsp_valid;
    wire mshr_rsp_take = !s2_rsp_push && mshr_rsp_valid && miss_rsp_push_ok;
    wire miss_rsp_push = mshr_rsp_take;
    assign mshr_rsp_taken = mshr_rsp_take;
    assign lsu_response_valid  = s2_rsp_push || miss_rsp_push;
    assign lsu_response_packet = s2_rsp_push ? s2_rsp_packet : mshr_rsp_packet;
    reg [LSU_PORTS-1:0] s2_push_port_onehot;
    reg [LSU_PORTS-1:0] miss_push_port_onehot;
    integer             push_port_idx;
    always @* begin
        for (push_port_idx = 0; push_port_idx < LSU_PORTS; push_port_idx = push_port_idx + 1) begin
            s2_push_port_onehot[push_port_idx]   = s2_rsp_push && (s2_rsp_packet[RSP_PORT_LSB +: PORT_IDX_WIDTH] == push_port_idx[PORT_IDX_WIDTH-1:0]);
            miss_push_port_onehot[push_port_idx] = !s2_rsp_push && mshr_rsp_valid && mshr_rsp_port_onehot[push_port_idx];
        end
    end
    assign own_response_push_port = s2_push_port_onehot | (miss_push_port_onehot & {LSU_PORTS{miss_rsp_push_ok}});
    always @* begin
        done_valid = lsu_response_valid;
        done_seat  = s2_rsp_push ? s2_seat : mshr_rsp_seat;
    end
    wire [ADDR_WIDTH-1:0] mshr_rd_addr = {mshr_rd_line_addr, ZERO_LINE_OFFSET};
    assign axi_read_req_valid   = mshr_rd_valid;
    assign mshr_rd_ready = axi_read_req_ready && mshr_rd_valid;
    assign axi_read_req_addr    = mshr_rd_addr;
    assign axi_read_req_burst_len     = mshr_rd_valid ? LINE_BURST_LEN : 8'd0;
    assign axi_read_req_sub_id     = mshr_rd_valid ? mshr_rd_entry_id : {AXI_SUB_ID_WIDTH{1'b0}};
    assign axi_read_req_unique  = mshr_rd_valid && mshr_rd_unique;
    wire [ADDR_WIDTH-1:0] vc_wr_addr = {vc_wr_line_addr, ZERO_LINE_OFFSET};
    assign axi_write_req_valid    = vc_wr_valid;
    assign vc_wr_ready = axi_write_req_ready && vc_wr_valid;
    assign axi_write_req_addr     = vc_wr_addr;
    assign axi_write_req_burst_len      = vc_wr_valid ? LINE_BURST_LEN : 8'd0;
    assign axi_write_req_size     = FULL_BEAT_SIZE;
    assign axi_write_req_sub_id      = vc_wr_valid ? vc_wr_slot_id : {AXI_SUB_ID_WIDTH{1'b0}};
    assign axi_write_req_data     = vc_wr_data;
    assign axi_write_req_keep     = vc_wr_keep;
    assign axi_write_req_dirty    = vc_wr_dirty;
endmodule
`default_nettype wire
`endif
