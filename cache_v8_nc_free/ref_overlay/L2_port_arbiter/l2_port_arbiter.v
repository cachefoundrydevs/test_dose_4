`ifndef L2_PORT_ARBITER_V
`define L2_PORT_ARBITER_V
`default_nettype none
module l2_port_arbiter #(
    parameter PACKET_ADDR_WIDTH = 64,
    parameter MASTER_ID_WIDTH   = 2,
    parameter ID_WIDTH          = 6,
    parameter LINE_BYTES        = 64,
    parameter SNP_ADDR_WIDTH    = 60,
    parameter SNP_ID_WIDTH      = 3,
    parameter SNP_ACTION_WIDTH  = 2,
    parameter L2_SIDE_ID_WIDTH  = 6,
    parameter BANK_SELECT_LSB   = 6,
    parameter NUM_PORTS         = 4,
    parameter REQ_PACKET_WIDTH  = PACKET_ADDR_WIDTH + 1 + MASTER_ID_WIDTH
                                + ID_WIDTH + LINE_BYTES*8 + 3,
    parameter RSP_PACKET_WIDTH  = MASTER_ID_WIDTH + ID_WIDTH
                                + LINE_BYTES*8 + 2,
    parameter SNP_PACKET_WIDTH  = SNP_ADDR_WIDTH + SNP_ID_WIDTH
                                + SNP_ACTION_WIDTH,
    parameter ANS_PACKET_WIDTH  = LINE_BYTES*8 + 1 + SNP_ID_WIDTH
) (
    input  wire                         clk,
    input  wire                         rst,
    input  wire                         cache_req_valid_b0,
    input  wire [REQ_PACKET_WIDTH-1:0]  cache_req_b0,
    input  wire                         cache_req_nc_b0,
    input  wire [LINE_BYTES-1:0]        cache_req_mask_b0,
    output wire                         cache_req_ready_b0,
    output wire                         cache_rsp_valid_b0,
    output wire [RSP_PACKET_WIDTH-1:0]  cache_rsp_data_b0,
    output wire                         cache_rsp_err_b0,
    input  wire                         cache_rsp_ready_b0,
    output wire                         cache_snp_valid_b0,
    output wire [SNP_PACKET_WIDTH-1:0]  cache_snp_data_b0,
    input  wire                         cache_snp_ready_b0,
    input  wire                         cache_ans_valid_b0,
    input  wire [ANS_PACKET_WIDTH-1:0]  cache_ans_data_b0,
    output wire                         cache_ans_ready_b0,
    input  wire                         cache_req_valid_b1,
    input  wire [REQ_PACKET_WIDTH-1:0]  cache_req_b1,
    input  wire                         cache_req_nc_b1,
    input  wire [LINE_BYTES-1:0]        cache_req_mask_b1,
    output wire                         cache_req_ready_b1,
    output wire                         cache_rsp_valid_b1,
    output wire [RSP_PACKET_WIDTH-1:0]  cache_rsp_data_b1,
    output wire                         cache_rsp_err_b1,
    input  wire                         cache_rsp_ready_b1,
    output wire                         cache_snp_valid_b1,
    output wire [SNP_PACKET_WIDTH-1:0]  cache_snp_data_b1,
    input  wire                         cache_snp_ready_b1,
    input  wire                         cache_ans_valid_b1,
    input  wire [ANS_PACKET_WIDTH-1:0]  cache_ans_data_b1,
    output wire                         cache_ans_ready_b1,
    input  wire                         cache_req_valid_b2,
    input  wire [REQ_PACKET_WIDTH-1:0]  cache_req_b2,
    input  wire                         cache_req_nc_b2,
    input  wire [LINE_BYTES-1:0]        cache_req_mask_b2,
    output wire                         cache_req_ready_b2,
    output wire                         cache_rsp_valid_b2,
    output wire [RSP_PACKET_WIDTH-1:0]  cache_rsp_data_b2,
    output wire                         cache_rsp_err_b2,
    input  wire                         cache_rsp_ready_b2,
    output wire                         cache_snp_valid_b2,
    output wire [SNP_PACKET_WIDTH-1:0]  cache_snp_data_b2,
    input  wire                         cache_snp_ready_b2,
    input  wire                         cache_ans_valid_b2,
    input  wire [ANS_PACKET_WIDTH-1:0]  cache_ans_data_b2,
    output wire                         cache_ans_ready_b2,
    input  wire                         cache_req_valid_b3,
    input  wire [REQ_PACKET_WIDTH-1:0]  cache_req_b3,
    input  wire                         cache_req_nc_b3,
    input  wire [LINE_BYTES-1:0]        cache_req_mask_b3,
    output wire                         cache_req_ready_b3,
    output wire                         cache_rsp_valid_b3,
    output wire [RSP_PACKET_WIDTH-1:0]  cache_rsp_data_b3,
    output wire                         cache_rsp_err_b3,
    input  wire                         cache_rsp_ready_b3,
    output wire                         cache_snp_valid_b3,
    output wire [SNP_PACKET_WIDTH-1:0]  cache_snp_data_b3,
    input  wire                         cache_snp_ready_b3,
    input  wire                         cache_ans_valid_b3,
    input  wire [ANS_PACKET_WIDTH-1:0]  cache_ans_data_b3,
    output wire                         cache_ans_ready_b3,
    output wire                         l2_req_valid,
    output wire [REQ_PACKET_WIDTH-1:0]  l2_req,
    output wire                         l2_req_nc,
    output wire [LINE_BYTES-1:0]        l2_req_mask,
    input  wire                         l2_req_ready,
    input  wire                         l2_rsp_valid,
    input  wire [RSP_PACKET_WIDTH-1:0]  l2_rsp_data,
    input  wire                         l2_rsp_err,
    output wire                         l2_rsp_ready,
    input  wire                         l2_snp_valid,
    input  wire [SNP_PACKET_WIDTH-1:0]  l2_snp_data,
    output wire                         l2_snp_ready,
    output wire                         l2_ans_valid,
    output wire [ANS_PACKET_WIDTH-1:0]  l2_ans_data,
    input  wire                         l2_ans_ready
);
    localparam PORT_IDX_WIDTH  = (NUM_PORTS > 1) ? $clog2(NUM_PORTS) : 1;
    localparam LINE_WIDTH      = LINE_BYTES * 8;
    localparam REQ_TRID_LSB    = LINE_WIDTH + 3;
    localparam RSP_TRID_LSB    = LINE_WIDTH + 2;
    localparam SNP_ADDR_LSB    = SNP_ID_WIDTH + SNP_ACTION_WIDTH;
    localparam SNP_BANK_LSB    = SNP_ADDR_LSB + BANK_SELECT_LSB;
    localparam TAG_COUNT       = 1 << L2_SIDE_ID_WIDTH;
    localparam ENTRY_WIDTH     = PORT_IDX_WIDTH + ID_WIDTH;
    localparam LOW_TAG_WIDTH   = L2_SIDE_ID_WIDTH / 2;
    localparam GROUP_SIZE      = 1 << LOW_TAG_WIDTH;
    localparam GROUP_COUNT     = TAG_COUNT >> LOW_TAG_WIDTH;
    localparam GROUP_IDX_WIDTH = L2_SIDE_ID_WIDTH - LOW_TAG_WIDTH;
    wire [NUM_PORTS-1:0]                  req_valid_bus;
    wire [NUM_PORTS*REQ_PACKET_WIDTH-1:0] req_packet_bus;
    wire [NUM_PORTS-1:0]                  req_nc_bus;
    wire [NUM_PORTS*LINE_BYTES-1:0]       req_mask_bus;
    wire [NUM_PORTS-1:0]                  req_ready_bus;
    wire [NUM_PORTS-1:0]                  rsp_valid_bus;
    wire [NUM_PORTS-1:0]                  rsp_ready_bus;
    wire [NUM_PORTS-1:0]                  snp_valid_bus;
    wire [NUM_PORTS-1:0]                  snp_ready_bus;
    wire [NUM_PORTS-1:0]                  ans_valid_bus;
    wire [NUM_PORTS*ANS_PACKET_WIDTH-1:0] ans_packet_bus;
    wire [NUM_PORTS-1:0]                  ans_ready_bus;
    reg  [TAG_COUNT-1:0]                  tag_busy_q;
    reg  [TAG_COUNT*ENTRY_WIDTH-1:0]      tag_entry_q;
    wire [GROUP_COUNT-1:0]                group_has_free;
    wire [GROUP_COUNT-1:0]                group_first_onehot;
    wire [TAG_COUNT-1:0]                  first_in_group;
    wire [TAG_COUNT-1:0]                  free_tag_onehot;
    reg  [GROUP_SIZE-1:0]                 free_low_onehot;
    reg  [GROUP_IDX_WIDTH-1:0]            free_group_number;
    reg  [LOW_TAG_WIDTH-1:0]              free_low_number;
    wire [L2_SIDE_ID_WIDTH-1:0]           free_tag;
    wire                                  tag_free;
    wire [ID_WIDTH-1:0]                   tag_trid_field;
    wire [TAG_COUNT-1:0]                  tag_take_onehot;
    wire [TAG_COUNT-1:0]                  tag_release_onehot;
    wire [NUM_PORTS-1:0]                  req_grant;
    wire [PORT_IDX_WIDTH-1:0]             req_grant_index;
    wire                                  req_any;
    wire                                  req_load;
    reg  [REQ_PACKET_WIDTH-1:0]           req_select_packet;
    reg                                   req_select_nc;
    reg  [LINE_BYTES-1:0]                 req_select_mask;
    wire [ID_WIDTH-1:0]                   req_select_trid;
    wire [ENTRY_WIDTH-1:0]                req_entry;
    wire [REQ_PACKET_WIDTH-1:0]           req_tagged_packet;
    reg                                   req_valid_q;
    reg  [REQ_PACKET_WIDTH-1:0]           req_packet_q;
    reg                                   req_nc_q;
    reg  [LINE_BYTES-1:0]                 req_mask_q;
    wire [L2_SIDE_ID_WIDTH-1:0]           rsp_tag;
    wire [TAG_COUNT-1:0]                  rsp_tag_onehot;
    reg  [ENTRY_WIDTH-1:0]                rsp_entry;
    wire [RSP_PACKET_WIDTH-1:0]           rsp_restored_packet;
    wire                                  rsp_taken;
    wire                                  rsp_room;
    wire                                  rsp_load;
    reg                                   rsp_valid_q;
    reg  [PORT_IDX_WIDTH-1:0]             rsp_port_q;
    reg  [RSP_PACKET_WIDTH-1:0]           rsp_packet_q;
    reg                                   rsp_err_q;
    wire [NUM_PORTS-1:0]                  rsp_port_onehot;
    wire [NUM_PORTS-1:0]                  rsp_hold_onehot;
    wire [PORT_IDX_WIDTH-1:0]             snp_port_index;
    wire [NUM_PORTS-1:0]                  snp_port_onehot;
    wire [NUM_PORTS-1:0]                  snp_gate_open;
    wire                                  snp_port_ready;
    wire                                  snp_offered;
    wire                                  snp_taken;
    reg                                   snp_shown_q;
    wire [NUM_PORTS-1:0]                  ans_grant;
    wire [PORT_IDX_WIDTH-1:0]             ans_grant_index_nc;
    wire                                  ans_any;
    wire                                  ans_load;
    reg  [ANS_PACKET_WIDTH-1:0]           ans_select_packet;
    reg                                   ans_valid_q;
    reg  [ANS_PACKET_WIDTH-1:0]           ans_packet_q;
    integer                               req_port_idx;
    integer                               ans_port_idx;
    integer                               lookup_tag_idx;
    integer                               encode_group_idx;
    integer                               encode_low_idx;
    integer                               entry_tag_idx;
    genvar                                group_gen;
    genvar                                low_gen;
    genvar                                tag_gen;
    genvar                                field_bit_gen;
    genvar                                port_gen;
    assign req_valid_bus  = {cache_req_valid_b3, cache_req_valid_b2,
                             cache_req_valid_b1, cache_req_valid_b0};
    assign req_packet_bus = {cache_req_b3, cache_req_b2,
                             cache_req_b1, cache_req_b0};
    assign req_nc_bus     = {cache_req_nc_b3, cache_req_nc_b2,
                             cache_req_nc_b1, cache_req_nc_b0};
    assign req_mask_bus   = {cache_req_mask_b3, cache_req_mask_b2,
                             cache_req_mask_b1, cache_req_mask_b0};
    assign rsp_ready_bus  = {cache_rsp_ready_b3, cache_rsp_ready_b2,
                             cache_rsp_ready_b1, cache_rsp_ready_b0};
    assign snp_ready_bus  = {cache_snp_ready_b3, cache_snp_ready_b2,
                             cache_snp_ready_b1, cache_snp_ready_b0};
    assign ans_valid_bus  = {cache_ans_valid_b3, cache_ans_valid_b2,
                             cache_ans_valid_b1, cache_ans_valid_b0};
    assign ans_packet_bus = {cache_ans_data_b3, cache_ans_data_b2,
                             cache_ans_data_b1, cache_ans_data_b0};
    assign {cache_req_ready_b3, cache_req_ready_b2,
            cache_req_ready_b1, cache_req_ready_b0} = req_ready_bus;
    assign {cache_rsp_valid_b3, cache_rsp_valid_b2,
            cache_rsp_valid_b1, cache_rsp_valid_b0} = rsp_valid_bus;
    assign {cache_snp_valid_b3, cache_snp_valid_b2,
            cache_snp_valid_b1, cache_snp_valid_b0} = snp_valid_bus;
    assign {cache_ans_ready_b3, cache_ans_ready_b2,
            cache_ans_ready_b1, cache_ans_ready_b0} = ans_ready_bus;
    assign cache_rsp_data_b0 = rsp_packet_q;
    assign cache_rsp_data_b1 = rsp_packet_q;
    assign cache_rsp_data_b2 = rsp_packet_q;
    assign cache_rsp_data_b3 = rsp_packet_q;
    assign cache_rsp_err_b0  = rsp_err_q;
    assign cache_rsp_err_b1  = rsp_err_q;
    assign cache_rsp_err_b2  = rsp_err_q;
    assign cache_rsp_err_b3  = rsp_err_q;
    assign cache_snp_data_b0 = l2_snp_data;
    assign cache_snp_data_b1 = l2_snp_data;
    assign cache_snp_data_b2 = l2_snp_data;
    assign cache_snp_data_b3 = l2_snp_data;
    generate
        for (group_gen = 0; group_gen < GROUP_COUNT; group_gen = group_gen + 1) begin : g_group
            assign group_has_free[group_gen] =
                ~(&tag_busy_q[group_gen*GROUP_SIZE +: GROUP_SIZE]);
            if (group_gen == 0) begin : g_first_group
                assign group_first_onehot[group_gen] = group_has_free[group_gen];
            end else begin : g_later_group
                assign group_first_onehot[group_gen] = group_has_free[group_gen]
                    & ~(|group_has_free[group_gen-1:0]);
            end
            for (low_gen = 0; low_gen < GROUP_SIZE; low_gen = low_gen + 1) begin : g_low
                if (low_gen == 0) begin : g_first_low
                    assign first_in_group[group_gen*GROUP_SIZE + low_gen] =
                        ~tag_busy_q[group_gen*GROUP_SIZE + low_gen];
                end else begin : g_later_low
                    assign first_in_group[group_gen*GROUP_SIZE + low_gen] =
                        ~tag_busy_q[group_gen*GROUP_SIZE + low_gen]
                        & (&tag_busy_q[group_gen*GROUP_SIZE +: low_gen]);
                end
                assign free_tag_onehot[group_gen*GROUP_SIZE + low_gen] =
                    group_first_onehot[group_gen]
                    & first_in_group[group_gen*GROUP_SIZE + low_gen];
            end
        end
    endgenerate
    always @* begin : free_encode_proc
        free_low_onehot   = {GROUP_SIZE{1'b0}};
        free_group_number = {GROUP_IDX_WIDTH{1'b0}};
        free_low_number   = {LOW_TAG_WIDTH{1'b0}};
        for (encode_group_idx = 0; encode_group_idx < GROUP_COUNT;
             encode_group_idx = encode_group_idx + 1) begin
            free_low_onehot   = free_low_onehot
                | free_tag_onehot[encode_group_idx*GROUP_SIZE +: GROUP_SIZE];
            free_group_number = free_group_number
                | ({GROUP_IDX_WIDTH{group_first_onehot[encode_group_idx]}}
                   & encode_group_idx[GROUP_IDX_WIDTH-1:0]);
        end
        for (encode_low_idx = 0; encode_low_idx < GROUP_SIZE;
             encode_low_idx = encode_low_idx + 1) begin
            free_low_number = free_low_number
                | ({LOW_TAG_WIDTH{free_low_onehot[encode_low_idx]}}
                   & encode_low_idx[LOW_TAG_WIDTH-1:0]);
        end
    end
    assign free_tag = {free_group_number, free_low_number};
    assign tag_free = |group_has_free;
    generate
        for (field_bit_gen = 0; field_bit_gen < ID_WIDTH;
             field_bit_gen = field_bit_gen + 1) begin : g_trid_field
            if (field_bit_gen < L2_SIDE_ID_WIDTH) begin : g_tag_bit
                assign tag_trid_field[field_bit_gen] = free_tag[field_bit_gen];
            end else begin : g_pad_bit
                assign tag_trid_field[field_bit_gen] = 1'b0;
            end
        end
    endgenerate
    assign tag_take_onehot    = free_tag_onehot & {TAG_COUNT{req_load}};
    assign tag_release_onehot = rsp_tag_onehot & {TAG_COUNT{rsp_load}};
    always @(posedge clk) begin : tag_busy_proc
        if (rst) begin
            tag_busy_q <= {TAG_COUNT{1'b0}};
        end else begin
            tag_busy_q <= (tag_busy_q & ~tag_release_onehot) | tag_take_onehot;
        end
    end
    always @(posedge clk) begin : tag_entry_proc
        for (entry_tag_idx = 0; entry_tag_idx < TAG_COUNT;
             entry_tag_idx = entry_tag_idx + 1) begin
            if (tag_take_onehot[entry_tag_idx]) begin
                tag_entry_q[entry_tag_idx*ENTRY_WIDTH +: ENTRY_WIDTH] <= req_entry;
            end
        end
    end
    l1d_arb_rr_flat #(
        .REQUESTERS (NUM_PORTS),
        .IDX_WIDTH  (PORT_IDX_WIDTH)
    ) u_req_round_robin (
        .clk          (clk),
        .rst          (rst),
        .request_bits (req_valid_bus),
        .grant_taken  (req_load),
        .grant_onehot (req_grant),
        .grant_index  (req_grant_index),
        .any_request  (req_any)
    );
    always @* begin : req_select_proc
        req_select_packet = {REQ_PACKET_WIDTH{1'b0}};
        req_select_nc     = 1'b0;
        req_select_mask   = {LINE_BYTES{1'b0}};
        for (req_port_idx = 0; req_port_idx < NUM_PORTS;
             req_port_idx = req_port_idx + 1) begin
            req_select_packet = req_select_packet
                | ({REQ_PACKET_WIDTH{req_grant[req_port_idx]}}
                   & req_packet_bus[req_port_idx*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]);
            req_select_nc     = req_select_nc
                | (req_grant[req_port_idx] & req_nc_bus[req_port_idx]);
            req_select_mask   = req_select_mask
                | ({LINE_BYTES{req_grant[req_port_idx]}}
                   & req_mask_bus[req_port_idx*LINE_BYTES +: LINE_BYTES]);
        end
    end
    assign req_select_trid   = req_select_packet[REQ_TRID_LSB +: ID_WIDTH];
    assign req_entry         = {req_grant_index, req_select_trid};
    assign req_tagged_packet = {req_select_packet[REQ_PACKET_WIDTH-1:REQ_TRID_LSB+ID_WIDTH],
                                tag_trid_field,
                                req_select_packet[REQ_TRID_LSB-1:0]};
    assign req_load      = req_any & (~req_valid_q | l2_req_ready) & tag_free;
    assign req_ready_bus = req_grant & {NUM_PORTS{req_load}};
    always @(posedge clk) begin : req_control_proc
        if (rst) begin
            req_valid_q <= 1'b0;
        end else if (req_load) begin
            req_valid_q <= 1'b1;
        end else if (l2_req_ready) begin
            req_valid_q <= 1'b0;
        end
    end
    always @(posedge clk) begin : req_payload_proc
        if (req_load) begin
            req_packet_q <= req_tagged_packet;
            req_nc_q     <= req_select_nc;
            req_mask_q   <= req_select_mask;
        end
    end
    assign l2_req_valid = req_valid_q;
    assign l2_req       = req_packet_q;
    assign l2_req_nc    = req_nc_q;
    assign l2_req_mask  = req_mask_q;
    assign rsp_tag = l2_rsp_data[RSP_TRID_LSB +: L2_SIDE_ID_WIDTH];
    generate
        for (tag_gen = 0; tag_gen < TAG_COUNT; tag_gen = tag_gen + 1) begin : g_rsp_decode
            assign rsp_tag_onehot[tag_gen] = (rsp_tag == tag_gen);
        end
    endgenerate
    always @* begin : rsp_lookup_proc
        rsp_entry = {ENTRY_WIDTH{1'b0}};
        for (lookup_tag_idx = 0; lookup_tag_idx < TAG_COUNT;
             lookup_tag_idx = lookup_tag_idx + 1) begin
            rsp_entry = rsp_entry
                | ({ENTRY_WIDTH{rsp_tag_onehot[lookup_tag_idx]}}
                   & tag_entry_q[lookup_tag_idx*ENTRY_WIDTH +: ENTRY_WIDTH]);
        end
    end
    assign rsp_restored_packet = {l2_rsp_data[RSP_PACKET_WIDTH-1:RSP_TRID_LSB+ID_WIDTH],
                                  rsp_entry[ID_WIDTH-1:0],
                                  l2_rsp_data[RSP_TRID_LSB-1:0]};
    assign rsp_taken    = |(rsp_valid_bus & rsp_ready_bus);
    assign rsp_room     = ~rsp_valid_q | rsp_taken;
    assign rsp_load     = l2_rsp_valid & rsp_room;
    assign l2_rsp_ready = rsp_room;
    always @(posedge clk) begin : rsp_control_proc
        if (rst) begin
            rsp_valid_q <= 1'b0;
        end else if (rsp_load) begin
            rsp_valid_q <= 1'b1;
        end else if (rsp_taken) begin
            rsp_valid_q <= 1'b0;
        end
    end
    always @(posedge clk) begin : rsp_payload_proc
        if (rsp_load) begin
            rsp_port_q   <= rsp_entry[ENTRY_WIDTH-1:ID_WIDTH];
            rsp_packet_q <= rsp_restored_packet;
            rsp_err_q    <= l2_rsp_err;
        end
    end
    generate
        for (port_gen = 0; port_gen < NUM_PORTS; port_gen = port_gen + 1) begin : g_port
            assign rsp_port_onehot[port_gen] = (rsp_port_q == port_gen);
            assign snp_port_onehot[port_gen] = (snp_port_index == port_gen);
        end
    endgenerate
    assign rsp_hold_onehot = rsp_port_onehot & {NUM_PORTS{rsp_valid_q}};
    assign rsp_valid_bus   = rsp_hold_onehot;
    assign snp_port_index = l2_snp_data[SNP_BANK_LSB +: PORT_IDX_WIDTH];
    assign snp_gate_open  = ~rsp_hold_onehot | {NUM_PORTS{snp_shown_q}};
    assign snp_valid_bus  = snp_port_onehot & snp_gate_open
                          & {NUM_PORTS{l2_snp_valid}};
    assign snp_port_ready = |(snp_port_onehot & snp_gate_open & snp_ready_bus);
    assign l2_snp_ready   = snp_port_ready;
    assign snp_offered    = |snp_valid_bus;
    assign snp_taken      = l2_snp_valid & snp_port_ready;
    always @(posedge clk) begin : snp_shown_proc
        if (rst) begin
            snp_shown_q <= 1'b0;
        end else begin
            snp_shown_q <= snp_offered & ~snp_taken;
        end
    end
    l1d_arb_rr_flat #(
        .REQUESTERS (NUM_PORTS),
        .IDX_WIDTH  (PORT_IDX_WIDTH)
    ) u_ans_round_robin (
        .clk          (clk),
        .rst          (rst),
        .request_bits (ans_valid_bus),
        .grant_taken  (ans_load),
        .grant_onehot (ans_grant),
        .grant_index  (ans_grant_index_nc),
        .any_request  (ans_any)
    );
    always @* begin : ans_select_proc
        ans_select_packet = {ANS_PACKET_WIDTH{1'b0}};
        for (ans_port_idx = 0; ans_port_idx < NUM_PORTS;
             ans_port_idx = ans_port_idx + 1) begin
            ans_select_packet = ans_select_packet
                | ({ANS_PACKET_WIDTH{ans_grant[ans_port_idx]}}
                   & ans_packet_bus[ans_port_idx*ANS_PACKET_WIDTH +: ANS_PACKET_WIDTH]);
        end
    end
    assign ans_load      = ans_any & (~ans_valid_q | l2_ans_ready);
    assign ans_ready_bus = ans_grant & {NUM_PORTS{ans_load}};
    always @(posedge clk) begin : ans_control_proc
        if (rst) begin
            ans_valid_q <= 1'b0;
        end else if (ans_load) begin
            ans_valid_q <= 1'b1;
        end else if (l2_ans_ready) begin
            ans_valid_q <= 1'b0;
        end
    end
    always @(posedge clk) begin : ans_payload_proc
        if (ans_load) begin
            ans_packet_q <= ans_select_packet;
        end
    end
    assign l2_ans_valid = ans_valid_q;
    assign l2_ans_data  = ans_packet_q;
endmodule
`default_nettype wire
`endif
