`define L1D_CHECK_M7
`default_nettype none
`include "l1d_defines.vh"
module l1d_mshr #(`L1D_PARAMS) (
    clk, rst,
    lookup_line_addr_next, lookup_line_addr, lookup_hit, lookup_entry_id, lookup_entry_has_data,
    allocate_valid, allocate_line_addr, allocate_is_swap, allocate_swap_line_data, allocate_swap_dirty, allocate_swap_shared, allocate_swap_vc_slot,
    allocate_unique_read, allocate_seat, allocate_is_write, allocate_no_response, allocate_is_prefetch, allocate_access_size, allocate_master_id, allocate_rob_index, allocate_port, allocate_byte_offset, allocate_store_rot, can_allocate, allocate_entry_id, prefetch_can_allocate,
    l2_read_request_valid, l2_read_request_ready, l2_read_request_line_addr, l2_read_request_entry_id, l2_read_request_unique,
    l2_fill_valid, l2_fill_entry_id, l2_fill_line_data, l2_fill_error, l2_fill_shared, l2_fill_dirty,
    port_room_next, response_valid, response_packet, response_seat, response_port_onehot, response_taken,
    refill_token_valid, refill_token_entry_id, refill_token_line_addr, refill_token_granted,
    s1_install_entry_id, s1_install_state, s1_install_is_swap, s1_install_vc_slot, s1_install_is_prefetch,
    s2_install_entry_id, s2_install_entry_onehot, s2_install_line_data,
    s1_token_held_valid, s1_token_held_entry_id, s2_install_done_valid, s2_install_done_entry_id,
    any_entry_busy, entry_freed_pulses, read_failed_valid, read_failed_seat
);
    `include "l1d_encodings.vh"
    `include "l1d_fields.vh"
    localparam ENTRIES = MSHR_ENTRIES;
    input  wire                        clk;
    input  wire                        rst;
    input  wire [LINE_ADDR_WIDTH-1:0]      lookup_line_addr_next;
    input  wire [LINE_ADDR_WIDTH-1:0]      lookup_line_addr;
    output wire                        lookup_hit;
    output wire [MSHR_ID_WIDTH-1:0]        lookup_entry_id;
    output wire                        lookup_entry_has_data;
    input  wire                        allocate_valid;
    input  wire [LINE_ADDR_WIDTH-1:0]      allocate_line_addr;
    input  wire                        allocate_is_swap;
    input  wire [LINE_WIDTH-1:0]           allocate_swap_line_data;
    input  wire                        allocate_swap_dirty;
    input  wire                        allocate_swap_shared;
    input  wire [VC_ID_WIDTH-1:0]          allocate_swap_vc_slot;
    input  wire                        allocate_unique_read;
    input  wire [SEAT_IDX_WIDTH-1:0]           allocate_seat;
    input  wire                        allocate_is_write;
    input  wire                        allocate_no_response;
    input  wire                        allocate_is_prefetch;
    input  wire [ACCESS_SIZE_WIDTH-1:0]    allocate_access_size;
    input  wire [MASTER_ID_WIDTH-1:0]   allocate_master_id;
    input  wire [ROB_IDX_WIDTH-1:0]         allocate_rob_index;
    input  wire [PORT_IDX_WIDTH-1:0]           allocate_port;
    input  wire [OFFSET_WIDTH-1:0]         allocate_byte_offset;
    input  wire [WRITE_DATA_WIDTH-1:0] allocate_store_rot;
    output wire                        can_allocate;
    output wire [MSHR_ID_WIDTH-1:0]        allocate_entry_id;
    output wire                        prefetch_can_allocate;
    output wire                        l2_read_request_valid;
    input  wire                        l2_read_request_ready;
    output wire [LINE_ADDR_WIDTH-1:0]      l2_read_request_line_addr;
    output wire [MSHR_ID_WIDTH-1:0]        l2_read_request_entry_id;
    output wire                        l2_read_request_unique;
    input  wire                        l2_fill_valid;
    input  wire [MSHR_ID_WIDTH-1:0]        l2_fill_entry_id;
    input  wire [LINE_WIDTH-1:0]           l2_fill_line_data;
    input  wire                        l2_fill_error;
    input  wire                        l2_fill_shared;
    input  wire                        l2_fill_dirty;
    input  wire [LSU_PORTS-1:0]        port_room_next;
    output wire                        response_valid;
    output wire [RSP_WIDTH-1:0]           response_packet;
    output wire [SEAT_IDX_WIDTH-1:0]           response_seat;
    output reg  [LSU_PORTS-1:0]        response_port_onehot;
    input  wire                        response_taken;
    output wire                        refill_token_valid;
    output wire [MSHR_ID_WIDTH-1:0]        refill_token_entry_id;
    output wire [LINE_ADDR_WIDTH-1:0]      refill_token_line_addr;
    input  wire                        refill_token_granted;
    input  wire [MSHR_ID_WIDTH-1:0]        s1_install_entry_id;
    output wire [1:0]                  s1_install_state;
    output wire                        s1_install_is_swap;
    output wire [VC_ID_WIDTH-1:0]          s1_install_vc_slot;
    output wire                        s1_install_is_prefetch;
    input  wire [MSHR_ID_WIDTH-1:0]        s2_install_entry_id;
    input  wire [GRANULES*ENTRIES-1:0]       s2_install_entry_onehot;
    output wire [LINE_WIDTH-1:0]           s2_install_line_data;
    input  wire                        s1_token_held_valid;
    input  wire [MSHR_ID_WIDTH-1:0]        s1_token_held_entry_id;
    input  wire                        s2_install_done_valid;
    input  wire [MSHR_ID_WIDTH-1:0]        s2_install_done_entry_id;
    output wire                        any_entry_busy;
    output wire [ENTRIES-1:0]                entry_freed_pulses;
    output wire                        read_failed_valid;
    output reg  [SEAT_IDX_WIDTH-1:0]       read_failed_seat;
    wire [ENTRIES-1:0]               entry_busy, entry_read_addr_req, entry_rsp_req, entry_token_req, entry_is_swap, entry_unique_read, entry_has_data;
    wire [ENTRIES-1:0]               entry_is_prefetch;
    wire [ENTRIES-1:0]               entry_busy_prefetch;
    wire [2*ENTRIES-1:0]             entry_install_state;
    wire [ENTRIES*LINE_ADDR_WIDTH-1:0]   entry_line_addr;
    wire [ENTRIES*RSP_WIDTH-1:0]        entry_rsp_packet;
    wire [ENTRIES*SEAT_IDX_WIDTH-1:0]        entry_rsp_seat;
    wire [ENTRIES*LINE_WIDTH-1:0]        entry_line_data;
    wire [ENTRIES*VC_ID_WIDTH-1:0]       entry_swap_vc_slot;
    reg  [ENTRIES-1:0] lookup_match_q;
    reg                lookup_hit_q;
    reg                can_allocate_q;
    wire [ENTRIES-1:0] lookup_match;
    wire [ENTRIES-1:0] lookup_match_kept;
    assign lookup_match = lookup_match_q;
    assign lookup_hit   = lookup_hit_q;
    l1d_pri_enc #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_lookup_pri_enc (
        .request_bits (lookup_match), .lowest_set_index (lookup_entry_id), .any_set ()
    );
    l1d_pri_enc #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_free_pri_enc (
        .request_bits (~entry_busy), .lowest_set_index (allocate_entry_id), .any_set ()
    );
    assign can_allocate = can_allocate_q;
    reg [ENTRIES-1:0] free_entry_onehot;
    reg         busy_below;
    integer     free_entry_idx;
    always @* begin
        busy_below = 1'b1;
        for (free_entry_idx = 0; free_entry_idx < ENTRIES; free_entry_idx = free_entry_idx + 1) begin
            free_entry_onehot[free_entry_idx]  = ~entry_busy[free_entry_idx] & busy_below;
            busy_below = busy_below & entry_busy[free_entry_idx];
        end
    end
    wire [ENTRIES-1:0]         read_addr_gnt_onehot, token_gnt_onehot;
    wire [MSHR_ID_WIDTH-1:0] read_addr_gnt_idx, token_gnt_idx;
    l1d_arb_rr #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_read_addr_arbiter (
        .clk(clk), .rst(rst), .request_bits(entry_read_addr_req), .grant_taken(l2_read_request_ready), .grant_onehot(read_addr_gnt_onehot), .grant_index(read_addr_gnt_idx), .any_request(l2_read_request_valid)
    );
    l1d_arb_rr #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_token_arbiter (
        .clk(clk), .rst(rst), .request_bits(entry_token_req), .grant_taken(refill_token_granted), .grant_onehot(token_gnt_onehot), .grant_index(token_gnt_idx), .any_request(refill_token_valid)
    );
    wire [ENTRIES-1:0] entry_read_addr_req_control, entry_token_req_control;
    wire [ENTRIES-1:0] read_addr_control_gnt_onehot, token_control_gnt_onehot;
    l1d_arb_rr #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_read_addr_arbiter_control (
        .clk(clk), .rst(rst), .request_bits(entry_read_addr_req_control), .grant_taken(l2_read_request_ready), .grant_onehot(read_addr_control_gnt_onehot), .grant_index(), .any_request()
    );
    l1d_arb_rr #(.REQUESTERS(ENTRIES), .IDX_WIDTH(MSHR_ID_WIDTH)) u_token_arbiter_control (
        .clk(clk), .rst(rst), .request_bits(entry_token_req_control), .grant_taken(refill_token_granted), .grant_onehot(token_control_gnt_onehot), .grant_index(), .any_request()
    );
    reg [ENTRIES-1:0] read_addr_round_mask;
    wire [ENTRIES-1:0] read_addr_round_mask_next, read_addr_masked_req, read_addr_masked_gnt, read_addr_unmasked_gnt;
    wire [ENTRIES-1:0] read_addr_masked_sel, read_addr_unmasked_sel;
    wire read_addr_use_masked = |read_addr_masked_req;
    genvar read_addr_entry_idx;
    generate
        for (read_addr_entry_idx = 0; read_addr_entry_idx < ENTRIES; read_addr_entry_idx = read_addr_entry_idx + 1) begin : g_read_addr_round
            if (read_addr_entry_idx == 0) begin : g_first_entry
                assign read_addr_round_mask_next[read_addr_entry_idx] = 1'b0;
                assign read_addr_masked_gnt[read_addr_entry_idx] = read_addr_masked_req[read_addr_entry_idx];
                assign read_addr_unmasked_gnt[read_addr_entry_idx] = entry_read_addr_req[read_addr_entry_idx];
            end else begin : g_later_entry
                assign read_addr_round_mask_next[read_addr_entry_idx] = |read_addr_gnt_onehot[read_addr_entry_idx-1:0];
                assign read_addr_masked_gnt[read_addr_entry_idx] = read_addr_masked_req[read_addr_entry_idx] & ~|read_addr_masked_req[read_addr_entry_idx-1:0];
                assign read_addr_unmasked_gnt[read_addr_entry_idx] = entry_read_addr_req[read_addr_entry_idx] & ~|entry_read_addr_req[read_addr_entry_idx-1:0];
            end
        end
    endgenerate
    always @(posedge clk) begin
        if (rst) read_addr_round_mask <= {ENTRIES{1'b0}};
        else if (l2_read_request_ready && l2_read_request_valid) read_addr_round_mask <= read_addr_round_mask_next;
    end
    assign read_addr_masked_req = entry_read_addr_req & read_addr_round_mask;
    assign read_addr_masked_sel = {read_addr_masked_gnt[ENTRIES-1:1], ~|read_addr_masked_gnt[ENTRIES-1:1]};
    assign read_addr_unmasked_sel = {read_addr_unmasked_gnt[ENTRIES-1:1], ~|read_addr_unmasked_gnt[ENTRIES-1:1]};
    wire [ENTRIES-1:0] entry_rsp_enter;
    reg  [ENTRIES-1:0] rsp_sel_q;
    reg                rsp_valid_q;
    reg  [ENTRIES-1:0] rsp_after_last_q;
    reg  [ENTRIES-1:0] rsp_after_shown;
    reg  [ENTRIES-1:0] rsp_req_if_taken;
    reg  [ENTRIES-1:0] rsp_req_if_kept;
    reg  [ENTRIES-1:0] rsp_sel_if_taken;
    reg  [ENTRIES-1:0] rsp_sel_if_kept;
    reg                rsp_above_taken;
    reg                rsp_above_kept;
    reg                rsp_any_taken;
    reg                rsp_any_kept;
    integer            rsp_entry_idx;
    reg  [ENTRIES-1:0] rsp_port_room;
    integer            room_entry_idx;
    always @* begin : response_port_room_proc
        for (room_entry_idx = 0; room_entry_idx < ENTRIES; room_entry_idx = room_entry_idx + 1)
            rsp_port_room[room_entry_idx] = port_room_next[entry_rsp_packet[room_entry_idx*RSP_WIDTH + RSP_PORT_LSB +: PORT_IDX_WIDTH]];
    end
    always @* begin : response_grant_next_proc
        rsp_req_if_taken = ((entry_rsp_req & ~rsp_sel_q) | entry_rsp_enter) & rsp_port_room;
        rsp_req_if_kept  = (entry_rsp_req | entry_rsp_enter) & rsp_port_room;
        rsp_after_shown[0] = 1'b0;
        for (rsp_entry_idx = 1; rsp_entry_idx < ENTRIES; rsp_entry_idx = rsp_entry_idx + 1)
            rsp_after_shown[rsp_entry_idx] = rsp_after_shown[rsp_entry_idx-1] | rsp_sel_q[rsp_entry_idx-1];
        rsp_above_taken = 1'b0;
        rsp_above_kept  = 1'b0;
        rsp_any_taken   = 1'b0;
        rsp_any_kept    = 1'b0;
        for (rsp_entry_idx = 0; rsp_entry_idx < ENTRIES; rsp_entry_idx = rsp_entry_idx + 1) begin
            rsp_sel_if_taken[rsp_entry_idx] = (|(rsp_req_if_taken & rsp_after_shown))
                ? (rsp_req_if_taken[rsp_entry_idx] && rsp_after_shown[rsp_entry_idx] && !rsp_above_taken)
                : (rsp_req_if_taken[rsp_entry_idx] && !rsp_any_taken);
            rsp_sel_if_kept[rsp_entry_idx] = (|(rsp_req_if_kept & rsp_after_last_q))
                ? (rsp_req_if_kept[rsp_entry_idx] && rsp_after_last_q[rsp_entry_idx] && !rsp_above_kept)
                : (rsp_req_if_kept[rsp_entry_idx] && !rsp_any_kept);
            rsp_above_taken = rsp_above_taken || (rsp_req_if_taken[rsp_entry_idx] && rsp_after_shown[rsp_entry_idx]);
            rsp_above_kept  = rsp_above_kept  || (rsp_req_if_kept[rsp_entry_idx] && rsp_after_last_q[rsp_entry_idx]);
            rsp_any_taken   = rsp_any_taken || rsp_req_if_taken[rsp_entry_idx];
            rsp_any_kept    = rsp_any_kept  || rsp_req_if_kept[rsp_entry_idx];
        end
        rsp_sel_if_taken[0] = ~|rsp_sel_if_taken[ENTRIES-1:1];
        rsp_sel_if_kept[0]  = ~|rsp_sel_if_kept[ENTRIES-1:1];
    end
    always @(posedge clk) begin : response_grant_proc
        if (rst) begin
            rsp_sel_q        <= {{(ENTRIES-1){1'b0}}, 1'b1};
            rsp_valid_q      <= 1'b0;
            rsp_after_last_q <= {ENTRIES{1'b0}};
        end else begin
            rsp_sel_q   <= response_taken ? rsp_sel_if_taken : rsp_sel_if_kept;
            rsp_valid_q <= response_taken ? rsp_any_taken    : rsp_any_kept;
            if (response_taken) rsp_after_last_q <= rsp_after_shown;
        end
    end
    assign response_valid = rsp_valid_q;
    integer rsp_port_entry_idx;
    integer rsp_port_idx;
    always @* begin : response_port_proc
        response_port_onehot = {LSU_PORTS{1'b0}};
        for (rsp_port_entry_idx = 0; rsp_port_entry_idx < ENTRIES; rsp_port_entry_idx = rsp_port_entry_idx + 1)
            for (rsp_port_idx = 0; rsp_port_idx < LSU_PORTS; rsp_port_idx = rsp_port_idx + 1)
                response_port_onehot[rsp_port_idx] = response_port_onehot[rsp_port_idx] | (rsp_sel_q[rsp_port_entry_idx] &&
                    (entry_rsp_packet[rsp_port_entry_idx*RSP_WIDTH + RSP_PORT_LSB +: PORT_IDX_WIDTH] == rsp_port_idx[PORT_IDX_WIDTH-1:0]));
    end
    reg [ENTRIES-1:0] token_round_mask;
    wire [ENTRIES-1:0] token_round_mask_next, token_masked_req, token_masked_gnt, token_unmasked_gnt;
    wire [ENTRIES-1:0] token_masked_sel, token_unmasked_sel;
    wire token_use_masked = |token_masked_req;
    genvar token_entry_idx;
    generate
        for (token_entry_idx = 0; token_entry_idx < ENTRIES; token_entry_idx = token_entry_idx + 1) begin : g_token_round
            if (token_entry_idx == 0) begin : g_first_entry
                assign token_round_mask_next[token_entry_idx] = 1'b0;
                assign token_masked_gnt[token_entry_idx] = token_masked_req[token_entry_idx];
                assign token_unmasked_gnt[token_entry_idx] = entry_token_req[token_entry_idx];
            end else begin : g_later_entry
                assign token_round_mask_next[token_entry_idx] = |token_gnt_onehot[token_entry_idx-1:0];
                assign token_masked_gnt[token_entry_idx] = token_masked_req[token_entry_idx] & ~|token_masked_req[token_entry_idx-1:0];
                assign token_unmasked_gnt[token_entry_idx] = entry_token_req[token_entry_idx] & ~|entry_token_req[token_entry_idx-1:0];
            end
        end
    endgenerate
    always @(posedge clk) begin
        if (rst) token_round_mask <= {ENTRIES{1'b0}};
        else if (refill_token_granted && refill_token_valid) token_round_mask <= token_round_mask_next;
    end
    assign token_masked_req = entry_token_req & token_round_mask;
    assign token_masked_sel = {token_masked_gnt[ENTRIES-1:1], ~|token_masked_gnt[ENTRIES-1:1]};
    assign token_unmasked_sel = {token_unmasked_gnt[ENTRIES-1:1], ~|token_unmasked_gnt[ENTRIES-1:1]};
    wire [LINE_ADDR_WIDTH-1:0] read_line_addr, token_line_addr;
    wire read_addr_unique;
    reg  [RSP_WIDTH-1:0] rsp_packet_pick;
    reg  [SEAT_IDX_WIDTH-1:0] rsp_seat_pick;
    reg [LINE_ADDR_WIDTH-1:0] read_addr_line_masked, read_addr_line_unmasked, token_line_masked, token_line_unmasked;
    reg read_addr_unique_masked, read_addr_unique_unmasked;
    integer pick_entry_idx;
    always @* begin
        read_addr_line_masked = {LINE_ADDR_WIDTH{1'b0}}; read_addr_line_unmasked = {LINE_ADDR_WIDTH{1'b0}};
        token_line_masked = {LINE_ADDR_WIDTH{1'b0}}; token_line_unmasked = {LINE_ADDR_WIDTH{1'b0}};
        rsp_packet_pick = {RSP_WIDTH{1'b0}};
        rsp_seat_pick = {SEAT_IDX_WIDTH{1'b0}};
        read_addr_unique_masked = 1'b0; read_addr_unique_unmasked = 1'b0;
        for (pick_entry_idx = 0; pick_entry_idx < ENTRIES; pick_entry_idx = pick_entry_idx + 1) begin
            read_addr_line_masked = read_addr_line_masked | ({LINE_ADDR_WIDTH{read_addr_masked_sel[pick_entry_idx]}} & entry_line_addr[pick_entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH]);
            read_addr_line_unmasked = read_addr_line_unmasked | ({LINE_ADDR_WIDTH{read_addr_unmasked_sel[pick_entry_idx]}} & entry_line_addr[pick_entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH]);
            token_line_masked = token_line_masked | ({LINE_ADDR_WIDTH{token_masked_sel[pick_entry_idx]}} & entry_line_addr[pick_entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH]);
            token_line_unmasked = token_line_unmasked | ({LINE_ADDR_WIDTH{token_unmasked_sel[pick_entry_idx]}} & entry_line_addr[pick_entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH]);
            rsp_packet_pick = rsp_packet_pick | ({RSP_WIDTH{rsp_sel_q[pick_entry_idx]}} & entry_rsp_packet[pick_entry_idx*RSP_WIDTH +: RSP_WIDTH]);
            rsp_seat_pick = rsp_seat_pick | ({SEAT_IDX_WIDTH{rsp_sel_q[pick_entry_idx]}} & entry_rsp_seat[pick_entry_idx*SEAT_IDX_WIDTH +: SEAT_IDX_WIDTH]);
            read_addr_unique_masked = read_addr_unique_masked | (read_addr_masked_sel[pick_entry_idx] & entry_unique_read[pick_entry_idx]);
            read_addr_unique_unmasked = read_addr_unique_unmasked | (read_addr_unmasked_sel[pick_entry_idx] & entry_unique_read[pick_entry_idx]);
        end
    end
    assign read_line_addr = read_addr_use_masked ? read_addr_line_masked : read_addr_line_unmasked;
    assign read_addr_unique = read_addr_use_masked ? read_addr_unique_masked : read_addr_unique_unmasked;
    assign token_line_addr = token_use_masked ? token_line_masked : token_line_unmasked;
    assign l2_read_request_line_addr   = read_line_addr;
    assign l2_read_request_entry_id    = read_addr_gnt_idx;
    assign l2_read_request_unique = read_addr_unique;
    assign response_packet  = rsp_packet_pick;
    assign response_seat = rsp_seat_pick;
    assign refill_token_entry_id    = token_gnt_idx;
    assign refill_token_line_addr  = token_line_addr;
    reg [ENTRIES-1:0] lookup_first_onehot;
    reg         lower_match_seen;
    integer     lookup_entry_idx;
    always @* begin
        lower_match_seen = 1'b0;
        for (lookup_entry_idx = 0; lookup_entry_idx < ENTRIES; lookup_entry_idx = lookup_entry_idx + 1) begin
            lookup_first_onehot[lookup_entry_idx] = lookup_match[lookup_entry_idx] & ~lower_match_seen;
            lower_match_seen     = lower_match_seen | lookup_match[lookup_entry_idx];
        end
    end
    assign lookup_entry_has_data = |(lookup_first_onehot & entry_has_data);
    assign s1_install_state  = entry_install_state[2*s1_install_entry_id +: 2];
    assign s1_install_is_swap   = entry_is_swap[s1_install_entry_id];
    assign s1_install_vc_slot   = entry_swap_vc_slot[s1_install_entry_id*VC_ID_WIDTH +: VC_ID_WIDTH];
    reg     [LINE_WIDTH-1:0] install_line_pick;
    reg     [LINE_WIDTH-1:0] s2_install_line_q;
    integer              install_entry_idx;
    always @* begin : install_line_pick_proc
        install_line_pick = {LINE_WIDTH{1'b0}};
        for (install_entry_idx = 0; install_entry_idx < ENTRIES; install_entry_idx = install_entry_idx + 1)
            install_line_pick = install_line_pick |
                ({LINE_WIDTH{s1_install_entry_id == install_entry_idx}} & entry_line_data[install_entry_idx*LINE_WIDTH +: LINE_WIDTH]);
    end
    always @(posedge clk) begin : install_line_reg_proc
        s2_install_line_q <= install_line_pick;
    end
    wire [GRANULES*ENTRIES-1:0] install_entry_onehot_unused;
    assign install_entry_onehot_unused = s2_install_entry_onehot;
    assign s2_install_line_data = s2_install_line_q;
    assign any_entry_busy  = |entry_busy;
    assign s1_install_is_prefetch = entry_is_prefetch[s1_install_entry_id];
    reg  [MSHR_ID_WIDTH:0] pf_busy_cnt;
    reg                pf_room_q;
    integer            pf_entry_idx;
    always @* begin
        pf_busy_cnt = {(MSHR_ID_WIDTH+1){1'b0}};
        for (pf_entry_idx = 0; pf_entry_idx < ENTRIES; pf_entry_idx = pf_entry_idx + 1)
            pf_busy_cnt = pf_busy_cnt + {{MSHR_ID_WIDTH{1'b0}}, entry_busy_prefetch[pf_entry_idx]};
    end
    localparam PF_ROOM_IF_NONE_LIMIT  = PF_MSHR_MAX;
    localparam PF_ROOM_IF_ALLOCATE_LIMIT = (PF_MSHR_MAX == 0) ? 0 : (PF_MSHR_MAX - 1);
    wire pf_room_if_allocate;
    wire pf_room_if_none;
    assign pf_room_if_allocate = (pf_busy_cnt < PF_ROOM_IF_ALLOCATE_LIMIT);
    assign pf_room_if_none  = (pf_busy_cnt < PF_ROOM_IF_NONE_LIMIT);
    always @(posedge clk) begin : pf_room_proc
        if (rst) pf_room_q <= (PF_MSHR_MAX != 0);
        else     pf_room_q <= allocate_valid ? (allocate_is_prefetch ? pf_room_if_allocate : pf_room_if_none)
                                             : pf_room_if_none;
    end
    assign prefetch_can_allocate = pf_room_q;
    localparam STORE_WORD_BYTES = WRITE_DATA_WIDTH / 8;
    localparam STORE_WORD_IDX_WIDTH = $clog2(STORE_WORD_BYTES);
    localparam BEAT_BYTES = AXI_DATA_WIDTH / 8;
    localparam BEAT_OFFSET_WIDTH = $clog2(BEAT_BYTES);
    localparam ACCESS_BEAT_IDX_WIDTH = OFFSET_WIDTH - BEAT_OFFSET_WIDTH;
    localparam BEATS_PER_LINE = LINE_BYTES / BEAT_BYTES;
    localparam ACCESS_WINDOW_BYTES = BEAT_BYTES + STORE_WORD_BYTES - 1;
    reg  [ACCESS_WINDOW_BYTES-1:0] allocate_window_mask;
    reg  [BEATS_PER_LINE-1:0]      allocate_beat_onehot;
    reg  [STORE_WORD_BYTES-1:0]    allocate_rotate_onehot;
    reg  [BEAT_BYTES-1:0]          offset_in_beat_onehot;
    reg  [STORE_WORD_BYTES-1:0]    access_size_mask;
    integer onehot_idx, window_byte_idx, access_byte_idx;
    always @* begin : access_decode_proc
        for (onehot_idx = 0; onehot_idx < BEATS_PER_LINE; onehot_idx = onehot_idx + 1)
            allocate_beat_onehot[onehot_idx] = (allocate_byte_offset[OFFSET_WIDTH-1:BEAT_OFFSET_WIDTH] == onehot_idx[ACCESS_BEAT_IDX_WIDTH-1:0]);
        for (onehot_idx = 0; onehot_idx < STORE_WORD_BYTES; onehot_idx = onehot_idx + 1) begin
            allocate_rotate_onehot[onehot_idx] = (allocate_byte_offset[STORE_WORD_IDX_WIDTH-1:0] == onehot_idx[STORE_WORD_IDX_WIDTH-1:0]);
            access_size_mask[onehot_idx] = (onehot_idx < (1 << allocate_access_size));
        end
        for (onehot_idx = 0; onehot_idx < BEAT_BYTES; onehot_idx = onehot_idx + 1)
            offset_in_beat_onehot[onehot_idx] = (allocate_byte_offset[BEAT_OFFSET_WIDTH-1:0] == onehot_idx[BEAT_OFFSET_WIDTH-1:0]);
        for (window_byte_idx = 0; window_byte_idx < ACCESS_WINDOW_BYTES; window_byte_idx = window_byte_idx + 1) begin
            allocate_window_mask[window_byte_idx] = 1'b0;
            for (access_byte_idx = 0; access_byte_idx < STORE_WORD_BYTES; access_byte_idx = access_byte_idx + 1)
                if ((window_byte_idx >= access_byte_idx) && (window_byte_idx - access_byte_idx < BEAT_BYTES))
                    allocate_window_mask[window_byte_idx] = allocate_window_mask[window_byte_idx] |
                        (offset_in_beat_onehot[window_byte_idx-access_byte_idx] & access_size_mask[access_byte_idx]);
        end
    end
    wire [ENTRIES*ACCESS_WINDOW_BYTES-1:0] entry_window_mask;
    wire [ENTRIES*BEATS_PER_LINE-1:0]      entry_beat_onehot;
    wire [ENTRIES*STORE_WORD_BYTES-1:0]   entry_rotate_onehot;
    reg  [ACCESS_WINDOW_BYTES-1:0]  fill_window_mask;
    reg  [BEATS_PER_LINE-1:0]       fill_beat_onehot;
    reg  [STORE_WORD_BYTES-1:0]    fill_rotate_onehot;
    reg  [LINE_BYTES-1:0]           fill_byte_mask;
    wire [ENTRIES*WRITE_DATA_WIDTH-1:0] entry_store_data;
    wire [ENTRIES-1:0]              entry_is_write;
    reg  [WRITE_DATA_WIDTH-1:0]     fill_store_data;
    reg                             fill_is_write;
    reg  [LINE_WIDTH-1:0]           fill_merged_line;
    reg  [WRITE_DATA_WIDTH-1:0]     fill_lanes_next;
    reg  [WRITE_DATA_WIDTH-1:0]     fill_lanes_q;
    reg  [STORE_WORD_BYTES-1:0]    fill_rotate_onehot_q;
    reg  [WRITE_DATA_WIDTH-1:0]     fill_load_data;
    integer fill_entry_idx;
    integer fill_byte_idx, fill_beat_idx;
    integer fill_lane_idx, fill_word_idx;
    integer fill_answer_idx, fill_rotate_idx;
    always @* begin : fill_access_pick_proc
        fill_window_mask   = {ACCESS_WINDOW_BYTES{1'b0}};
        fill_beat_onehot   = {BEATS_PER_LINE{1'b0}};
        fill_rotate_onehot = {STORE_WORD_BYTES{1'b0}};
        fill_store_data    = {WRITE_DATA_WIDTH{1'b0}};
        fill_is_write      = 1'b0;
        for (fill_entry_idx = 0; fill_entry_idx < ENTRIES; fill_entry_idx = fill_entry_idx + 1) begin
            fill_window_mask   = fill_window_mask   | ({ACCESS_WINDOW_BYTES{l2_fill_entry_id == fill_entry_idx}} & entry_window_mask[fill_entry_idx*ACCESS_WINDOW_BYTES +: ACCESS_WINDOW_BYTES]);
            fill_beat_onehot   = fill_beat_onehot   | ({BEATS_PER_LINE{l2_fill_entry_id == fill_entry_idx}}      & entry_beat_onehot[fill_entry_idx*BEATS_PER_LINE +: BEATS_PER_LINE]);
            fill_rotate_onehot = fill_rotate_onehot | ({STORE_WORD_BYTES{l2_fill_entry_id == fill_entry_idx}}   & entry_rotate_onehot[fill_entry_idx*STORE_WORD_BYTES +: STORE_WORD_BYTES]);
            fill_store_data    = fill_store_data    | ({WRITE_DATA_WIDTH{l2_fill_entry_id == fill_entry_idx}}   & entry_store_data[fill_entry_idx*WRITE_DATA_WIDTH +: WRITE_DATA_WIDTH]);
            fill_is_write      = fill_is_write      | ((l2_fill_entry_id == fill_entry_idx) && entry_is_write[fill_entry_idx]);
        end
    end
    always @* begin : fill_lanes_proc
        for (fill_byte_idx = 0; fill_byte_idx < LINE_BYTES; fill_byte_idx = fill_byte_idx + 1) begin
            fill_byte_mask[fill_byte_idx] = 1'b0;
            for (fill_beat_idx = 0; fill_beat_idx < BEATS_PER_LINE; fill_beat_idx = fill_beat_idx + 1)
                if ((fill_byte_idx >= fill_beat_idx*BEAT_BYTES) && (fill_byte_idx - fill_beat_idx*BEAT_BYTES < ACCESS_WINDOW_BYTES))
                    fill_byte_mask[fill_byte_idx] = fill_byte_mask[fill_byte_idx] |
                        (fill_beat_onehot[fill_beat_idx] & fill_window_mask[fill_byte_idx - fill_beat_idx*BEAT_BYTES]);
        end
        fill_lanes_next = {WRITE_DATA_WIDTH{1'b0}};
        for (fill_lane_idx = 0; fill_lane_idx < STORE_WORD_BYTES; fill_lane_idx = fill_lane_idx + 1)
            for (fill_word_idx = 0; fill_word_idx < LINE_BYTES/STORE_WORD_BYTES; fill_word_idx = fill_word_idx + 1)
                fill_lanes_next[fill_lane_idx*8 +: 8] = fill_lanes_next[fill_lane_idx*8 +: 8] |
                    ({8{fill_byte_mask[fill_word_idx*STORE_WORD_BYTES + fill_lane_idx]}} & l2_fill_line_data[(fill_word_idx*STORE_WORD_BYTES + fill_lane_idx)*8 +: 8]);
    end
    integer merge_byte_idx;
    always @* begin : fill_merge_proc
        for (merge_byte_idx = 0; merge_byte_idx < LINE_BYTES; merge_byte_idx = merge_byte_idx + 1)
            fill_merged_line[merge_byte_idx*8 +: 8] = (fill_byte_mask[merge_byte_idx] && fill_is_write)
                ? fill_store_data[(merge_byte_idx % STORE_WORD_BYTES)*8 +: 8] : l2_fill_line_data[merge_byte_idx*8 +: 8];
    end
    always @(posedge clk) begin : fill_lanes_reg_proc
        fill_lanes_q         <= fill_lanes_next;
        fill_rotate_onehot_q <= fill_rotate_onehot;
    end
    always @* begin : fill_load_data_proc
        fill_load_data = {WRITE_DATA_WIDTH{1'b0}};
        for (fill_answer_idx = 0; fill_answer_idx < STORE_WORD_BYTES; fill_answer_idx = fill_answer_idx + 1)
            for (fill_rotate_idx = 0; fill_rotate_idx < STORE_WORD_BYTES; fill_rotate_idx = fill_rotate_idx + 1)
                fill_load_data[fill_answer_idx*8 +: 8] = fill_load_data[fill_answer_idx*8 +: 8] |
                    ({8{fill_rotate_onehot_q[fill_rotate_idx]}} & fill_lanes_q[((fill_answer_idx + fill_rotate_idx) % STORE_WORD_BYTES)*8 +: 8]);
    end
    wire [ENTRIES-1:0] entry_read_failed;
    integer            failed_entry_idx;
    assign read_failed_valid = |entry_read_failed;
    always @* begin : read_failed_seat_proc
        read_failed_seat = {SEAT_IDX_WIDTH{1'b0}};
        for (failed_entry_idx = 0; failed_entry_idx < ENTRIES; failed_entry_idx = failed_entry_idx + 1)
            read_failed_seat = read_failed_seat | ({SEAT_IDX_WIDTH{entry_read_failed[failed_entry_idx]}} &
                                                   entry_rsp_seat[failed_entry_idx*SEAT_IDX_WIDTH +: SEAT_IDX_WIDTH]);
    end
    genvar entry_idx;
    generate
        for (entry_idx = 0; entry_idx < ENTRIES; entry_idx = entry_idx + 1) begin : g_entry
            l1d_mshr_entry #(`L1D_PARAMS_PASS) u_mshr_entry (
                .clk                     (clk),
                .rst                     (rst),
                .allocate_valid          (allocate_valid && free_entry_onehot[entry_idx]),
                .allocate_line_addr      (allocate_line_addr),
                .allocate_is_swap        (allocate_is_swap),
                .allocate_swap_line_data (allocate_swap_line_data),
                .allocate_swap_dirty     (allocate_swap_dirty),
                .allocate_swap_shared    (allocate_swap_shared),
                .allocate_swap_vc_slot   (allocate_swap_vc_slot),
                .allocate_unique_read    (allocate_unique_read),
                .allocate_seat           (allocate_seat),
                .allocate_is_write       (allocate_is_write),
                .allocate_no_response    (allocate_no_response),
                .allocate_is_prefetch    (allocate_is_prefetch),
                .allocate_access_size    (allocate_access_size),
                .allocate_master_id      (allocate_master_id),
                .allocate_rob_index      (allocate_rob_index),
                .allocate_port           (allocate_port),
                .allocate_store_rot      (allocate_store_rot),
                .allocate_window_mask    (allocate_window_mask),
                .allocate_beat_onehot    (allocate_beat_onehot),
                .allocate_rotate_onehot  (allocate_rotate_onehot),
                .access_window_mask      (entry_window_mask[entry_idx*ACCESS_WINDOW_BYTES +: ACCESS_WINDOW_BYTES]),
                .access_beat_onehot      (entry_beat_onehot[entry_idx*BEATS_PER_LINE +: BEATS_PER_LINE]),
                .access_rotate_onehot    (entry_rotate_onehot[entry_idx*STORE_WORD_BYTES +: STORE_WORD_BYTES]),
                .access_store_data       (entry_store_data[entry_idx*WRITE_DATA_WIDTH +: WRITE_DATA_WIDTH]),
                .access_is_write         (entry_is_write[entry_idx]),
                .fill_load_data          (fill_load_data),
                .l2_read_request_accepted  (l2_read_request_ready && read_addr_control_gnt_onehot[entry_idx]),
                .l2_fill_valid     (l2_fill_valid && (l2_fill_entry_id == entry_idx)),
                .l2_fill_line_data      (fill_merged_line),
                .l2_fill_error     (l2_fill_error),
                .l2_fill_shared    (l2_fill_shared),
                .l2_fill_dirty     (l2_fill_dirty),
                .response_taken          (response_taken && rsp_sel_q[entry_idx]),
                .refill_token_granted    (refill_token_granted && token_control_gnt_onehot[entry_idx]),
                .refill_token_held_by_s1 (s1_token_held_valid && (s1_token_held_entry_id == entry_idx)),
                .install_done_by_s2      (s2_install_done_valid && (s2_install_done_entry_id == entry_idx)),
                .entry_busy              (entry_busy[entry_idx]),
                .entry_line_addr         (entry_line_addr[entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH]),
                .l2_read_request_offer   (entry_read_addr_req[entry_idx]),
                .l2_read_is_unique      (entry_unique_read[entry_idx]),
                .response_request        (entry_rsp_req[entry_idx]),
                .response_packet         (entry_rsp_packet[entry_idx*RSP_WIDTH +: RSP_WIDTH]),
                .response_seat           (entry_rsp_seat[entry_idx*SEAT_IDX_WIDTH +: SEAT_IDX_WIDTH]),
                .refill_token_request    (entry_token_req[entry_idx]),
                .l2_read_request_offer_control (entry_read_addr_req_control[entry_idx]),
                .response_enter          (entry_rsp_enter[entry_idx]),
                .refill_token_request_control  (entry_token_req_control[entry_idx]),
                .line_buffer_data        (entry_line_data[entry_idx*LINE_WIDTH +: LINE_WIDTH]),
                .install_state           (entry_install_state[2*entry_idx +: 2]),
                .line_buffer_has_data    (entry_has_data[entry_idx]),
                .entry_is_swap           (entry_is_swap[entry_idx]),
                .entry_swap_vc_slot      (entry_swap_vc_slot[entry_idx*VC_ID_WIDTH +: VC_ID_WIDTH]),
                .entry_freed_pulse       (entry_freed_pulses[entry_idx]),
                .entry_is_prefetch       (entry_is_prefetch[entry_idx]),
                .entry_busy_prefetch     (entry_busy_prefetch[entry_idx]),
                .entry_read_failed_pulse (entry_read_failed[entry_idx])
            );
            assign lookup_match_kept[entry_idx] = entry_busy[entry_idx] && !entry_freed_pulses[entry_idx] &&
                                                  (entry_line_addr[entry_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH] == lookup_line_addr_next);
        end
    endgenerate
    wire allocate_line_match;
    wire second_entry_free;
    assign allocate_line_match = (allocate_line_addr == lookup_line_addr_next);
    assign second_entry_free   = |(~entry_busy & ~free_entry_onehot);
    always @(posedge clk) begin : lookup_reg_proc
        if (rst) begin
            lookup_match_q <= {ENTRIES{1'b0}};
            lookup_hit_q   <= 1'b0;
            can_allocate_q <= 1'b1;
        end else begin
            lookup_match_q <= lookup_match_kept | ({ENTRIES{allocate_valid && allocate_line_match}} & free_entry_onehot);
            lookup_hit_q   <= (|lookup_match_kept) || (allocate_valid && allocate_line_match && (|free_entry_onehot));
            can_allocate_q <= (|entry_freed_pulses) || second_entry_free || (!allocate_valid && (|free_entry_onehot));
        end
    end
endmodule
`default_nettype wire
