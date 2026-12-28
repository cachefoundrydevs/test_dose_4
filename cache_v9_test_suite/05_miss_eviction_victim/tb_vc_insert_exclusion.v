`timescale 1ns/1ps
`default_nettype none
`include "l1d_defines.vh"
module tb_vc_insert_exclusion;
    localparam SLOTS           = `L1D_VC_SLOTS;
    localparam SLOT_ID_WIDTH   = $clog2(SLOTS);
    localparam LINE_ADDR_WIDTH = `L1D_ADDR_W - 6;
    localparam LINE_WIDTH      = `L1D_LINE_BYTES * 8;
    localparam WORDS_PER_LINE  = LINE_WIDTH / 64;
    localparam LINES           = 16;
    localparam LINE_ID_WIDTH   = $clog2(LINES);
    localparam FILL_LINES      = SLOTS - 1;
    localparam LINE_ID_A       = 8;
    localparam LINE_ID_B       = 9;
    localparam [LINE_ADDR_WIDTH-1:0] LINE_BASE = 58'h1000;
    localparam [LINE_ADDR_WIDTH-1:0] NEVER_LOOKED_UP = {LINE_ADDR_WIDTH{1'b1}};
    localparam HOLD_LIMIT      = 100;
    localparam DRAIN_LIMIT     = 400;
    reg clk;
    reg rst;
    initial clk = 1'b0;
    always #5 clk = ~clk;
    reg                      s1_offer_valid;
    reg [LINE_ID_WIDTH-1:0]  s1_offer_line_id;
    reg                      s1_offer_dirty;
    reg                      s1_offer_wbpend;
    reg                      s2_insert_valid;
    reg [SLOT_ID_WIDTH-1:0]  s2_insert_slot;
    reg [LINE_ID_WIDTH-1:0]  s2_insert_line_id;
    reg                      s2_insert_dirty;
    reg                      s2_insert_wbpend;
    wire [LINE_ADDR_WIDTH-1:0] s2_insert_line_addr;
    wire [LINE_WIDTH-1:0]    s2_insert_line_data;
    reg                      drain_enable;
    reg                      writeback_done_valid;
    reg [SLOT_ID_WIDTH-1:0]  writeback_done_slot;
    wire                     victim_slot_available;
    wire [SLOTS-1:0]         victim_slot_onehot;
    reg  [SLOT_ID_WIDTH-1:0] victim_slot_index;
    integer                  slot_number;
    always @* begin
        victim_slot_index = {SLOT_ID_WIDTH{1'b0}};
        for (slot_number = 0; slot_number < SLOTS; slot_number = slot_number + 1)
            if (victim_slot_onehot[slot_number]) victim_slot_index = slot_number;
    end
    wire                     writeback_req_valid;
    wire [LINE_ADDR_WIDTH-1:0] writeback_req_line_addr;
    wire [SLOT_ID_WIDTH-1:0] writeback_req_slot_id;
    wire [LINE_WIDTH-1:0]    writeback_req_data;
    wire                     writeback_req_dirty;
    wire                     all_slots_free;
    function [LINE_WIDTH-1:0] line_data_of;
        input [LINE_ADDR_WIDTH-1:0] line_addr;
        integer word_idx;
        begin
            for (word_idx = 0; word_idx < WORDS_PER_LINE; word_idx = word_idx + 1)
                line_data_of[word_idx*64 +: 64] = {16'hDA7A, word_idx[7:0], line_addr[39:0]};
        end
    endfunction
    assign s2_insert_line_addr = LINE_BASE + s2_insert_line_id;
    assign s2_insert_line_data = line_data_of(s2_insert_line_addr);
    l1d_victim_cache u_victim_cache (
        .clk                         (clk),
        .rst                         (rst),
        .lookup_line_addr_next       (NEVER_LOOKED_UP),
        .lookup_line_addr            (NEVER_LOOKED_UP),
        .lookup_hit                  (),
        .lookup_slot                 (),
        .lookup_slot_state           (),
        .lookup_line_data            (),
        .lookup_dirty                (),
        .lookup_shared               (),
        .victim_slot_available       (victim_slot_available),
        .victim_slot_onehot          (victim_slot_onehot),
        .insert_valid                (s2_insert_valid),
        .insert_slot_onehot          ({{(SLOTS-1){1'b0}}, 1'b1} << s2_insert_slot),
        .insert_line_addr            (s2_insert_line_addr),
        .insert_line_data            (s2_insert_line_data),
        .insert_dirty                (s2_insert_dirty),
        .insert_shared               (1'b0),
        .insert_as_writeback_pending (s2_insert_wbpend),
        .swap_start_valid            (1'b0),
        .swap_start_slot             ({SLOT_ID_WIDTH{1'b0}}),
        .release_valid               (1'b0),
        .release_slot_onehot         ({SLOTS{1'b0}}),
        .snoop_hit_valid             (1'b0),
        .snoop_hit_slot              ({SLOT_ID_WIDTH{1'b0}}),
        .snoop_invalidate            (1'b0),
        .drain_enable                (drain_enable),
        .writeback_req_valid         (writeback_req_valid),
        .writeback_req_ready         (1'b1),
        .writeback_req_line_addr     (writeback_req_line_addr),
        .writeback_req_slot_id       (writeback_req_slot_id),
        .writeback_req_data          (writeback_req_data),
        .writeback_req_keep          (),
        .writeback_req_dirty         (writeback_req_dirty),
        .writeback_done_valid        (writeback_done_valid),
        .writeback_done_slot_id      (writeback_done_slot),
        .all_slots_free              (all_slots_free),
        .slot_freed_pulses           (),
        .writeback_pending_mask      (),
        .slot_line_addr_flat         (),
        .writeback_in_flight_mask    (),
        .snooped_slot_mask           ({SLOTS{1'b0}}),
        .lookup_writeback_in_flight  ()
    );
    always @(posedge clk) begin
        if (rst) begin
            s2_insert_valid      <= 1'b0;
            writeback_done_valid <= 1'b0;
        end else begin
            s2_insert_valid      <= s1_offer_valid && victim_slot_available;
            writeback_done_valid <= writeback_req_valid;
        end
        s2_insert_slot      <= victim_slot_index;
        s2_insert_line_id   <= s1_offer_line_id;
        s2_insert_dirty     <= s1_offer_dirty;
        s2_insert_wbpend    <= s1_offer_wbpend;
        writeback_done_slot <= writeback_req_slot_id;
    end
    integer error_count;
    integer case_errors;
    integer written_back_count [0:LINES-1];
    reg     inserted_dirty     [0:LINES-1];
    reg     slot_holds_dirty   [0:SLOTS-1];
    reg [LINE_ID_WIDTH-1:0] slot_line_id [0:SLOTS-1];
    reg     inserted_last_cycle;
    reg [SLOT_ID_WIDTH-1:0] slot_inserted_last_cycle;
    integer check_line_idx;
    integer check_slot_idx;
    integer written_line_id;
    always @(posedge clk) begin
        if (!rst) begin
            if (s2_insert_valid) begin
                if (inserted_last_cycle && (slot_inserted_last_cycle == s2_insert_slot)) begin
                    $display("ERROR: slot %0d inserted in two consecutive cycles (line %0d)", s2_insert_slot, s2_insert_line_id);
                    case_errors = case_errors + 1;
                end
                if (slot_holds_dirty[s2_insert_slot]) begin
                    $display("ERROR: slot %0d inserted (line %0d) while it holds dirty line %0d not yet written back",
                             s2_insert_slot, s2_insert_line_id, slot_line_id[s2_insert_slot]);
                    case_errors = case_errors + 1;
                end
                slot_holds_dirty[s2_insert_slot] = s2_insert_dirty;
                slot_line_id[s2_insert_slot]     = s2_insert_line_id;
                if (s2_insert_dirty) inserted_dirty[s2_insert_line_id] = 1'b1;
            end
            inserted_last_cycle      = s2_insert_valid;
            slot_inserted_last_cycle = s2_insert_slot;
            if (writeback_req_valid && writeback_req_dirty) begin
                written_line_id = writeback_req_line_addr - LINE_BASE;
                if ((written_line_id < 0) || (written_line_id >= LINES)) begin
                    $display("ERROR: write-back of unknown line %h", writeback_req_line_addr);
                    case_errors = case_errors + 1;
                end else begin
                    written_back_count[written_line_id] = written_back_count[written_line_id] + 1;
                    if (writeback_req_data !== line_data_of(writeback_req_line_addr)) begin
                        $display("ERROR: line %0d written back with wrong data", written_line_id);
                        case_errors = case_errors + 1;
                    end
                    if (!inserted_dirty[written_line_id]) begin
                        $display("ERROR: clean line %0d written back", written_line_id);
                        case_errors = case_errors + 1;
                    end
                end
            end
            if (writeback_done_valid) slot_holds_dirty[writeback_done_slot] = 1'b0;
        end
    end
    task offer_victim;
        input [LINE_ID_WIDTH-1:0] line_id;
        input                     dirty;
        input                     wbpend;
        input                     must_not_wait;
        integer held_cycles;
        begin
            s1_offer_valid   = 1'b1;
            s1_offer_line_id = line_id;
            s1_offer_dirty   = dirty;
            s1_offer_wbpend  = wbpend;
            held_cycles      = 0;
            @(negedge clk);
            while (!s2_insert_valid && (held_cycles < HOLD_LIMIT)) begin
                held_cycles = held_cycles + 1;
                @(negedge clk);
            end
            s1_offer_valid = 1'b0;
            if (!s2_insert_valid) begin
                $display("ERROR: line %0d got no slot in %0d cycles", line_id, HOLD_LIMIT);
                case_errors = case_errors + 1;
            end else if (must_not_wait && (held_cycles != 0)) begin
                $display("ERROR: line %0d was held %0d cycles although a slot was free", line_id, held_cycles);
                case_errors = case_errors + 1;
            end else if (held_cycles != 0) begin
                $display("   line %0d waited %0d cycle(s) for a slot (held, as the fix wants)", line_id, held_cycles);
            end
        end
    endtask
    task run_case;
        input integer gap_cycles;
        input         fill_first;
        integer fill_idx;
        integer wait_cycles;
        begin
            $display("case: line B %0d cycle(s) after line A, %0s", gap_cycles,
                     fill_first ? "7 of 8 slots in use (dirty)" : "victim cache empty");
            case_errors = 0;
            rst = 1'b1;  drain_enable = 1'b0;  s1_offer_valid = 1'b0;
            for (check_line_idx = 0; check_line_idx < LINES; check_line_idx = check_line_idx + 1) begin
                written_back_count[check_line_idx] = 0;
                inserted_dirty[check_line_idx]     = 1'b0;
            end
            for (check_slot_idx = 0; check_slot_idx < SLOTS; check_slot_idx = check_slot_idx + 1) begin
                slot_holds_dirty[check_slot_idx] = 1'b0;
                slot_line_id[check_slot_idx]     = {LINE_ID_WIDTH{1'b0}};
            end
            inserted_last_cycle = 1'b0;
            repeat (3) @(negedge clk);
            rst = 1'b0;
            repeat (2) @(negedge clk);
            if (fill_first) begin
                for (fill_idx = 0; fill_idx < FILL_LINES; fill_idx = fill_idx + 1) begin
                    offer_victim(fill_idx, 1'b1, 1'b0, 1'b1);
                    @(negedge clk);
                end
                repeat (2) @(negedge clk);
            end
            s1_offer_valid   = 1'b1;
            s1_offer_line_id = LINE_ID_A;
            s1_offer_dirty   = 1'b1;
            s1_offer_wbpend  = 1'b1;
            @(negedge clk);
            if (!s2_insert_valid) begin
                $display("ERROR: line A was held although a slot was free");
                case_errors = case_errors + 1;
            end
            s1_offer_valid = 1'b0;
            for (wait_cycles = 1; wait_cycles < gap_cycles; wait_cycles = wait_cycles + 1) @(negedge clk);
            offer_victim(LINE_ID_B, 1'b0, 1'b0, 1'b0);
            repeat (5) @(negedge clk);
            drain_enable = 1'b1;
            wait_cycles  = 0;
            while (!all_slots_free && (wait_cycles < DRAIN_LIMIT)) begin
                wait_cycles = wait_cycles + 1;
                @(negedge clk);
            end
            repeat (3) @(negedge clk);
            drain_enable = 1'b0;
            if (!all_slots_free) begin
                $display("ERROR: victim cache not empty %0d cycles after the drain started", DRAIN_LIMIT);
                case_errors = case_errors + 1;
            end
            for (check_line_idx = 0; check_line_idx < LINES; check_line_idx = check_line_idx + 1) begin
                if (inserted_dirty[check_line_idx] && (written_back_count[check_line_idx] == 0)) begin
                    $display("ERROR: dirty line %0d%0s was never written back (STORE LOST)", check_line_idx,
                             (check_line_idx == LINE_ID_A) ? " (line A)" : "");
                    case_errors = case_errors + 1;
                end
                if (written_back_count[check_line_idx] > 1) begin
                    $display("ERROR: line %0d written back %0d times", check_line_idx, written_back_count[check_line_idx]);
                    case_errors = case_errors + 1;
                end
            end
            if (!inserted_dirty[LINE_ID_A]) begin
                $display("ERROR: line A was never inserted");
                case_errors = case_errors + 1;
            end
            $display("   => %0s (%0d error(s))", (case_errors == 0) ? "OK" : "FAILED", case_errors);
            error_count = error_count + case_errors;
        end
    endtask
    integer gap_idx;
    initial begin
        error_count     = 0;
        case_errors     = 0;
        rst             = 1'b1;
        drain_enable    = 1'b0;
        s1_offer_valid  = 1'b0;
        s1_offer_line_id = {LINE_ID_WIDTH{1'b0}};
        s1_offer_dirty  = 1'b0;
        s1_offer_wbpend = 1'b0;
        for (gap_idx = 1; gap_idx <= 3; gap_idx = gap_idx + 1) begin
            run_case(gap_idx, 1'b0);
            run_case(gap_idx, 1'b1);
        end
        if (error_count == 0) $display("TEST PASSED");
        else                  $display("TEST FAILED (%0d error(s))", error_count);
        $finish;
    end
endmodule
`default_nettype wire
