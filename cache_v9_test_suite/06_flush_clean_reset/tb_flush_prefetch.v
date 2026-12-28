`timescale 1ns/1ps
`default_nettype none
`include "l1d_defines.vh"
module tb_flush_prefetch;
    localparam BANKS            = `L1D_NUM_BANKS;
    localparam SETS             = `L1D_SETS;
    localparam WAYS             = `L1D_WAYS;
    localparam LINE_WIDTH       = `L1D_LINE_BYTES * 8;
    localparam ROB_INDEXES      = 8;
    localparam REQ_PACKET_WIDTH = 64 + 1 + 2 + 6 + LINE_WIDTH + 3;
    localparam RSP_PACKET_WIDTH = 2 + 6 + LINE_WIDTH + 2;
    localparam SNP_PACKET_WIDTH = 60 + 3 + 2;
    localparam ANS_PACKET_WIDTH = LINE_WIDTH + 1 + 3;
    localparam DIRTY_LINES      = SETS * WAYS;
    localparam [63:0] FILL_BASE      = 64'h0000_0000_0014_0000;
    localparam [63:0] WAY_STRIDE     = 64'h4000;
    localparam [63:0] SET_STRIDE     = 64'h100;
    localparam [63:0] TRAIN_ADDR_0   = 64'h0000_0000_0009_0840;
    localparam [63:0] TRAIN_ADDR_1   = 64'h0000_0000_0009_0880;
    localparam [63:0] TRAIN_ADDR_2   = 64'h0000_0000_0009_08C0;
    localparam [63:0] TRAIN_PC       = 64'h0000_0000_0000_1000;
    localparam [63:0] STORE_PATTERN  = 64'hAA00_0000_0000_0000;
    localparam [1:0]  SIZE_64_BITS   = 2'd3;
    reg clk;
    reg rst;
    initial clk = 1'b0;
    always #5 clk = ~clk;
    reg [31:0] l2_latency;
    integer    flush_gap;
    integer    phase_timeout;
    reg [31:0] cycle_count;
    always @(posedge clk) cycle_count <= rst ? 32'd0 : cycle_count + 1'b1;
    reg         flush_request;
    reg         pf_enable;
    reg         load_valid;
    reg  [2:0]  load_rob_index;
    reg  [63:0] load_addr;
    reg         store_valid;
    reg  [2:0]  store_rob_index;
    reg  [63:0] store_addr;
    reg  [63:0] store_data;
    wire        load_stop, store_stop;
    wire        flush_complete;
    wire        load_response_valid;
    wire [2:0]  load_response_rob_index;
    wire [63:0] load_response_data;
    wire        store_response_valid;
    wire        store_response_is_write_ack;
    wire [2:0]  store_response_rob_index;
    wire        l2_error_sticky, ecc_uncorrectable_sticky;
    wire [BANKS-1:0]                  l2_req_valid;
    wire [BANKS*REQ_PACKET_WIDTH-1:0] l2_req_packet;
    wire [BANKS-1:0]                  l2_req_nc = {BANKS{1'b0}};
    wire [BANKS-1:0]                  l2_req_ready;
    wire [BANKS-1:0]                  l2_rsp_valid;
    wire [BANKS*RSP_PACKET_WIDTH-1:0] l2_rsp_packet;
    wire [BANKS-1:0]                  l2_rsp_ready;
    wire [BANKS-1:0]                  l2_model_error;
    reg  [63:0]                       probe_line_addr;
    wire [LINE_WIDTH-1:0]             probe_line_data;
    l1d_top dut (
        .clk (clk), .rst (rst),
        .flush_request (flush_request), .clean_request (1'b0), .flush_complete (flush_complete), .clean_complete (),
        .cpu_request_valid_0 (load_valid), .cpu_request_size_0 (SIZE_64_BITS),
        .cpu_request_master_id_0 (2'd0), .cpu_request_rob_index_0 (load_rob_index), .cpu_request_addr_0 (load_addr),
        .cpu_request_is_lr_0 (1'b0), .cpu_request_stop_0 (load_stop),
        .cpu_request_valid_1 (1'b0), .cpu_request_size_1 (SIZE_64_BITS),
        .cpu_request_master_id_1 (2'd0), .cpu_request_rob_index_1 (3'd0), .cpu_request_addr_1 (64'd0),
        .cpu_request_is_lr_1 (1'b0), .cpu_request_stop_1 (),
        .cpu_request_valid_2 (store_valid), .cpu_request_size_2 (SIZE_64_BITS),
        .cpu_request_master_id_2 (2'd0), .cpu_request_rob_index_2 (store_rob_index), .cpu_request_addr_2 (store_addr),
        .cpu_request_store_data_2 (store_data), .cpu_request_is_sc_2 (1'b0), .cpu_request_is_amo_2 (1'b0),
        .cpu_request_amo_operation_2 (4'd0), .cpu_request_stop_2 (store_stop),
        .cpu_request_valid_3 (1'b0), .cpu_request_is_write_3 (1'b0),
        .cpu_request_master_id_3 (2'd0), .cpu_request_rob_index_3 (3'd0), .cpu_request_addr_3 (64'd0),
        .cpu_request_line_data_3 ({LINE_WIDTH{1'b0}}), .cpu_request_stop_3 (),
        .cpu_request_pc_0 (TRAIN_PC), .cpu_request_pc_1 (64'd0), .cpu_request_pc_2 (TRAIN_PC),
        .pf_enable (pf_enable),
        .lsu_response_read_enable_0 (1'b1), .lsu_response_valid_0 (load_response_valid), .lsu_response_size_0 (),
        .lsu_response_master_id_0 (), .lsu_response_rob_index_0 (load_response_rob_index), .lsu_response_data_0 (load_response_data),
        .lsu_response_read_enable_1 (1'b1), .lsu_response_valid_1 (), .lsu_response_size_1 (),
        .lsu_response_master_id_1 (), .lsu_response_rob_index_1 (), .lsu_response_data_1 (),
        .lsu_response_read_enable_2 (1'b1), .lsu_response_valid_2 (store_response_valid),
        .lsu_response_is_write_ack_2 (store_response_is_write_ack), .lsu_response_size_2 (),
        .lsu_response_master_id_2 (), .lsu_response_rob_index_2 (store_response_rob_index), .lsu_response_data_2 (),
        .lsu_response_read_enable_3 (1'b1), .lsu_response_valid_3 (), .lsu_response_is_write_ack_3 (),
        .lsu_response_master_id_3 (), .lsu_response_rob_index_3 (), .lsu_response_data_3 (),
        .l2_error_sticky (l2_error_sticky), .amo_lock_timeout_sticky (), .ecc_correctable_pulse (),
        .ecc_uncorrectable_sticky (ecc_uncorrectable_sticky),
        .l1_dcache_req_valid_b0 (l2_req_valid[0]), .l1_dcache_req_b0 (l2_req_packet[0*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
        .s0_dcache_req_ready_b0 (l2_req_ready[0]),
        .l1d_rsp_valid_b0 (l2_rsp_valid[0]), .l1d_rsp_data_b0 (l2_rsp_packet[0*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b0 (1'b0), .l1d_rsp_ready_b0 (l2_rsp_ready[0]),
        .l1d_snp_valid_b0 (1'b0), .l1d_snp_data_b0 ({SNP_PACKET_WIDTH{1'b0}}), .l1d_snp_ready_b0 (),
        .l1d_ans_valid_b0 (), .l1d_ans_data_b0 (), .l1d_ans_ready_b0 (1'b1),
        .l1_dcache_req_valid_b1 (l2_req_valid[1]), .l1_dcache_req_b1 (l2_req_packet[1*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
        .s0_dcache_req_ready_b1 (l2_req_ready[1]),
        .l1d_rsp_valid_b1 (l2_rsp_valid[1]), .l1d_rsp_data_b1 (l2_rsp_packet[1*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b1 (1'b0), .l1d_rsp_ready_b1 (l2_rsp_ready[1]),
        .l1d_snp_valid_b1 (1'b0), .l1d_snp_data_b1 ({SNP_PACKET_WIDTH{1'b0}}), .l1d_snp_ready_b1 (),
        .l1d_ans_valid_b1 (), .l1d_ans_data_b1 (), .l1d_ans_ready_b1 (1'b1),
        .l1_dcache_req_valid_b2 (l2_req_valid[2]), .l1_dcache_req_b2 (l2_req_packet[2*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
        .s0_dcache_req_ready_b2 (l2_req_ready[2]),
        .l1d_rsp_valid_b2 (l2_rsp_valid[2]), .l1d_rsp_data_b2 (l2_rsp_packet[2*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b2 (1'b0), .l1d_rsp_ready_b2 (l2_rsp_ready[2]),
        .l1d_snp_valid_b2 (1'b0), .l1d_snp_data_b2 ({SNP_PACKET_WIDTH{1'b0}}), .l1d_snp_ready_b2 (),
        .l1d_ans_valid_b2 (), .l1d_ans_data_b2 (), .l1d_ans_ready_b2 (1'b1),
        .l1_dcache_req_valid_b3 (l2_req_valid[3]), .l1_dcache_req_b3 (l2_req_packet[3*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
        .s0_dcache_req_ready_b3 (l2_req_ready[3]),
        .l1d_rsp_valid_b3 (l2_rsp_valid[3]), .l1d_rsp_data_b3 (l2_rsp_packet[3*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b3 (1'b0), .l1d_rsp_ready_b3 (l2_rsp_ready[3]),
        .l1d_snp_valid_b3 (1'b0), .l1d_snp_data_b3 ({SNP_PACKET_WIDTH{1'b0}}), .l1d_snp_ready_b3 (),
        .l1d_ans_valid_b3 (), .l1d_ans_data_b3 (), .l1d_ans_ready_b3 (1'b1)
    );
    genvar port_idx;
    generate
        for (port_idx = 0; port_idx < BANKS; port_idx = port_idx + 1) begin : g_l2
            wire [LINE_WIDTH-1:0] port_probe_data;
            tb_l2_port_model #(.BANK_ID(port_idx), .REQ_PACKET_WIDTH(REQ_PACKET_WIDTH), .RSP_PACKET_WIDTH(RSP_PACKET_WIDTH),
                               .LINE_WIDTH(LINE_WIDTH)) u_l2_port_model (
                .clk             (clk),
                .rst             (rst),
                .latency_cycles  (l2_latency),
                .request_valid   (l2_req_valid[port_idx]),
                .request_packet  (l2_req_packet[port_idx*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
                .request_nc      (l2_req_nc[port_idx]),
                .request_ready   (l2_req_ready[port_idx]),
                .response_valid  (l2_rsp_valid[port_idx]),
                .response_packet (l2_rsp_packet[port_idx*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
                .response_ready  (l2_rsp_ready[port_idx]),
                .probe_line_addr (probe_line_addr),
                .probe_line_data (port_probe_data),
                .model_error     (l2_model_error[port_idx]),
                .read_count      (),
                .write_count     ()
            );
        end
    endgenerate
    assign probe_line_data = g_l2[0].port_probe_data;
    function [63:0] fill_line_addr;
        input integer way_idx;
        input integer set_idx;
        begin
            fill_line_addr = FILL_BASE + way_idx * WAY_STRIDE + set_idx * SET_STRIDE;
        end
    endfunction
    function [63:0] fill_store_data;
        input integer way_idx;
        input integer set_idx;
        begin
            fill_store_data = STORE_PATTERN | (way_idx << 8) | set_idx;
        end
    endfunction
    function [LINE_WIDTH-1:0] initial_line;
        input [63:0] line_byte_addr;
        integer word_idx;
        begin
            for (word_idx = 0; word_idx < LINE_WIDTH / 64; word_idx = word_idx + 1)
                initial_line[word_idx*64 +: 64] = {16'hC0DE, word_idx[7:0], line_byte_addr[39:6], 6'd0};
        end
    endfunction
    integer error_count;
    integer hints_during_walk;
    integer write_back_count [0:DIRTY_LINES-1];
    integer other_write_backs;
    integer bank_valid_lines    [0:BANKS-1];
    integer bank_modified_lines [0:BANKS-1];
    reg     walk_done_seen         [0:BANKS-1];
    integer valid_lines_after_walk [0:BANKS-1];
    reg     vc_empty_after_walk    [0:BANKS-1];
    reg     snapshot_request;
    reg     flush_snapshot_taken;
    wire [63:0] port0_request_addr = l2_req_packet[0*REQ_PACKET_WIDTH + REQ_PACKET_WIDTH - 64 +: 64];
    wire        port0_request_is_write = l2_req_packet[0*REQ_PACKET_WIDTH + REQ_PACKET_WIDTH - 65];
    wire        port0_request_is_dirty = l2_req_packet[0*REQ_PACKET_WIDTH + 1];
    reg  [63:0] written_offset;
    always @(posedge clk) begin
        if (!rst && l2_req_valid[0] && l2_req_ready[0] && port0_request_is_write && port0_request_is_dirty) begin
            written_offset = port0_request_addr - FILL_BASE;
            if ((port0_request_addr >= FILL_BASE) && (written_offset < WAYS * WAY_STRIDE) && (written_offset[7:0] == 8'd0))
                write_back_count[written_offset[15:14] * SETS + written_offset[13:8]] =
                    write_back_count[written_offset[15:14] * SETS + written_offset[13:8]] + 1;
            else
                other_write_backs = other_write_backs + 1;
        end
    end
    genvar monitor_bank;
    generate
        for (monitor_bank = 0; monitor_bank < BANKS; monitor_bank = monitor_bank + 1) begin : g_monitor
            wire       vc_insert_valid = dut.g_bank[monitor_bank].u_bank.u_victim_cache.insert_valid;
            wire [7:0] vc_insert_slot  = dut.g_bank[monitor_bank].u_bank.u_victim_cache.insert_slot_onehot;
            wire       walk_busy       = dut.g_bank[monitor_bank].u_bank.u_maintenance_walker.maintenance_busy;
            wire       prefetch_issue  = dut.g_bank[monitor_bank].u_bank.u_bank_s0.pf_issue;
            wire       prefetch_offer  = dut.g_bank[monitor_bank].u_bank.prefetch_request_valid;
            wire       vc_all_free     = dut.g_bank[monitor_bank].u_bank.vc_empty;
            wire       walk_done       = dut.g_bank[monitor_bank].u_bank.u_maintenance_walker.maintenance_done;
            reg        inserted_last_cycle;
            reg  [7:0] slot_inserted_last_cycle;
            reg  [2*WAYS-1:0] set_states;
            integer    state_set_idx;
            integer    state_way_idx;
            always @(posedge clk) begin
                if (rst) begin
                    inserted_last_cycle <= 1'b0;
                end else begin
                    if (vc_insert_valid && inserted_last_cycle && (vc_insert_slot == slot_inserted_last_cycle)) begin
                        $display("ERROR: cycle %0d bank %0d victim slot %0d inserted in two consecutive cycles (overwrite)",
                                 cycle_count, monitor_bank, vc_insert_slot);
                        error_count = error_count + 1;
                    end
                    if (prefetch_issue && walk_busy) begin
                        $display("ERROR: cycle %0d bank %0d a prefetch issued while the flush walk runs", cycle_count, monitor_bank);
                        error_count = error_count + 1;
                    end
                    if ((monitor_bank == 0) && prefetch_offer && walk_busy) hints_during_walk = hints_during_walk + 1;
                    inserted_last_cycle      <= vc_insert_valid;
                    slot_inserted_last_cycle <= vc_insert_slot;
                end
                if (snapshot_request || walk_done || flush_complete) begin
                    bank_valid_lines[monitor_bank]    = 0;
                    bank_modified_lines[monitor_bank] = 0;
                    for (state_set_idx = 0; state_set_idx < SETS; state_set_idx = state_set_idx + 1) begin
                        set_states = dut.g_bank[monitor_bank].u_bank.u_bank_s1.u_meta.states[state_set_idx];
                        for (state_way_idx = 0; state_way_idx < WAYS; state_way_idx = state_way_idx + 1) begin
                            if (set_states[2*state_way_idx +: 2] != 2'd0)
                                bank_valid_lines[monitor_bank] = bank_valid_lines[monitor_bank] + 1;
                            if (set_states[2*state_way_idx +: 2] == 2'd3)
                                bank_modified_lines[monitor_bank] = bank_modified_lines[monitor_bank] + 1;
                        end
                    end
                    if (walk_done && !rst) begin
                        walk_done_seen[monitor_bank]          = 1'b1;
                        valid_lines_after_walk[monitor_bank]  = bank_valid_lines[monitor_bank];
                        vc_empty_after_walk[monitor_bank]     = vc_all_free;
                    end
                end
            end
        end
    endgenerate
    always @(posedge clk) if (flush_complete) flush_snapshot_taken <= 1'b1;
    reg [ROB_INDEXES-1:0] store_rob_busy;
    reg [ROB_INDEXES-1:0] load_rob_busy;
    reg [63:0]            load_expected [0:ROB_INDEXES-1];
    integer               store_acks;
    integer               load_answers;
    always @(posedge clk) begin
        if (rst) begin
            store_acks   = 0;
            load_answers = 0;
        end else begin
            if (store_response_valid) begin
                if (!store_response_is_write_ack) begin
                    $display("ERROR: port 2 answer that is not a store acknowledge");
                    error_count = error_count + 1;
                end
                store_rob_busy[store_response_rob_index] = 1'b0;
                store_acks = store_acks + 1;
            end
            if (load_response_valid) begin
                if (load_response_data !== load_expected[load_response_rob_index]) begin
                    $display("ERROR: load ROB %0d returned %h, expected %h", load_response_rob_index, load_response_data,
                             load_expected[load_response_rob_index]);
                    error_count = error_count + 1;
                end
                load_rob_busy[load_response_rob_index] = 1'b0;
                load_answers = load_answers + 1;
            end
        end
    end
    task send_store;
        input [63:0] addr;
        input [63:0] data;
        integer wait_cycles;
        integer free_idx;
        integer rob_idx;
        begin
            wait_cycles = 0;
            free_idx    = -1;
            while (free_idx < 0) begin
                for (rob_idx = ROB_INDEXES - 1; rob_idx >= 0; rob_idx = rob_idx - 1)
                    if (!store_rob_busy[rob_idx]) free_idx = rob_idx;
                if ((free_idx >= 0) && store_stop) free_idx = -1;
                if (free_idx < 0) begin
                    wait_cycles = wait_cycles + 1;
                    if (wait_cycles > phase_timeout) begin
                        $display("ERROR: timeout waiting to send a store");
                        error_count = error_count + 1;
                        finish_test;
                    end
                    @(negedge clk);
                end
            end
            store_valid     = 1'b1;
            store_rob_index = free_idx;
            store_addr      = addr;
            store_data      = data;
            store_rob_busy[free_idx] = 1'b1;
            @(negedge clk);
            store_valid     = 1'b0;
        end
    endtask
    task send_load;
        input [63:0] addr;
        input [2:0]  rob_index;
        integer wait_cycles;
        reg [LINE_WIDTH-1:0] expected_line;
        begin
            wait_cycles = 0;
            while (load_stop) begin
                wait_cycles = wait_cycles + 1;
                if (wait_cycles > phase_timeout) begin
                    $display("ERROR: timeout waiting to send a load");
                    error_count = error_count + 1;
                    finish_test;
                end
                @(negedge clk);
            end
            expected_line            = initial_line(addr);
            load_expected[rob_index] = expected_line[63:0];
            load_rob_busy[rob_index] = 1'b1;
            load_valid     = 1'b1;
            load_rob_index = rob_index;
            load_addr      = addr;
            @(negedge clk);
            load_valid     = 1'b0;
        end
    endtask
    task finish_test;
        begin
            if (error_count == 0) $display("TEST PASSED (L2 latency %0d, flush gap %0d)", l2_latency, flush_gap);
            else                  $display("TEST FAILED (%0d error(s), L2 latency %0d, flush gap %0d)", error_count, l2_latency, flush_gap);
            $finish;
        end
    endtask
    integer way_idx;
    integer set_idx;
    integer wait_cycles;
    integer flush_start_cycle;
    integer bank_idx;
    integer line_idx;
    reg [LINE_WIDTH-1:0] expected_line;
    initial begin
        if (!$value$plusargs("L2_LATENCY=%d", l2_latency)) l2_latency = 32'd4;
        if (!$value$plusargs("FLUSH_GAP=%d", flush_gap))   flush_gap = 0;
        if (!$value$plusargs("TIMEOUT=%d", phase_timeout)) phase_timeout = 200000;
        if (l2_latency < 1) l2_latency = 32'd1;
        $display("tb_flush_prefetch: L2 latency %0d, flush gap %0d", l2_latency, flush_gap);
        error_count = 0;  hints_during_walk = 0;  other_write_backs = 0;
        for (line_idx = 0; line_idx < DIRTY_LINES; line_idx = line_idx + 1) write_back_count[line_idx] = 0;
        store_rob_busy = {ROB_INDEXES{1'b0}};
        load_rob_busy  = {ROB_INDEXES{1'b0}};
        flush_request = 1'b0;  pf_enable = 1'b0;  snapshot_request = 1'b0;  flush_snapshot_taken = 1'b0;
        for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1) begin
            walk_done_seen[bank_idx]         = 1'b0;
            valid_lines_after_walk[bank_idx] = 0;
            vc_empty_after_walk[bank_idx]    = 1'b0;
        end
        load_valid = 1'b0;  load_rob_index = 3'd0;  load_addr = 64'd0;
        store_valid = 1'b0;  store_rob_index = 3'd0;  store_addr = 64'd0;  store_data = 64'd0;
        probe_line_addr = 64'd0;
        rst = 1'b1;
        repeat (10) @(negedge clk);
        rst = 1'b0;
        repeat (10) @(negedge clk);
        for (way_idx = 0; way_idx < WAYS; way_idx = way_idx + 1)
            for (set_idx = 0; set_idx < SETS; set_idx = set_idx + 1)
                send_store(fill_line_addr(way_idx, set_idx), fill_store_data(way_idx, set_idx));
        wait_cycles = 0;
        while ((store_acks < DIRTY_LINES) && (wait_cycles < phase_timeout)) begin
            wait_cycles = wait_cycles + 1;
            @(negedge clk);
        end
        if (store_acks < DIRTY_LINES) begin
            $display("ERROR: only %0d of %0d stores acknowledged", store_acks, DIRTY_LINES);
            error_count = error_count + 1;
            finish_test;
        end
        repeat (50) @(negedge clk);
        snapshot_request = 1'b1;
        @(negedge clk);
        snapshot_request = 1'b0;
        $display("INFO: cycle %0d, before the flush: bank 0 holds %0d valid lines, %0d dirty (expect %0d)",
                 cycle_count, bank_valid_lines[0], bank_modified_lines[0], DIRTY_LINES);
        pf_enable = 1'b1;
        repeat (2) @(negedge clk);
        send_load(TRAIN_ADDR_0, 3'd0);
        send_load(TRAIN_ADDR_1, 3'd1);
        send_load(TRAIN_ADDR_2, 3'd2);
        repeat (flush_gap) @(negedge clk);
        flush_request = 1'b1;
        flush_start_cycle = cycle_count;
        @(negedge clk);
        flush_request = 1'b0;
        wait_cycles = 0;
        while (!flush_snapshot_taken && (wait_cycles < phase_timeout)) begin
            wait_cycles = wait_cycles + 1;
            @(negedge clk);
        end
        if (!flush_snapshot_taken) begin
            $display("ERROR: flush_complete not seen within %0d cycles", phase_timeout);
            error_count = error_count + 1;
            finish_test;
        end
        $display("INFO: flush finished after %0d cycles; prefetch hints offered to bank 0 during its walk: %0d",
                 cycle_count - flush_start_cycle, hints_during_walk);
        for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1) begin
            if (!walk_done_seen[bank_idx]) begin
                $display("ERROR: bank %0d: no walk-done pulse seen", bank_idx);
                error_count = error_count + 1;
            end else begin
                if (valid_lines_after_walk[bank_idx] != 0) begin
                    $display("ERROR: bank %0d holds %0d valid line(s) when its flush walk ends", bank_idx,
                             valid_lines_after_walk[bank_idx]);
                    error_count = error_count + 1;
                end
                if (!vc_empty_after_walk[bank_idx]) begin
                    $display("ERROR: bank %0d victim cache not empty when its flush walk ends", bank_idx);
                    error_count = error_count + 1;
                end
            end
            if (bank_valid_lines[bank_idx] != 0)
                $display("INFO: bank %0d holds %0d valid line(s) at flush_complete (clean prefetches booked after its own walk)",
                         bank_idx, bank_valid_lines[bank_idx]);
        end
        for (way_idx = 0; way_idx < WAYS; way_idx = way_idx + 1)
            for (set_idx = 0; set_idx < SETS; set_idx = set_idx + 1) begin
                probe_line_addr = fill_line_addr(way_idx, set_idx);
                #1;
                expected_line        = initial_line(probe_line_addr);
                expected_line[63:0]  = fill_store_data(way_idx, set_idx);
                if (probe_line_data !== expected_line) begin
                    $display("ERROR: line %h (way %0d, set %0d) in memory: word 0 = %h, expected %h (STORE LOST)",
                             probe_line_addr, way_idx, set_idx, probe_line_data[63:0], expected_line[63:0]);
                    error_count = error_count + 1;
                end
                if (write_back_count[way_idx * SETS + set_idx] != 1) begin
                    $display("ERROR: line %h written back %0d times (expect 1)", probe_line_addr,
                             write_back_count[way_idx * SETS + set_idx]);
                    error_count = error_count + 1;
                end
            end
        if (other_write_backs != 0) begin
            $display("ERROR: %0d write-back(s) of lines that were never stored to", other_write_backs);
            error_count = error_count + 1;
        end
        if (load_rob_busy != {ROB_INDEXES{1'b0}}) begin
            $display("ERROR: a training load got no answer");
            error_count = error_count + 1;
        end
        if (l2_error_sticky || ecc_uncorrectable_sticky || (|l2_model_error)) begin
            $display("ERROR: error flag: l2_error %0d, ecc_uncorrectable %0d, L2 model %b", l2_error_sticky,
                     ecc_uncorrectable_sticky, l2_model_error);
            error_count = error_count + 1;
        end
        finish_test;
    end
endmodule
`default_nettype wire
