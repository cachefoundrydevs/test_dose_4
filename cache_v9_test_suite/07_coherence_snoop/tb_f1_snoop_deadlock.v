`timescale 1ns/1ps
`default_nettype none
`include "l1d_defines.vh"
`ifndef F1_CASE
`define F1_CASE 1
`endif
`ifndef SEED
`define SEED 1
`endif
module tb_f1_snoop_deadlock;
    localparam SETS         = 4;
    localparam WAYS         = 4;
    localparam SLOTS        = `L1D_VC_SLOTS;
    localparam ARRAY_LINES  = SETS * WAYS;
    localparam LINES        = 64;
    localparam LINE_BITS    = 512;
    localparam READ_LATENCY = 6;
    localparam QUEUE        = 1024;
    localparam SIDS         = 8;
    localparam [63:0] BASE  = 64'h0000_0000_0010_0000;
    localparam LINE_STEP    = 256;
    localparam [1:0] VC_WB_PEND = 2'd3;
    localparam LIMIT_LONG   = 6000;
    localparam LIMIT_SHORT  = 400;
`ifdef EXPECT_F1_BUG
    localparam EXPECT_BUG   = 1;
`else
    localparam EXPECT_BUG   = 0;
`endif
    reg          clk = 1'b0;
    reg          rst = 1'b1;
    always #5 clk = ~clk;
    reg          flush_request = 1'b0;
    reg          clean_request = 1'b0;
    wire         flush_complete;
    wire         clean_complete;
    reg          load_valid = 1'b0;
    reg  [2:0]   load_idx = 3'd0;
    reg  [63:0]  load_addr = 64'd0;
    wire         load_stop;
    wire         load_rsp_valid;
    wire [63:0]  load_rsp_data;
    reg          store_valid = 1'b0;
    reg  [2:0]   store_idx = 3'd0;
    reg  [63:0]  store_addr = 64'd0;
    reg  [63:0]  store_data = 64'd0;
    wire         store_stop;
    wire         store_rsp_valid;
    wire         req_valid;
    wire [587:0] req_packet;
    wire         req_ready;
    reg          rsp_valid = 1'b0;
    reg  [521:0] rsp_packet = 522'd0;
    wire         rsp_ready;
    reg          snp_valid = 1'b0;
    reg  [64:0]  snp_packet = 65'd0;
    wire         snp_ready;
    wire         ans_valid;
    wire [515:0] ans_packet;
    wire         req_valid_1;
    wire         req_valid_2;
    wire         req_valid_3;
    l1d_top #(
        .SETS (SETS),
        .WAYS (WAYS)
    ) dut (
        .clk (clk), .rst (rst),
        .flush_request (flush_request), .clean_request (clean_request),
        .flush_complete (flush_complete), .clean_complete (clean_complete),
        .cpu_request_valid_0 (load_valid), .cpu_request_size_0 (2'd3),
        .cpu_request_master_id_0 (2'd0), .cpu_request_rob_index_0 (load_idx),
        .cpu_request_addr_0 (load_addr), .cpu_request_is_lr_0 (1'b0),
        .cpu_request_stop_0 (load_stop),
        .cpu_request_valid_1 (1'b0), .cpu_request_size_1 (2'd0),
        .cpu_request_master_id_1 (2'd0), .cpu_request_rob_index_1 (3'd0),
        .cpu_request_addr_1 (64'd0), .cpu_request_is_lr_1 (1'b0),
        .cpu_request_stop_1 (),
        .cpu_request_valid_2 (store_valid), .cpu_request_size_2 (2'd3),
        .cpu_request_master_id_2 (2'd0),
        .cpu_request_rob_index_2 (store_idx),
        .cpu_request_addr_2 (store_addr),
        .cpu_request_store_data_2 (store_data),
        .cpu_request_is_sc_2 (1'b0), .cpu_request_is_amo_2 (1'b0),
        .cpu_request_amo_operation_2 (4'd0),
        .cpu_request_stop_2 (store_stop),
        .cpu_request_valid_3 (1'b0), .cpu_request_is_write_3 (1'b0),
        .cpu_request_master_id_3 (2'd0), .cpu_request_rob_index_3 (3'd0),
        .cpu_request_addr_3 (64'd0), .cpu_request_line_data_3 (512'd0),
        .cpu_request_stop_3 (),
        .cpu_request_pc_0 (64'd0), .cpu_request_pc_1 (64'd0),
        .cpu_request_pc_2 (64'd0), .pf_enable (1'b0),
        .lsu_response_read_enable_0 (1'b1),
        .lsu_response_valid_0 (load_rsp_valid),
        .lsu_response_size_0 (), .lsu_response_master_id_0 (),
        .lsu_response_rob_index_0 (), .lsu_response_data_0 (load_rsp_data),
        .lsu_response_read_enable_1 (1'b1), .lsu_response_valid_1 (),
        .lsu_response_size_1 (), .lsu_response_master_id_1 (),
        .lsu_response_rob_index_1 (), .lsu_response_data_1 (),
        .lsu_response_read_enable_2 (1'b1),
        .lsu_response_valid_2 (store_rsp_valid),
        .lsu_response_is_write_ack_2 (), .lsu_response_size_2 (),
        .lsu_response_master_id_2 (), .lsu_response_rob_index_2 (),
        .lsu_response_data_2 (),
        .lsu_response_read_enable_3 (1'b1), .lsu_response_valid_3 (),
        .lsu_response_is_write_ack_3 (), .lsu_response_master_id_3 (),
        .lsu_response_rob_index_3 (), .lsu_response_data_3 (),
        .l2_error_sticky (), .amo_lock_timeout_sticky (),
        .ecc_correctable_pulse (), .ecc_uncorrectable_sticky (),
        .l1_dcache_req_valid_b0 (req_valid), .l1_dcache_req_b0 (req_packet),
        .s0_dcache_req_ready_b0 (req_ready),
        .l1d_rsp_valid_b0 (rsp_valid), .l1d_rsp_data_b0 (rsp_packet),
        .l1d_rsp_err_b0 (1'b0), .l1d_rsp_ready_b0 (rsp_ready),
        .l1d_snp_valid_b0 (snp_valid), .l1d_snp_data_b0 (snp_packet),
        .l1d_snp_ready_b0 (snp_ready),
        .l1d_ans_valid_b0 (ans_valid), .l1d_ans_data_b0 (ans_packet),
        .l1d_ans_ready_b0 (1'b1),
        .l1_dcache_req_valid_b1 (req_valid_1), .l1_dcache_req_b1 (),
        .s0_dcache_req_ready_b1 (1'b1),
        .l1d_rsp_valid_b1 (1'b0), .l1d_rsp_data_b1 (522'd0),
        .l1d_rsp_err_b1 (1'b0), .l1d_rsp_ready_b1 (),
        .l1d_snp_valid_b1 (1'b0), .l1d_snp_data_b1 (65'd0),
        .l1d_snp_ready_b1 (), .l1d_ans_valid_b1 (), .l1d_ans_data_b1 (),
        .l1d_ans_ready_b1 (1'b1),
        .l1_dcache_req_valid_b2 (req_valid_2), .l1_dcache_req_b2 (),
        .s0_dcache_req_ready_b2 (1'b1),
        .l1d_rsp_valid_b2 (1'b0), .l1d_rsp_data_b2 (522'd0),
        .l1d_rsp_err_b2 (1'b0), .l1d_rsp_ready_b2 (),
        .l1d_snp_valid_b2 (1'b0), .l1d_snp_data_b2 (65'd0),
        .l1d_snp_ready_b2 (), .l1d_ans_valid_b2 (), .l1d_ans_data_b2 (),
        .l1d_ans_ready_b2 (1'b1),
        .l1_dcache_req_valid_b3 (req_valid_3), .l1_dcache_req_b3 (),
        .s0_dcache_req_ready_b3 (1'b1),
        .l1d_rsp_valid_b3 (1'b0), .l1d_rsp_data_b3 (522'd0),
        .l1d_rsp_err_b3 (1'b0), .l1d_rsp_ready_b3 (),
        .l1d_snp_valid_b3 (1'b0), .l1d_snp_data_b3 (65'd0),
        .l1d_snp_ready_b3 (), .l1d_ans_valid_b3 (), .l1d_ans_data_b3 (),
        .l1d_ans_ready_b3 (1'b1)
    );
    reg          coupled = 1'b0;
    reg          ack_freeze = 1'b0;
    reg          req_ready_ctl = 1'b1;
    integer      ack_latency = 3;
    reg  [LINE_BITS-1:0] l2_data  [0:LINES-1];
    reg  [LINE_BITS-1:0] ref_data [0:LINES-1];
    reg          holder    [0:LINES-1];
    reg          handed    [0:LINES-1];
    integer      wb_open   [0:LINES-1];
    integer      read_open [0:LINES-1];
    integer      snp_open  [0:LINES-1];
    integer      wb_count  [0:LINES-1];
    integer      ev_count  [0:LINES-1];
    integer      ans_count [0:LINES-1];
    integer      dirty_count [0:LINES-1];
    reg          ans_dirty [0:LINES-1];
    reg  [5:0]   read_trid [0:QUEUE-1];
    integer      read_line [0:QUEUE-1];
    integer      read_time [0:QUEUE-1];
    integer      read_head = 0;
    integer      read_tail = 0;
    reg  [5:0]   ack_trid  [0:QUEUE-1];
    integer      ack_line  [0:QUEUE-1];
    integer      ack_time  [0:QUEUE-1];
    integer      ack_head = 0;
    integer      ack_tail = 0;
    integer      snq_line  [0:QUEUE-1];
    reg          snq_inv   [0:QUEUE-1];
    integer      snq_head = 0;
    integer      snq_tail = 0;
    reg          sid_open [0:SIDS-1];
    integer      sid_line [0:SIDS-1];
    reg          sid_inv  [0:SIDS-1];
    integer      cycle_cnt = 0;
    integer      errors = 0;
    integer      write_total = 0;
    integer      ans_total = 0;
    integer      store_acks = 0;
    integer      stores_sent = 0;
    integer      load_acks = 0;
    integer      loads_sent = 0;
    reg  [63:0]  load_result = 64'd0;
    reg          walk_done = 1'b0;
    reg          rsp_busy = 1'b0;
    reg          rsp_is_read = 1'b0;
    integer      rsp_line = 0;
    reg          snp_busy = 1'b0;
    reg          stalled;
    integer      line_no;
    integer      sid_no;
    integer      free_sid;
    integer      slot_place;
    assign req_ready = req_ready_ctl && !(coupled && snp_valid && !snp_ready);
    task fail;
        input integer      line;
        input [8*80-1:0]   text;
        begin
            errors = errors + 1;
            if (errors <= 40)
                $display("ERROR cycle %0d line %0d: %0s", cycle_cnt, line,
                         text);
        end
    endtask
    task take_request;
        input [587:0] packet;
        begin
            line_no = (packet[587:524] - BASE) / LINE_STEP;
            if (packet[587:524] < BASE || line_no >= LINES) begin
                fail(-1, "request outside the test lines");
            end else if (!packet[523]) begin
                slot_place = read_tail % QUEUE;
                read_trid[slot_place] = packet[520:515];
                read_line[slot_place] = line_no;
                read_time[slot_place] = cycle_cnt + READ_LATENCY;
                read_tail = read_tail + 1;
                read_open[line_no] = read_open[line_no] + 1;
            end else begin
                slot_place = ack_tail % QUEUE;
                ack_trid[slot_place] = packet[520:515];
                ack_line[slot_place] = line_no;
                ack_time[slot_place] = cycle_cnt + ack_latency;
                ack_tail = ack_tail + 1;
                wb_open[line_no] = wb_open[line_no] + 1;
                write_total = write_total + 1;
                if (!holder[line_no])
                    fail(line_no, "write of a line L1D does not hold");
                if (packet[1]) begin
                    wb_count[line_no] = wb_count[line_no] + 1;
                    if (handed[line_no])
                        fail(line_no, "write-back after a Dirty answer");
                    l2_data[line_no] = packet[514:3];
                end else begin
                    ev_count[line_no] = ev_count[line_no] + 1;
                    if (packet[0])
                        fail(line_no, "evict with Keep = 1");
                end
                if (!packet[0])
                    holder[line_no] = 1'b0;
            end
        end
    endtask
    task take_answer;
        input [515:0] packet;
        begin
            sid_no = packet[2:0];
            if (!sid_open[sid_no]) begin
                fail(-1, "answer with a snoop id that is not open");
            end else begin
                line_no = sid_line[sid_no];
                sid_open[sid_no] = 1'b0;
                snp_open[line_no] = snp_open[line_no] - 1;
                ans_total = ans_total + 1;
                ans_count[line_no] = ans_count[line_no] + 1;
                ans_dirty[line_no] = packet[3];
                if (wb_open[line_no] != 0)
                    fail(line_no, "answer before the write-back ack");
                if (packet[3]) begin
                    dirty_count[line_no] = dirty_count[line_no] + 1;
                    if (packet[515:4] !== ref_data[line_no])
                        fail(line_no, "Dirty answer with old data");
                    l2_data[line_no] = packet[515:4];
                    handed[line_no]  = 1'b1;
                end else if (l2_data[line_no] !== ref_data[line_no]) begin
                    fail(line_no, "Dirty = 0 but L2 has old data (lost)");
                end
                if (sid_inv[sid_no])
                    holder[line_no] = 1'b0;
            end
        end
    endtask
    integer scan_sid;
    always @(posedge clk) begin : l2_model_proc
        if (rst) begin
            rsp_valid <= 1'b0;
            snp_valid <= 1'b0;
        end else begin
            cycle_cnt = cycle_cnt + 1;
            stalled   = coupled && snp_valid && !snp_ready;
            if (req_valid_1 || req_valid_2 || req_valid_3)
                fail(-1, "request on an unused bank port");
            if (ans_valid)
                take_answer(ans_packet);
            if (rsp_valid && rsp_ready) begin
                rsp_busy  = 1'b0;
                rsp_valid <= 1'b0;
                if (rsp_is_read)
                    read_open[rsp_line] = read_open[rsp_line] - 1;
                else
                    wb_open[rsp_line] = wb_open[rsp_line] - 1;
            end
            if (snp_valid && snp_ready) begin
                snp_busy  = 1'b0;
                snp_valid <= 1'b0;
            end
            if (req_valid && req_ready)
                take_request(req_packet);
            if (!rsp_busy && !stalled) begin
                if (ack_head != ack_tail && !ack_freeze &&
                    ack_time[ack_head % QUEUE] <= cycle_cnt) begin
                    rsp_busy    = 1'b1;
                    rsp_is_read = 1'b0;
                    rsp_line    = ack_line[ack_head % QUEUE];
                    rsp_valid   <= 1'b1;
                    rsp_packet  <= {2'b01, ack_trid[ack_head % QUEUE],
                                    512'd0, 2'b00};
                    ack_head = ack_head + 1;
                end else if (read_head != read_tail &&
                             read_time[read_head % QUEUE] <= cycle_cnt &&
                             snp_open[read_line[read_head % QUEUE]] == 0)
                begin
                    rsp_busy    = 1'b1;
                    rsp_is_read = 1'b1;
                    rsp_line    = read_line[read_head % QUEUE];
                    rsp_valid   <= 1'b1;
                    rsp_packet  <= {2'b01, read_trid[read_head % QUEUE],
                                    l2_data[rsp_line], 2'b00};
                    holder[rsp_line] = 1'b1;
                    read_head = read_head + 1;
                end
            end
            free_sid = -1;
            for (scan_sid = SIDS - 1; scan_sid >= 0; scan_sid = scan_sid - 1)
                if (!sid_open[scan_sid]) free_sid = scan_sid;
            if (!snp_busy && snq_head != snq_tail && free_sid >= 0 &&
                read_open[snq_line[snq_head % QUEUE]] == 0) begin
                line_no = snq_line[snq_head % QUEUE];
                snp_busy = 1'b1;
                sid_open[free_sid] = 1'b1;
                sid_line[free_sid] = line_no;
                sid_inv[free_sid]  = snq_inv[snq_head % QUEUE];
                snp_open[line_no]  = snp_open[line_no] + 1;
                snp_valid  <= 1'b1;
                snp_packet <= {line_address(line_no), free_sid[2:0],
                               snq_inv[snq_head % QUEUE] ? 2'b00 : 2'b01};
                snq_head = snq_head + 1;
            end
            if (store_rsp_valid) store_acks = store_acks + 1;
            if (load_rsp_valid) begin
                load_acks   = load_acks + 1;
                load_result = load_rsp_data;
            end
            if (flush_complete || clean_complete) walk_done = 1'b1;
        end
    end
    function [59:0] line_address;
        input integer line;
        reg [63:0] full_address;
        begin
            full_address = BASE + line * LINE_STEP;
            line_address = full_address[59:0];
        end
    endfunction
    wire       probe_snoop_modified;
    wire       probe_slot_pending;
    wire [2:0] probe_slot;
    wire       probe_in_flight;
    assign probe_snoop_modified = dut.g_bank[0].u_bank.u_bank_s2.s2_snp &&
        dut.g_bank[0].u_bank.s2_snp_hit &&
        dut.g_bank[0].u_bank.s2_snp_hands_data;
    assign probe_slot_pending = dut.g_bank[0].u_bank.vc_hit &&
        (dut.g_bank[0].u_bank.vc_hit_slot_state[1:0] == VC_WB_PEND);
    assign probe_slot = dut.g_bank[0].u_bank.vc_hit_slot;
    assign probe_in_flight =
        dut.g_bank[0].u_bank.u_victim_cache.slot_wb_sent[probe_slot] ||
        (dut.g_bank[0].u_bank.u_victim_cache.wb_active &&
         (dut.g_bank[0].u_bank.u_victim_cache.wb_slot == probe_slot));
    always @(negedge clk) begin : probe_proc
        if (!rst && probe_snoop_modified && probe_slot_pending &&
            probe_in_flight)
            fail(-1, "S2 snoop: M line with a write-back in flight");
    end
    integer dump_idx;
    task dump_state;
        begin
            $display("  snoop offered %b taken %b; open snoops:", snp_valid,
                     snp_ready);
            for (dump_idx = 0; dump_idx < SIDS; dump_idx = dump_idx + 1)
                if (sid_open[dump_idx])
                    $display("    id %0d line %0d invalidate %b", dump_idx,
                             sid_line[dump_idx], sid_inv[dump_idx]);
            $display("  walker state %0d, writes without ack %0d",
                     dut.g_bank[0].u_bank.u_maintenance_walker.walk_state,
                     ack_tail - ack_head);
            for (dump_idx = 0; dump_idx < SLOTS; dump_idx = dump_idx + 1)
                $display("    slot %0d state %0d sent %b line %h", dump_idx,
                  dut.g_bank[0].u_bank.u_victim_cache.slot_state[dump_idx],
                  dut.g_bank[0].u_bank.u_victim_cache.slot_wb_sent[dump_idx],
                  dut.g_bank[0].u_bank.u_victim_cache
                      .slot_line_addr[dump_idx]);
        end
    endtask
    task hang;
        input [8*80-1:0] reason;
        begin
            $display("HANG cycle %0d: %0s", cycle_cnt, reason);
            dump_state;
            if (EXPECT_BUG && errors == 0 && ans_total < snq_tail)
                $display("TEST PASSED: case %0d hangs as F1 predicts",
                         `F1_CASE);
            else
                $display("TEST FAILED: case %0d hangs (%0d errors)",
                         `F1_CASE, errors);
            $finish;
            @(negedge clk);
        end
    endtask
    integer waited;
    task idle;
        input integer cycles;
        begin
            repeat (cycles) @(negedge clk);
        end
    endtask
    task store_send;
        input integer      line;
        input integer      word;
        input [63:0]       value;
        begin
            @(negedge clk);
            waited = 0;
            while (store_stop && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (store_stop) hang("a store is never accepted");
            store_valid = 1'b1;
            store_idx   = store_idx + 3'd1;
            store_addr  = BASE + line * LINE_STEP + word * 8;
            store_data  = value;
            ref_data[line][word*64 +: 64] = value;
            handed[line] = 1'b0;
            stores_sent  = stores_sent + 1;
            @(negedge clk);
            store_valid = 1'b0;
        end
    endtask
    task wait_stores;
        begin
            waited = 0;
            while (store_acks != stores_sent && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (store_acks != stores_sent) hang("a store has no answer");
        end
    endtask
    task store;
        input integer      line;
        input integer      word;
        input [63:0]       value;
        begin
            store_send(line, word, value);
            wait_stores;
        end
    endtask
    task load_send;
        input integer      line;
        input integer      word;
        begin
            @(negedge clk);
            waited = 0;
            while (load_stop && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (load_stop) hang("a load is never accepted");
            loads_sent = loads_sent + 1;
            load_valid = 1'b1;
            load_idx   = load_idx + 3'd1;
            load_addr  = BASE + line * LINE_STEP + word * 8;
            @(negedge clk);
            load_valid = 1'b0;
        end
    endtask
    task wait_loads;
        begin
            waited = 0;
            while (load_acks != loads_sent && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (load_acks != loads_sent) hang("a load has no answer");
        end
    endtask
    task load_check;
        input integer      line;
        input integer      word;
        begin
            wait_loads;
            load_send(line, word);
            wait_loads;
            if (load_result !== ref_data[line][word*64 +: 64])
                fail(line, "a load returns old data");
        end
    endtask
    integer fill_line;
    task fill_dirty;
        begin
            for (fill_line = 0; fill_line < ARRAY_LINES;
                 fill_line = fill_line + 1)
                store(fill_line, fill_line % 8,
                      64'hD1A7_0000_0000_0000 + fill_line);
            idle(20);
        end
    endtask
    task snoop_queue;
        input integer line;
        input         invalidate;
        begin
            snq_line[snq_tail % QUEUE] = line;
            snq_inv[snq_tail % QUEUE]  = invalidate;
            snq_tail = snq_tail + 1;
        end
    endtask
    task start_walk;
        input is_flush;
        begin
            @(negedge clk);
            walk_done     = 1'b0;
            flush_request = is_flush;
            clean_request = !is_flush;
            @(negedge clk);
            flush_request = 1'b0;
            clean_request = 1'b0;
        end
    endtask
    task wait_walk;
        begin
            waited = 0;
            while (!walk_done && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (!walk_done) hang("the flush / clean does not finish");
        end
    endtask
    task wait_answers;
        input integer limit;
        begin
            waited = 0;
            while (ans_total != snq_tail && waited < limit) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (ans_total != snq_tail) hang("a snoop is not answered");
        end
    endtask
    task wait_writes;
        input integer from;
        input integer count;
        begin
            waited = 0;
            while (write_total < from + count && waited < LIMIT_LONG) begin
                @(negedge clk);
                waited = waited + 1;
            end
            if (write_total < from + count) begin
                fail(-1, "setup: too few write-backs");
                hang("setup of the case");
            end
        end
    endtask
    integer final_line;
    task final_check;
        begin
            coupled       = 1'b0;
            ack_freeze    = 1'b0;
            req_ready_ctl = 1'b1;
            wait_stores;
            wait_answers(LIMIT_LONG);
            for (final_line = 0; final_line < 8; final_line = final_line + 1)
                load_check(final_line, final_line % 8);
            idle(20);
            start_walk(1'b1);
            wait_walk;
            idle(20);
            for (final_line = 0; final_line < LINES;
                 final_line = final_line + 1) begin
                if (l2_data[final_line] !== ref_data[final_line])
                    fail(final_line, "L2 has old data after the flush");
                if (holder[final_line])
                    fail(final_line, "line left L1D without a report");
                if (wb_open[final_line] != 0 || read_open[final_line] != 0)
                    fail(final_line, "a request is still open");
            end
        end
    endtask
    integer writes_before;
    integer pick_line;
    integer sent_before [0:LINES-1];
    integer unsent_list [0:LINES-1];
    integer unsent_n;
    integer sent_list   [0:LINES-1];
    integer sent_n;
    task block_walk;
        input is_flush;
        begin
            fill_dirty;
            for (pick_line = 0; pick_line < LINES; pick_line = pick_line + 1)
                sent_before[pick_line] = wb_count[pick_line];
            writes_before = write_total;
            ack_freeze = 1'b1;
            start_walk(is_flush);
            wait_writes(writes_before, SLOTS);
            idle(30);
            sent_n   = 0;
            unsent_n = 0;
            for (pick_line = 0; pick_line < ARRAY_LINES;
                 pick_line = pick_line + 1)
                if (wb_count[pick_line] != sent_before[pick_line]) begin
                    sent_list[sent_n] = pick_line;
                    sent_n = sent_n + 1;
                end else begin
                    unsent_list[unsent_n] = pick_line;
                    unsent_n = unsent_n + 1;
                end
            if (sent_n != SLOTS || unsent_n != ARRAY_LINES - SLOTS)
                fail(-1, "setup: not exactly 8 lines in flight");
        end
    endtask
    integer case_idx;
    task case_clean_coupled;
        begin
            block_walk(1'b0);
            coupled = 1'b1;
            snoop_queue(unsent_list[4], 1'b0);
            snoop_queue(unsent_list[5], 1'b1);
            snoop_queue(sent_list[0],   1'b0);
            snoop_queue(unsent_list[6], 1'b1);
            snoop_queue(sent_list[1],   1'b1);
            snoop_queue(40,             1'b1);
            idle(60);
            ack_freeze = 1'b0;
            wait_walk;
            wait_answers(LIMIT_LONG);
        end
    endtask
    task case_clean_frozen;
        begin
            block_walk(1'b0);
            for (case_idx = 3; case_idx < 7; case_idx = case_idx + 1)
                snoop_queue(unsent_list[case_idx], case_idx[0]);
            snoop_queue(40, 1'b1);
            wait_answers(LIMIT_SHORT);
            for (case_idx = 3; case_idx < 7; case_idx = case_idx + 1)
                if (!ans_dirty[unsent_list[case_idx]])
                    fail(unsent_list[case_idx], "M line answered Dirty = 0");
            if (ans_dirty[40]) fail(40, "absent line answered Dirty = 1");
            ack_freeze = 1'b0;
            wait_walk;
        end
    endtask
    integer queued_list [0:SLOTS-1];
    integer queued_n;
    integer slot_no;
    reg [63:0] slot_address;
    task find_queued;
        begin
            queued_n = 0;
            for (slot_no = 0; slot_no < SLOTS; slot_no = slot_no + 1)
                if (dut.g_bank[0].u_bank.u_victim_cache.slot_state[slot_no]
                        == VC_WB_PEND &&
                    !dut.g_bank[0].u_bank.u_victim_cache
                        .slot_wb_sent[slot_no] &&
                    !(dut.g_bank[0].u_bank.u_victim_cache.wb_active &&
                      dut.g_bank[0].u_bank.u_victim_cache.wb_slot
                        == slot_no)) begin
                    slot_address = dut.g_bank[0].u_bank.u_victim_cache
                                      .slot_line_addr[slot_no];
                    slot_address = slot_address << 6;
                    queued_list[queued_n] = (slot_address - BASE) / LINE_STEP;
                    queued_n = queued_n + 1;
                end
        end
    endtask
    integer wb_before [0:LINES-1];
    integer ev_before [0:LINES-1];
    integer want_evicts;
    task case_queued;
        input is_flush;
        begin
            fill_dirty;
            req_ready_ctl = 1'b0;
            start_walk(is_flush);
            idle(200);
            find_queued;
            if (queued_n < 4) begin
                fail(-1, "setup: too few queued write-backs");
                hang("setup of the case");
            end
            if (!is_flush) begin
                store(queued_list[2], 7, 64'h2ED1_0000_0000_0002);
                store(queued_list[3], 7, 64'h2ED1_0000_0000_0003);
            end
            for (case_idx = 0; case_idx < LINES; case_idx = case_idx + 1)
            begin
                wb_before[case_idx] = wb_count[case_idx];
                ev_before[case_idx] = ev_count[case_idx];
            end
            snoop_queue(queued_list[0], 1'b0);
            snoop_queue(queued_list[1], 1'b1);
            snoop_queue(queued_list[2], 1'b0);
            snoop_queue(queued_list[3], 1'b1);
            wait_answers(LIMIT_SHORT);
            for (case_idx = 0; case_idx < 4; case_idx = case_idx + 1)
                if (!ans_dirty[queued_list[case_idx]])
                    fail(queued_list[case_idx],
                         "queued write-back answered Dirty = 0");
            snoop_queue(queued_list[2], 1'b1);
            wait_answers(LIMIT_SHORT);
            if (ans_dirty[queued_list[2]])
                fail(queued_list[2], "second answer again Dirty = 1");
            req_ready_ctl = 1'b1;
            wait_walk;
            idle(20);
            for (case_idx = 0; case_idx < 4; case_idx = case_idx + 1) begin
                want_evicts = (is_flush && case_idx == 0 &&
                               (`L1D_REPORT_CLEAN_EVICT != 0)) ? 1 : 0;
                if (wb_count[queued_list[case_idx]] !=
                    wb_before[queued_list[case_idx]])
                    fail(queued_list[case_idx], "the write-back still left");
                if (ev_count[queued_list[case_idx]] !=
                    ev_before[queued_list[case_idx]] + want_evicts)
                    fail(queued_list[case_idx], "wrong number of evicts");
            end
        end
    endtask
    integer sweep_walk;
    integer sweep_inv;
    integer sweep_delay;
    integer sweep_line;
    integer transfers;
    task sweep;
        input redirty;
        input integer walks;
        begin
            for (sweep_walk = 0; sweep_walk < walks;
                 sweep_walk = sweep_walk + 1)
                for (sweep_inv = 0; sweep_inv < 2; sweep_inv = sweep_inv + 1)
                    for (sweep_delay = 0; sweep_delay < 48;
                         sweep_delay = sweep_delay + 1) begin
                        sweep_line  = (sweep_delay % 3) * SETS;
                        ack_latency = 1 + (sweep_delay % 7);
                        store(0,        1, {32'h5EE0_0000, sweep_delay});
                        store(SETS,     2, {32'h5EE1_0000, sweep_delay});
                        store(2 * SETS, 3, {32'h5EE2_0000, sweep_delay});
                        idle(12);
                        transfers = wb_count[sweep_line] +
                                    dirty_count[sweep_line];
                        start_walk(sweep_walk[0]);
                        idle(sweep_delay);
                        if (redirty)
                            store(sweep_line, 4,
                                  {32'h2ED1_0000, sweep_delay});
                        snoop_queue(sweep_line, sweep_inv[0]);
                        wait_answers(LIMIT_LONG);
                        wait_walk;
                        idle(4);
                        transfers = wb_count[sweep_line] +
                                    dirty_count[sweep_line] - transfers;
                        if (!redirty && transfers != 1)
                            fail(sweep_line, "dirty data not moved once");
                    end
            ack_latency = 3;
        end
    endtask
    task case_in_flight;
        begin
            block_walk(1'b1);
            coupled = 1'b1;
            for (case_idx = 0; case_idx < SLOTS; case_idx = case_idx + 1)
                snoop_queue(sent_list[case_idx], case_idx[0]);
            idle(60);
            ack_freeze = 1'b0;
            wait_walk;
            wait_answers(LIMIT_LONG);
        end
    endtask
    task case_install_waits;
        begin
            fill_dirty;
            writes_before = write_total;
            ack_freeze = 1'b1;
            for (case_idx = 0; case_idx < SLOTS; case_idx = case_idx + 1)
                store(ARRAY_LINES + case_idx, 0,
                      64'hF111_0000_0000_0000 + case_idx);
            wait_writes(writes_before, SLOTS);
            for (case_idx = 0; case_idx < 3; case_idx = case_idx + 1)
                load_send(ARRAY_LINES + SLOTS + case_idx, 0);
            idle(80);
            coupled = 1'b1;
            for (case_idx = 0; case_idx < 3; case_idx = case_idx + 1)
                snoop_queue(ARRAY_LINES + SLOTS + case_idx, case_idx[0]);
            idle(60);
            ack_freeze = 1'b0;
            wait_answers(LIMIT_LONG);
            wait_loads;
        end
    endtask
    integer seed = `SEED;
    integer round;
    integer count_idx;
    task case_random;
        begin
            coupled = 1'b1;
            for (round = 0; round < 60; round = round + 1) begin
                ack_latency = 1 + ({$random(seed)} % 40);
                for (count_idx = 0; count_idx < 10;
                     count_idx = count_idx + 1)
                    store({$random(seed)} % 32, {$random(seed)} % 8,
                          {$random(seed), $random(seed)});
                start_walk(round[0]);
                for (count_idx = 0; count_idx < 14;
                     count_idx = count_idx + 1) begin
                    snoop_queue({$random(seed)} % 32,
                                ({$random(seed)} % 2) == 1);
                    req_ready_ctl = ({$random(seed)} % 3) != 0;
                    idle({$random(seed)} % 16);
                end
                req_ready_ctl = 1'b1;
                wait_walk;
                wait_answers(LIMIT_LONG);
            end
            ack_latency = 3;
        end
    endtask
    integer init_idx;
    integer init_word;
    initial begin : main_proc
        for (init_idx = 0; init_idx < LINES; init_idx = init_idx + 1) begin
            for (init_word = 0; init_word < 8; init_word = init_word + 1)
                l2_data[init_idx][init_word*64 +: 64] =
                    64'hA000_0000_0000_0000 + init_idx * 256 + init_word;
            ref_data[init_idx]    = l2_data[init_idx];
            holder[init_idx]      = 1'b0;
            handed[init_idx]      = 1'b0;
            wb_open[init_idx]     = 0;
            read_open[init_idx]   = 0;
            snp_open[init_idx]    = 0;
            wb_count[init_idx]    = 0;
            ev_count[init_idx]    = 0;
            ans_count[init_idx]   = 0;
            dirty_count[init_idx] = 0;
            ans_dirty[init_idx]   = 1'b0;
        end
        for (init_idx = 0; init_idx < SIDS; init_idx = init_idx + 1) begin
            sid_open[init_idx] = 1'b0;
            sid_line[init_idx] = 0;
            sid_inv[init_idx]  = 1'b0;
        end
        idle(5);
        rst = 1'b0;
        idle(20);
        $display("tb_f1_snoop_deadlock: case %0d, snoop buffer %0d entries",
                 `F1_CASE, `L1D_SNP_BUF_DEPTH);
        case (`F1_CASE)
            1:       case_clean_coupled;
            2:       case_clean_frozen;
            3:       case_queued(1'b0);
            4:       case_queued(1'b1);
            5:       sweep(1'b0, 2);
            6:       sweep(1'b1, 1);
            7:       case_in_flight;
            8:       case_install_waits;
            9:       case_random;
            default: fail(-1, "unknown F1_CASE");
        endcase
        final_check;
        $display("RESULT case %0d: %0d cycles, %0d writes, %0d answers, %0s",
                 `F1_CASE, cycle_cnt, write_total, ans_total,
                 (errors == 0) ? "no error" : "with errors");
        if (EXPECT_BUG)
            $display("TEST FAILED: case %0d did not hang, F1 not reproduced",
                     `F1_CASE);
        else if (errors == 0)
            $display("TEST PASSED: tb_f1_snoop_deadlock case %0d", `F1_CASE);
        else
            $display("TEST FAILED: case %0d, %0d errors", `F1_CASE, errors);
        $finish;
    end
endmodule
`default_nettype wire
