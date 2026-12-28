`default_nettype none
`include "l1d_defines.vh"
module l1d_victim_cache #(`L1D_PARAMS) (
    clk, rst,
    lookup_line_addr_next, lookup_line_addr, lookup_hit, lookup_slot, lookup_slot_state, lookup_line_data, lookup_dirty, lookup_shared,
    victim_slot_available, victim_slot_onehot,
    insert_valid, insert_slot_onehot, insert_line_addr, insert_line_data, insert_dirty, insert_shared, insert_as_writeback_pending, insert_keep,
    swap_start_valid, swap_start_slot,
    release_valid, release_slot_onehot,
    snoop_hit_valid, snoop_hit_slot, snoop_invalidate,
    drain_enable,
    writeback_req_valid, writeback_req_ready, writeback_req_line_addr, writeback_req_slot_id, writeback_req_data, writeback_req_keep,
    writeback_req_dirty,
    writeback_done_valid, writeback_done_slot_id,
    all_slots_free, slot_freed_pulses,
    writeback_pending_mask, slot_line_addr_flat,
    writeback_in_flight_mask, snooped_slot_mask,
    lookup_writeback_in_flight
);
    `include "l1d_encodings.vh"
    `include "l1d_fields.vh"
    localparam SLOTS = VC_SLOTS;
    localparam CLEAN_EVICT_ON = (REPORT_CLEAN_EVICT != 0);
    localparam AGE_GROUPS = 4;
    input  wire                   clk;
    input  wire                   rst;
    input  wire [LINE_ADDR_WIDTH-1:0] lookup_line_addr_next;
    input  wire [LINE_ADDR_WIDTH-1:0] lookup_line_addr;
    output wire                   lookup_hit;
    output wire [VC_ID_WIDTH-1:0]     lookup_slot;
    output wire [2:0]             lookup_slot_state;
    output wire [LINE_WIDTH-1:0]      lookup_line_data;
    output wire                   lookup_dirty;
    output wire                   lookup_shared;
    output wire                   victim_slot_available;
    output wire [VC_SLOTS-1:0]        victim_slot_onehot;
    input  wire                   insert_valid;
    input  wire [VC_SLOTS-1:0]        insert_slot_onehot;
    input  wire [LINE_ADDR_WIDTH-1:0] insert_line_addr;
    input  wire [LINE_WIDTH-1:0]      insert_line_data;
    input  wire                   insert_dirty;
    input  wire                   insert_shared;
    input  wire                   insert_as_writeback_pending;
    input  wire                   insert_keep;
    input  wire                   swap_start_valid;
    input  wire [VC_ID_WIDTH-1:0]     swap_start_slot;
    input  wire                   release_valid;
    input  wire [VC_SLOTS-1:0]        release_slot_onehot;
    input  wire                   snoop_hit_valid;
    input  wire [VC_ID_WIDTH-1:0]     snoop_hit_slot;
    input  wire                   snoop_invalidate;
    input  wire                   drain_enable;
    output wire                   writeback_req_valid;
    input  wire                   writeback_req_ready;
    output wire [LINE_ADDR_WIDTH-1:0] writeback_req_line_addr;
    output wire [VC_ID_WIDTH-1:0]     writeback_req_slot_id;
    output wire [LINE_WIDTH-1:0]      writeback_req_data;
    output wire                   writeback_req_keep;
    output wire                   writeback_req_dirty;
    input  wire                   writeback_done_valid;
    input  wire [VC_ID_WIDTH-1:0]     writeback_done_slot_id;
    output wire                   all_slots_free;
    output reg  [SLOTS-1:0]           slot_freed_pulses;
    output wire [SLOTS-1:0]           writeback_pending_mask;
    output wire [SLOTS*LINE_ADDR_WIDTH-1:0] slot_line_addr_flat;
    output wire [SLOTS-1:0]           writeback_in_flight_mask;
    input  wire [SLOTS-1:0]           snooped_slot_mask;
    output wire                   lookup_writeback_in_flight;
    reg [1:0]             slot_state   [0:SLOTS-1];
    reg [LINE_ADDR_WIDTH-1:0] slot_line_addr   [0:SLOTS-1];
    reg                   slot_dirty  [0:SLOTS-1];
    reg                   slot_shared  [0:SLOTS-1];
    reg                   slot_wb_sent  [0:SLOTS-1];
    reg [LINE_WIDTH-1:0]      slot_line_data [0:SLOTS-1];
    reg [SLOTS-1:0]           slot_keep;
    wire [SLOTS-1:0]             slot_in_use, free_candidate, clean_candidate, dirty_candidate, wb_pend_candidate;
    reg  [SLOTS-1:0]             slot_in_use_q;
    wire [SLOTS-1:0]             slot_excluded;
    wire [SLOTS-1:0]             slot_inserted_now;
    wire [SLOTS-1:0]             slot_takes_victim;
    wire [SLOTS-1:0]             slot_is_wb_pend;
    reg  [SLOTS-1:0]             slot_inserted_q;
    wire [SLOTS-1:0]             snoop_drops_slot;
    wire [SLOTS-1:0]             snoop_frees_wb;
    reg  [SLOTS-1:0]       lookup_pick_onehot;
    wire                         hit_slot_taken;
    wire [SLOTS-1:0]             swap_slot_onehot;
    wire [SLOTS-1:0]             snoop_slot_onehot;
    wire                     available_if_none;
    wire                     available_if_swap;
    wire                     available_if_snoop;
    wire                     available_if_both;
    assign hit_slot_taken = swap_start_valid || snoop_hit_valid;
    genvar slot_idx;
    generate
        for (slot_idx = 0; slot_idx < SLOTS; slot_idx = slot_idx + 1) begin : g_slot
            assign slot_inserted_now[slot_idx] = insert_valid && insert_slot_onehot[slot_idx];
            assign slot_excluded[slot_idx]     = (hit_slot_taken && lookup_pick_onehot[slot_idx]) ||
                                                 slot_inserted_now[slot_idx];
            assign slot_in_use[slot_idx]   = slot_in_use_q[slot_idx];
            assign free_candidate[slot_idx]  = !slot_in_use_q[slot_idx] && !slot_inserted_now[slot_idx];
            assign clean_candidate[slot_idx] = ({1'b0, slot_state[slot_idx]} == VC_SLOT_VALID) && !slot_dirty[slot_idx] && !slot_excluded[slot_idx];
            assign dirty_candidate[slot_idx] = ({1'b0, slot_state[slot_idx]} == VC_SLOT_VALID) &&  slot_dirty[slot_idx] && !slot_excluded[slot_idx];
            assign wb_pend_candidate[slot_idx]  = ({1'b0, slot_state[slot_idx]} == VC_SLOT_WB_PEND) && !slot_wb_sent[slot_idx] &&
                                                  !snooped_slot_mask[slot_idx] && !slot_inserted_q[slot_idx];
            assign slot_takes_victim[slot_idx] = (CLEAN_EVICT_ON ? !slot_in_use_q[slot_idx]
                                                                 : (!slot_in_use_q[slot_idx] || (({1'b0, slot_state[slot_idx]} == VC_SLOT_VALID) && !slot_dirty[slot_idx]))) &&
                                                 !slot_inserted_now[slot_idx];
            assign swap_slot_onehot[slot_idx]  = lookup_pick_onehot[slot_idx];
            assign snoop_slot_onehot[slot_idx] = lookup_pick_onehot[slot_idx];
            assign slot_is_wb_pend[slot_idx]        = ({1'b0, slot_state[slot_idx]} == VC_SLOT_WB_PEND);
            assign writeback_pending_mask[slot_idx] = slot_is_wb_pend[slot_idx];
            assign snoop_drops_slot[slot_idx] = slot_is_wb_pend[slot_idx] && (slot_keep[slot_idx] || !CLEAN_EVICT_ON);
            assign snoop_frees_wb[slot_idx]   = snoop_hit_valid && snoop_slot_onehot[slot_idx] && slot_is_wb_pend[slot_idx] &&
                                                (snoop_invalidate || snoop_drops_slot[slot_idx]);
            assign slot_line_addr_flat[slot_idx*LINE_ADDR_WIDTH +: LINE_ADDR_WIDTH] = slot_line_addr[slot_idx];
        end
    endgenerate
    reg                    lookup_hit_q;
    reg  [VC_ID_WIDTH-1:0] lookup_first_idx;
    integer      lookup_slot_idx;
    always @* begin : lookup_encode_proc
        lookup_first_idx  = {VC_ID_WIDTH{1'b0}};
        for (lookup_slot_idx = 0; lookup_slot_idx < SLOTS; lookup_slot_idx = lookup_slot_idx + 1)
            if (lookup_pick_onehot[lookup_slot_idx]) lookup_first_idx = lookup_first_idx | lookup_slot_idx[VC_ID_WIDTH-1:0];
    end
    reg  [1:0]        lookup_state_q;
    assign lookup_hit  = lookup_hit_q;
    assign lookup_slot = lookup_first_idx;
    reg               lookup_dirty_pick, lookup_shared_pick;
    always @* begin
        lookup_dirty_pick = 1'b0;  lookup_shared_pick = 1'b0;
        for (lookup_slot_idx = 0; lookup_slot_idx < SLOTS; lookup_slot_idx = lookup_slot_idx + 1) begin
            lookup_dirty_pick  = lookup_dirty_pick  | (lookup_pick_onehot[lookup_slot_idx] & slot_dirty[lookup_slot_idx]);
            lookup_shared_pick  = lookup_shared_pick  | (lookup_pick_onehot[lookup_slot_idx] & slot_shared[lookup_slot_idx]);
        end
    end
    assign lookup_slot_state = {1'b0, lookup_state_q};
    assign lookup_dirty      = lookup_dirty_pick;
    assign lookup_shared     = lookup_shared_pick;
    function [SLOTS-1:0] find_lowest_onehot;
        input [SLOTS-1:0] pick_slot;
        integer bit_idx;
        reg lower_bit_seen;
        begin
            lower_bit_seen = 1'b0;
            for (bit_idx = 0; bit_idx < SLOTS; bit_idx = bit_idx + 1) begin
                find_lowest_onehot[bit_idx] = pick_slot[bit_idx] & ~lower_bit_seen;
                lower_bit_seen         = lower_bit_seen | pick_slot[bit_idx];
            end
        end
    endfunction
    function [VC_ID_WIDTH-1:0] encode_onehot;
        input [SLOTS-1:0] pick_slot;
        integer bit_idx;
        begin
            encode_onehot = {VC_ID_WIDTH{1'b0}};
            for (bit_idx = 0; bit_idx < SLOTS; bit_idx = bit_idx + 1)
                if (pick_slot[bit_idx]) encode_onehot = encode_onehot | bit_idx[VC_ID_WIDTH-1:0];
        end
    endfunction
    wire [SLOTS-1:0]       free_onehot  = find_lowest_onehot(free_candidate);
    wire               any_free  = |free_candidate;
    wire               any_clean;
    wire [SLOTS-1:0]   oldest_clean_onehot;
    l1d_age_matrix #(.ENTRIES(SLOTS), .IDX_WIDTH(VC_ID_WIDTH), .ONEHOT_ALLOCATE(1), .MULTI_GROUPS(AGE_GROUPS)) u_clean_slot_age_matrix (
        .clk             (clk),
        .rst             (rst),
        .allocate_valid  (insert_valid),
        .allocate_index  ({VC_ID_WIDTH{1'b0}}),
        .allocate_onehot (insert_slot_onehot),
        .allocate_group_onehot ({(AGE_GROUPS*SLOTS){1'b0}}),
        .candidate_mask  (clean_candidate),
        .older_than_flat (),
        .oldest_onehot   (oldest_clean_onehot),
        .oldest_index    (),
        .any_candidate   (any_clean)
    );
    assign available_if_none  = |slot_takes_victim;
    assign available_if_swap  = |(slot_takes_victim & ~swap_slot_onehot);
    assign available_if_snoop = |(slot_takes_victim & ~snoop_slot_onehot);
    assign available_if_both  = |(slot_takes_victim & ~swap_slot_onehot & ~snoop_slot_onehot);
    assign victim_slot_available = CLEAN_EVICT_ON ? any_free :
                                   swap_start_valid ? (snoop_hit_valid ? available_if_both  : available_if_swap)
                                                    : (snoop_hit_valid ? available_if_snoop : available_if_none);
    assign victim_slot_onehot = (CLEAN_EVICT_ON || any_free) ? free_onehot : oldest_clean_onehot;
    wire [SLOTS-1:0] wb_pend_onehot  = find_lowest_onehot(wb_pend_candidate);
    wire [SLOTS-1:0] dirty_onehot = find_lowest_onehot(dirty_candidate);
    wire         any_wb_pend  = |wb_pend_candidate;
    wire         any_dirty = |dirty_candidate;
    reg                wb_active;
    reg [VC_ID_WIDTH-1:0]  wb_slot;
    reg [SLOTS-1:0]        wb_slot_onehot;
    reg  [SLOTS-1:0] slot_wb_in_flight;
    assign writeback_in_flight_mask   = slot_wb_in_flight;
    assign lookup_writeback_in_flight = |(lookup_pick_onehot & slot_wb_in_flight);
    wire wb_pressure  = !any_free || drain_enable;
    reg  [SLOTS-1:0]       clean_evict_pick_q;
    wire [SLOTS-1:0]       clean_evict_onehot;
    wire                   any_clean_evict;
    wire                   any_slot_wb_pend;
    wire                   clean_evict_allowed;
    wire [SLOTS-1:0]       wb_second_pick;
    assign clean_evict_onehot = clean_evict_pick_q & clean_candidate;
    assign any_clean_evict    = |clean_evict_onehot;
    assign any_slot_wb_pend   = |slot_is_wb_pend;
    assign clean_evict_allowed = CLEAN_EVICT_ON && !wb_active && !any_wb_pend && !any_dirty && wb_pressure &&
                                 (drain_enable || !any_slot_wb_pend);
    wire wb_start;
    assign wb_second_pick = (CLEAN_EVICT_ON && !any_dirty) ? clean_evict_onehot : dirty_onehot;
    wire [SLOTS-1:0]       wb_pick_onehot = any_wb_pend ? wb_pend_onehot : wb_second_pick;
    wire [VC_ID_WIDTH-1:0] wb_pick_slot    = encode_onehot(wb_pick_onehot);
    reg  [SLOTS-1:0]       wb_start_onehot;
    reg  [SLOTS-1:0]       pend_start_onehot;
    reg  [SLOTS-1:0]       valid_start_onehot [0:1];
    reg  [SLOTS-1:0]       case_dirty, case_clean;
    integer                pick_slot;
    integer                case_idx;
    always @* begin : wb_start_proc
        for (pick_slot = 0; pick_slot < SLOTS; pick_slot = pick_slot + 1)
            pend_start_onehot[pick_slot] = !wb_active && wb_pend_candidate[pick_slot] && ~|(wb_pend_candidate & ((1 << pick_slot) - 1));
        for (case_idx = 0; case_idx < 2; case_idx = case_idx + 1) begin
            for (pick_slot = 0; pick_slot < SLOTS; pick_slot = pick_slot + 1) begin
                case_dirty[pick_slot] = ({1'b0, slot_state[pick_slot]} == VC_SLOT_VALID) &&  slot_dirty[pick_slot] &&
                                        !((case_idx == 1) && lookup_pick_onehot[pick_slot]);
                case_clean[pick_slot] = ({1'b0, slot_state[pick_slot]} == VC_SLOT_VALID) && !slot_dirty[pick_slot] &&
                                        !((case_idx == 1) && lookup_pick_onehot[pick_slot]);
            end
            for (pick_slot = 0; pick_slot < SLOTS; pick_slot = pick_slot + 1)
                valid_start_onehot[case_idx][pick_slot] = !wb_active && !any_wb_pend && wb_pressure &&
                        ((case_dirty[pick_slot] && ~|(case_dirty & ((1 << pick_slot) - 1))) ||
                         (CLEAN_EVICT_ON && !(|case_dirty) && (drain_enable || !any_slot_wb_pend) && clean_evict_pick_q[pick_slot] && case_clean[pick_slot]));
        end
        wb_start_onehot = pend_start_onehot | (hit_slot_taken ? valid_start_onehot[1] : valid_start_onehot[0]);
    end
    assign wb_start = (|pend_start_onehot) || (hit_slot_taken ? (|valid_start_onehot[1]) : (|valid_start_onehot[0]));
    reg  [LINE_ADDR_WIDTH-1:0] wb_line_addr;
    reg  [LINE_WIDTH-1:0]      wb_data;
    reg                        wb_dirty;
    integer wb_slot_idx;
    always @* begin
        wb_line_addr = {LINE_ADDR_WIDTH{1'b0}};  wb_data = {LINE_WIDTH{1'b0}};  wb_dirty = 1'b0;
        for (wb_slot_idx = 0; wb_slot_idx < SLOTS; wb_slot_idx = wb_slot_idx + 1) begin
            wb_line_addr   = wb_line_addr   | ({LINE_ADDR_WIDTH{wb_slot_onehot[wb_slot_idx]}} & slot_line_addr[wb_slot_idx]);
            wb_data = wb_data | ({LINE_WIDTH{wb_slot_onehot[wb_slot_idx]}}      & slot_line_data[wb_slot_idx]);
            wb_dirty = wb_dirty | (wb_slot_onehot[wb_slot_idx] & slot_dirty[wb_slot_idx]);
        end
    end
    assign writeback_req_valid = wb_active;
    assign writeback_req_line_addr  = wb_line_addr;
    assign writeback_req_slot_id   = wb_slot;
    assign writeback_req_data  = wb_data;
    assign writeback_req_keep  = |(wb_slot_onehot & slot_keep);
    assign writeback_req_dirty = wb_dirty;
    reg  [2:0]             slot_state_next [0:SLOTS-1];
    reg  [SLOTS-1:0]           lookup_line_match_next;
    reg  [SLOTS-1:0]           slot_wb_sent_next;
    reg  [2:0]             state_base, state_override, state_before_wb;
    reg                    override_hit, wb_start_here, hit_swap, hit_snp_free, hit_release, hit_insert, line_match_next, hit_wb_handover;
    wire                   insert_line_matches = (insert_line_addr == lookup_line_addr_next);
    reg  [SLOTS-1:0]       slot_wb_in_flight_next;
    reg                    flight_held;
    integer next_slot_idx;
    always @* begin
        for (next_slot_idx = 0; next_slot_idx < SLOTS; next_slot_idx = next_slot_idx + 1) begin
            state_base = {1'b0, slot_state[next_slot_idx]};
            if (writeback_done_valid && (writeback_done_slot_id == next_slot_idx[VC_ID_WIDTH-1:0]))     state_base = VC_SLOT_FREE;
            if (!CLEAN_EVICT_ON && drain_enable && ({1'b0, slot_state[next_slot_idx]} == VC_SLOT_VALID) && !slot_dirty[next_slot_idx]) state_base = VC_SLOT_FREE;
            hit_swap = swap_start_valid && lookup_pick_onehot[next_slot_idx];
            hit_snp_free = snoop_hit_valid && (snoop_invalidate || snoop_drops_slot[next_slot_idx]) && lookup_pick_onehot[next_slot_idx];
            hit_release = release_valid && release_slot_onehot[next_slot_idx];
            hit_insert = insert_valid && insert_slot_onehot[next_slot_idx];
            override_hit    = hit_swap || hit_snp_free || hit_release || hit_insert;
            state_override = hit_insert ? (insert_as_writeback_pending ? VC_SLOT_WB_PEND : VC_SLOT_VALID) : ((hit_release || hit_snp_free) ? VC_SLOT_FREE : VC_SLOT_MOVING);
            state_before_wb   = override_hit ? state_override : state_base;
            wb_start_here      = wb_start_onehot[next_slot_idx] && !override_hit;
            slot_state_next[next_slot_idx] = ({3{wb_start_here}} & VC_SLOT_WB_PEND) | ({3{!wb_start_here}} & state_before_wb);
            line_match_next        = hit_insert ? insert_line_matches : (slot_line_addr[next_slot_idx] == lookup_line_addr_next);
            lookup_line_match_next[next_slot_idx] = line_match_next;
            hit_wb_handover    = wb_active && writeback_req_ready && (wb_slot == next_slot_idx[VC_ID_WIDTH-1:0]);
            slot_wb_sent_next[next_slot_idx] = (hit_insert ? 1'b0 : (hit_wb_handover || slot_wb_sent[next_slot_idx])) && !wb_start_onehot[next_slot_idx];
            flight_held = (!hit_insert && (hit_wb_handover || slot_wb_sent[next_slot_idx])) ||
                          (wb_active && !writeback_req_ready && wb_slot_onehot[next_slot_idx]);
            slot_wb_in_flight_next[next_slot_idx] = wb_start_here || ((state_before_wb == VC_SLOT_WB_PEND) && flight_held);
        end
    end
    reg [SLOTS-1:0] slot_in_use_next;
    reg             slot_stays;
    reg             slot_dropped;
    integer use_slot_idx;
    always @* begin : slot_in_use_next_proc
        for (use_slot_idx = 0; use_slot_idx < SLOTS; use_slot_idx = use_slot_idx + 1) begin
            slot_stays   = slot_in_use_q[use_slot_idx] &&
                           !(writeback_done_valid && (writeback_done_slot_id == use_slot_idx[VC_ID_WIDTH-1:0])) &&
                           !(!CLEAN_EVICT_ON && drain_enable && ({1'b0, slot_state[use_slot_idx]} == VC_SLOT_VALID) && !slot_dirty[use_slot_idx]);
            slot_dropped = (snoop_hit_valid && (snoop_invalidate || snoop_drops_slot[use_slot_idx]) && snoop_slot_onehot[use_slot_idx]) ||
                           (release_valid && release_slot_onehot[use_slot_idx]);
            slot_in_use_next[use_slot_idx] = slot_inserted_now[use_slot_idx] ||
                           (!slot_dropped && (slot_stays || (swap_start_valid && swap_slot_onehot[use_slot_idx])));
        end
    end
    localparam LOOKUP_COPIES = 8;
    localparam LOOKUP_PART_WIDTH  = LINE_WIDTH / LOOKUP_COPIES;
    wire [SLOTS-1:0] lookup_match_next = lookup_line_match_next & slot_in_use_next;
    wire             lookup_any_next   = |lookup_match_next;
    reg  [SLOTS-1:0] lookup_pick_next;
    integer          pick_next_idx;
    always @* begin : lookup_pick_next_proc
        for (pick_next_idx = 0; pick_next_idx < SLOTS; pick_next_idx = pick_next_idx + 1)
            lookup_pick_next[pick_next_idx] = lookup_match_next[pick_next_idx] & ~|(lookup_match_next & ((1 << pick_next_idx) - 1));
        lookup_pick_next[0] = lookup_match_next[0] | ~|lookup_match_next;
    end
    reg  [1:0]       lookup_state_next;
    integer          state_pick_idx;
    always @* begin : lookup_state_next_proc
        lookup_state_next = 2'b00;
        for (state_pick_idx = 0; state_pick_idx < SLOTS; state_pick_idx = state_pick_idx + 1)
            lookup_state_next = lookup_state_next | ({2{lookup_pick_next[state_pick_idx]}} & slot_state_next[state_pick_idx][1:0]);
    end
    genvar copy_idx;
    generate
        for (copy_idx = 0; copy_idx < LOOKUP_COPIES; copy_idx = copy_idx + 1) begin : g_lookup_copy
            wire [LOOKUP_PART_WIDTH-1:0] tree_value [0:2*SLOTS-2];
            reg  [SLOTS-2:0] tree_select_q;
            wire [SLOTS-2:0] tree_select_next;
            wire             idle_select;
            assign idle_select = ((copy_idx % 2) != 0) ^ (((copy_idx / 4) % 2 != 0) && lookup_any_next);
            genvar leaf_idx, level_idx, node_idx;
            for (leaf_idx = 0; leaf_idx < SLOTS; leaf_idx = leaf_idx + 1) begin : g_leaf
                assign tree_value[leaf_idx] = slot_line_data[leaf_idx][copy_idx*LOOKUP_PART_WIDTH +: LOOKUP_PART_WIDTH];
            end
            for (level_idx = 1; level_idx <= VC_ID_WIDTH; level_idx = level_idx + 1) begin : g_level
                for (node_idx = 0; node_idx < (SLOTS >> level_idx); node_idx = node_idx + 1) begin : g_node
                    wire lower_match_next = |lookup_match_next[(node_idx << level_idx) +: (1 << (level_idx - 1))];
                    wire upper_match_next = |lookup_match_next[(node_idx << level_idx) + (1 << (level_idx - 1)) +: (1 << (level_idx - 1))];
                    assign tree_select_next[SLOTS - (SLOTS >> (level_idx - 1)) + node_idx] =
                           (lower_match_next || (idle_select && !upper_match_next)) ^ (((copy_idx / 2) % 2) != 0);
                    wire select_lower = tree_select_q[SLOTS - (SLOTS >> (level_idx - 1)) + node_idx] ^ (((copy_idx / 2) % 2) != 0);
                    assign tree_value[2*SLOTS - ((2*SLOTS) >> level_idx) + node_idx] = select_lower ? tree_value[2*SLOTS - ((2*SLOTS) >> (level_idx - 1)) + 2*node_idx]
                                                               : tree_value[2*SLOTS - ((2*SLOTS) >> (level_idx - 1)) + 2*node_idx + 1];
                end
            end
            assign lookup_line_data[copy_idx*LOOKUP_PART_WIDTH +: LOOKUP_PART_WIDTH] = tree_value[2*SLOTS-2];
            always @(posedge clk) begin : tree_select_proc
                if (rst) tree_select_q <= {(SLOTS-1){1'b0}};
                else     tree_select_q <= tree_select_next;
            end
        end
    endgenerate
    integer flop_slot_idx;
    always @(posedge clk) begin
        if (rst) begin
            lookup_state_q     <= VC_SLOT_FREE[1:0];
            lookup_hit_q       <= 1'b0;
            lookup_pick_onehot <= {{(SLOTS-1){1'b0}}, 1'b1};
            slot_in_use_q     <= {SLOTS{1'b0}};
            slot_keep         <= {SLOTS{1'b0}};
            for (flop_slot_idx = 0; flop_slot_idx < SLOTS; flop_slot_idx = flop_slot_idx + 1) begin
                slot_state[flop_slot_idx]  <= VC_SLOT_FREE[1:0];
                slot_dirty[flop_slot_idx] <= 1'b0;
                slot_shared[flop_slot_idx] <= 1'b0;
                slot_wb_sent[flop_slot_idx] <= 1'b0;
            end
            wb_active  <= 1'b0;
            wb_slot <= {VC_ID_WIDTH{1'b0}};
            wb_slot_onehot   <= {{(SLOTS-1){1'b0}}, 1'b1};
            slot_freed_pulses   <= {SLOTS{1'b0}};
            clean_evict_pick_q  <= {SLOTS{1'b0}};
            slot_inserted_q     <= {SLOTS{1'b0}};
            slot_wb_in_flight   <= {SLOTS{1'b0}};
        end else begin
            slot_freed_pulses <= snoop_frees_wb;
            slot_wb_in_flight <= slot_wb_in_flight_next;
            slot_inserted_q   <= slot_inserted_now;
            clean_evict_pick_q <= oldest_clean_onehot;
            lookup_hit_q       <= lookup_any_next;
            lookup_pick_onehot <= lookup_pick_next;
            lookup_state_q     <= lookup_state_next;
            for (flop_slot_idx = 0; flop_slot_idx < SLOTS; flop_slot_idx = flop_slot_idx + 1) begin
                slot_state[flop_slot_idx]  <= slot_state_next[flop_slot_idx][1:0];
                slot_in_use_q[flop_slot_idx] <= slot_in_use_next[flop_slot_idx];
                slot_wb_sent[flop_slot_idx] <= slot_wb_sent_next[flop_slot_idx];
            end
            if (writeback_done_valid)
                slot_freed_pulses[writeback_done_slot_id] <= 1'b1;
            if (wb_active && writeback_req_ready)
                wb_active <= 1'b0;
            else if (wb_start)
                wb_active <= 1'b1;
            if (!wb_active) begin
                wb_slot <= wb_pick_slot;
                wb_slot_onehot   <= wb_pick_onehot;
            end
            if (snoop_hit_valid && !snoop_invalidate) begin
                for (flop_slot_idx = 0; flop_slot_idx < SLOTS; flop_slot_idx = flop_slot_idx + 1)
                    if (lookup_pick_onehot[flop_slot_idx]) begin
                        slot_shared[flop_slot_idx] <= 1'b1;
                        slot_dirty[flop_slot_idx] <= 1'b0;
                    end
            end
            if (insert_valid) begin
                for (flop_slot_idx = 0; flop_slot_idx < SLOTS; flop_slot_idx = flop_slot_idx + 1)
                    if (insert_slot_onehot[flop_slot_idx]) begin
                        slot_line_addr[flop_slot_idx] <= insert_line_addr;
                        slot_dirty[flop_slot_idx]     <= insert_dirty;
                        slot_shared[flop_slot_idx]    <= insert_shared;
                        slot_line_data[flop_slot_idx] <= insert_line_data;
                        slot_keep[flop_slot_idx]      <= insert_keep;
                    end
            end
        end
    end
    assign all_slots_free = ~|slot_in_use;
endmodule
`default_nettype wire
