`timescale 1ns/1ps
`default_nettype none
`ifndef PHASES
`define PHASES 24
`endif
`ifndef PHASE_CYCLES
`define PHASE_CYCLES 600
`endif
`ifndef SEED
`define SEED 1
`endif
`ifndef NC_DEV
`define NC_DEV 1
`endif
`ifndef VERBOSE
`define VERBOSE 0
`endif
module tb_l1d_mmio_top;
    localparam LINES     = 768;
    localparam SETS      = 16;
    localparam [63:0] POOL_BASE = 64'h8000_0000;
    localparam [63:0] NC_BASE   = 64'h1_0000_0000;
    localparam K_LD = 0, K_ST = 1, K_LR = 2, K_SC = 3, K_AMO = 4,
               K_VLD = 5, K_VST = 6;
    localparam FIFO      = 4096;
    localparam LIMIT     = 20000;
    localparam [0:0] NC_DEV_BIT = `NC_DEV;
    reg          clk = 1'b0;
    reg          rst = 1'b1;
    always #5 clk = ~clk;
    reg          flush_request = 1'b0, clean_request = 1'b0;
    wire         flush_complete, clean_complete;
    reg          pf_enable = 1'b0;
    reg  [3:0]   req_valid = 4'd0;
    reg  [3:0]   req_cacheable = 4'd0;
    reg  [7:0]   req_size = 8'd0;
    reg  [7:0]   req_mid = 8'd0;
    reg  [11:0]  req_idx = 12'd0;
    reg  [255:0] req_addr = 256'd0;
    reg  [255:0] req_pc = 256'd0;
    reg  [1:0]   req_is_lr = 2'd0;
    reg  [63:0]  req_store_data = 64'd0;
    reg          req_is_sc = 1'b0, req_is_amo = 1'b0;
    reg  [3:0]   req_amo_op = 4'd0;
    reg          req_vec_write = 1'b0;
    reg  [511:0] req_vec_data = 512'd0;
    wire [3:0]   stop;
    reg  [3:0]   rsp_take = 4'd0;
    wire [3:0]   rsp_valid;
    wire [7:0]   rsp_size;
    wire [7:0]   rsp_mid;
    wire [11:0]  rsp_idx;
    wire [3:0]   rsp_ack;
    wire [2047:0] rsp_data;
    wire [63:0]  rsp_data_0, rsp_data_1, rsp_data_2;
    wire [511:0] rsp_data_3;
    assign rsp_data = {rsp_data_3, 448'd0, rsp_data_2, 448'd0, rsp_data_1,
                       448'd0, rsp_data_0};
    assign rsp_ack[1:0]  = 2'b00;
    assign rsp_size[7:6] = 2'b11;
    wire         l2_error, amo_timeout, ecc_fixed, ecc_bad;
    wire         l2_req_valid, l2_req_nc, l2_req_ready;
    wire [587:0] l2_req;
    wire [63:0]  l2_req_mask;
    wire         l2_rsp_valid, l2_rsp_ready;
    wire [521:0] l2_rsp_data;
    wire         l2_snp_ready, l2_ans_valid;
    wire [515:0] l2_ans_data;
    wire [31:0]  l2_errors;
    wire         mmio_req_valid, mmio_req_ready, mmio_rsp_valid, mmio_rsp_ready;
    wire [137:0] mmio_req;
    wire [72:0]  mmio_rsp;
    wire         nc_unsupported, mmio_error, mmio_protocol_err;
    reg  [6:0]   ready_percent = 7'd100;
    reg          stray_go = 1'b0;
    wire [31:0]  bridge_errors, bridge_requests, bridge_stalls;
    l1d_mmio_top #(
        .SETS (SETS), .NC_IS_DEVICE (NC_DEV_BIT)
    ) dut (
        .clk (clk), .rst (rst),
        .flush_request (flush_request), .clean_request (clean_request),
        .flush_complete (flush_complete), .clean_complete (clean_complete),
        .cpu_request_valid_0 (req_valid[0]),
        .cpu_request_cacheable_0 (req_cacheable[0]),
        .cpu_request_size_0 (req_size[1:0]),
        .cpu_request_master_id_0 (req_mid[1:0]),
        .cpu_request_rob_index_0 (req_idx[2:0]),
        .cpu_request_addr_0 (req_addr[63:0]),
        .cpu_request_is_lr_0 (req_is_lr[0]),
        .cpu_request_stop_0 (stop[0]),
        .cpu_request_valid_1 (req_valid[1]),
        .cpu_request_cacheable_1 (req_cacheable[1]),
        .cpu_request_size_1 (req_size[3:2]),
        .cpu_request_master_id_1 (req_mid[3:2]),
        .cpu_request_rob_index_1 (req_idx[5:3]),
        .cpu_request_addr_1 (req_addr[127:64]),
        .cpu_request_is_lr_1 (req_is_lr[1]),
        .cpu_request_stop_1 (stop[1]),
        .cpu_request_valid_2 (req_valid[2]),
        .cpu_request_cacheable_2 (req_cacheable[2]),
        .cpu_request_size_2 (req_size[5:4]),
        .cpu_request_master_id_2 (req_mid[5:4]),
        .cpu_request_rob_index_2 (req_idx[8:6]),
        .cpu_request_addr_2 (req_addr[191:128]),
        .cpu_request_store_data_2 (req_store_data),
        .cpu_request_is_sc_2 (req_is_sc),
        .cpu_request_is_amo_2 (req_is_amo),
        .cpu_request_amo_operation_2 (req_amo_op),
        .cpu_request_stop_2 (stop[2]),
        .cpu_request_valid_3 (req_valid[3]),
        .cpu_request_cacheable_3 (req_cacheable[3]),
        .cpu_request_is_write_3 (req_vec_write),
        .cpu_request_master_id_3 (req_mid[7:6]),
        .cpu_request_rob_index_3 (req_idx[11:9]),
        .cpu_request_addr_3 (req_addr[255:192]),
        .cpu_request_line_data_3 (req_vec_data),
        .cpu_request_stop_3 (stop[3]),
        .cpu_request_pc_0 (req_pc[63:0]),
        .cpu_request_pc_1 (req_pc[127:64]),
        .cpu_request_pc_2 (req_pc[191:128]),
        .pf_enable (pf_enable),
        .lsu_response_read_enable_0 (rsp_take[0]),
        .lsu_response_valid_0 (rsp_valid[0]),
        .lsu_response_size_0 (rsp_size[1:0]),
        .lsu_response_master_id_0 (rsp_mid[1:0]),
        .lsu_response_rob_index_0 (rsp_idx[2:0]),
        .lsu_response_data_0 (rsp_data_0),
        .lsu_response_read_enable_1 (rsp_take[1]),
        .lsu_response_valid_1 (rsp_valid[1]),
        .lsu_response_size_1 (rsp_size[3:2]),
        .lsu_response_master_id_1 (rsp_mid[3:2]),
        .lsu_response_rob_index_1 (rsp_idx[5:3]),
        .lsu_response_data_1 (rsp_data_1),
        .lsu_response_read_enable_2 (rsp_take[2]),
        .lsu_response_valid_2 (rsp_valid[2]),
        .lsu_response_is_write_ack_2 (rsp_ack[2]),
        .lsu_response_size_2 (rsp_size[5:4]),
        .lsu_response_master_id_2 (rsp_mid[5:4]),
        .lsu_response_rob_index_2 (rsp_idx[8:6]),
        .lsu_response_data_2 (rsp_data_2),
        .lsu_response_read_enable_3 (rsp_take[3]),
        .lsu_response_valid_3 (rsp_valid[3]),
        .lsu_response_is_write_ack_3 (rsp_ack[3]),
        .lsu_response_master_id_3 (rsp_mid[7:6]),
        .lsu_response_rob_index_3 (rsp_idx[11:9]),
        .lsu_response_data_3 (rsp_data_3),
        .l2_error_sticky (l2_error),
        .amo_lock_timeout_sticky (amo_timeout),
        .ecc_correctable_pulse (ecc_fixed),
        .ecc_uncorrectable_sticky (ecc_bad),
        .l2_req_valid (l2_req_valid), .l2_req (l2_req),
        .l2_req_nc (l2_req_nc), .l2_req_mask (l2_req_mask),
        .l2_req_ready (l2_req_ready),
        .l2_rsp_valid (l2_rsp_valid), .l2_rsp_data (l2_rsp_data),
        .l2_rsp_err (1'b0), .l2_rsp_ready (l2_rsp_ready),
        .l2_snp_valid (1'b0), .l2_snp_data (65'd0),
        .l2_snp_ready (l2_snp_ready),
        .l2_ans_valid (l2_ans_valid), .l2_ans_data (l2_ans_data),
        .l2_ans_ready (1'b1),
        .mmio_req_valid (mmio_req_valid), .mmio_req (mmio_req),
        .mmio_req_ready (mmio_req_ready),
        .mmio_rsp_valid (mmio_rsp_valid), .mmio_rsp (mmio_rsp),
        .mmio_rsp_ready (mmio_rsp_ready),
        .nc_unsupported_sticky (nc_unsupported),
        .mmio_error_sticky (mmio_error),
        .mmio_protocol_err_sticky (mmio_protocol_err)
    );
    mmio_bridge_model #(
        .EXPECT_DEV (NC_DEV_BIT)
    ) u_bridge (
        .clk (clk), .rst (rst),
        .mmio_req_valid (mmio_req_valid), .mmio_req (mmio_req),
        .mmio_req_ready (mmio_req_ready),
        .mmio_rsp_valid (mmio_rsp_valid), .mmio_rsp (mmio_rsp),
        .mmio_rsp_ready (mmio_rsp_ready),
        .ready_percent (ready_percent), .stray_go (stray_go),
        .error_count (bridge_errors), .request_count (bridge_requests),
        .stall_count (bridge_stalls)
    );
    l2_line_model #(
        .LINES (LINES), .POOL_BASE (POOL_BASE)
    ) u_l2 (
        .clk (clk), .rst (rst),
        .l2_req_valid (l2_req_valid), .l2_req (l2_req),
        .l2_req_ready (l2_req_ready),
        .l2_rsp_valid (l2_rsp_valid), .l2_rsp_data (l2_rsp_data),
        .l2_rsp_ready (l2_rsp_ready), .error_count (l2_errors)
    );
    reg  [511:0] ref_line [0:LINES-1];
    reg  [63:0]  ref_dev  [0:1023];
    reg  [31:0]  e_open;
    reg          e_nc    [0:31];
    integer      e_kind  [0:31];
    reg  [511:0] e_data  [0:31];
    reg          e_ack   [0:31];
    reg  [1:0]   e_size  [0:31];
    reg  [1:0]   e_mid   [0:31];
    integer      e_seq   [0:31];
    reg  [137:0] exp_req [0:FIFO-1];
    integer      exp_wr, exp_rd;
    integer      nc_sent, nc_done;
    integer      open_cacheable;
    integer      errors, answers, quiet_cycles, cycle;
    integer      seed;
    reg          maint_busy;
    reg  [3:0]   last_held;
    reg  [2047:0] last_data;
    reg  [27:0]  last_info;
    wire [27:0]  now_info = {rsp_size, rsp_mid, rsp_idx};
    reg          drive_on;
    integer      send_pct, nc_pct, take_pct, late_pct;
    reg          dir_go;
    integer      dir_port, dir_kind, dir_size, dir_idx;
    reg          dir_nc;
    reg  [63:0]  dir_addr, dir_data;
    reg  [3:0]   stop_before;
    integer      cyc_line [0:3];
    reg          cyc_write [0:3];
    integer      cov_nc4, cov_late_nc, cov_late_c, cov_mix, cov_err01,
                 cov_err10, cov_held_nc, cov_flush_nc, cov_ref_lr, cov_ref_sc,
                 cov_ref_amo, cov_ref_vec, cov_ref_align, cov_ref_high,
                 cov_c_amo, cov_vec;
    function [511:0] first_line;
        input integer number;
        integer       word;
        begin
            for (word = 0; word < 8; word = word + 1) begin
                first_line[word*64 +: 64] =
                    {number[15:0], 8'hC0 + word[7:0], 8'h5A,
                     (number[31:0] * 32'd2654435761) ^ (word[31:0] * 32'h11111111)};
            end
        end
    endfunction
    function [63:0] first_value;
        input integer word;
        begin
            first_value = {32'hD0000000 + word[31:0], 32'h11223344 ^ (word[31:0] * 32'h01010101)};
        end
    endfunction
    function [63:0] size_mask;
        input [1:0] size;
        begin
            case (size)
                2'd0:    size_mask = 64'h0000_0000_0000_00FF;
                2'd1:    size_mask = 64'h0000_0000_0000_FFFF;
                2'd2:    size_mask = 64'h0000_0000_FFFF_FFFF;
                default: size_mask = 64'hFFFF_FFFF_FFFF_FFFF;
            endcase
        end
    endfunction
    task rnd;
        input  integer limit;
        output integer value;
        begin
            value = {$random(seed)} % limit;
        end
    endtask
    task fail;
        input [8*48-1:0] text;
        input integer    port;
        begin
            errors = errors + 1;
            $display("ERROR %0t port %0d: %0s", $time, port, text);
            if (errors > 20) begin
                $display("TEST FAILED (%0d errors, stopped)", errors);
                $finish;
            end
        end
    endtask
    integer      s_entry, s_line, s_off, s_word;
    reg          s_write, s_legal;
    reg  [63:0]  s_mask, s_old, s_new, s_lane_data;
    reg  [511:0] s_wide;
    reg  [1:0]   s_mid;
    reg  [1:0]   s_size;
    integer      s_rand;
    task send;
        input integer    port;
        input integer    index;
        input integer    kind;
        input            nc;
        input integer    size_in;
        input [63:0]     addr;
        input [63:0]     data;
        begin
            s_size  = (port == 3) ? 2'd3 : size_in[1:0];
            s_entry = port * 8 + index;
            s_write = (kind == K_ST) || (kind == K_SC) || (kind == K_AMO)
                      || (kind == K_VST);
            s_mask  = size_mask(s_size);
            rnd(2, s_rand);
            s_mid   = s_rand[1:0];
            if (e_open[s_entry]) begin
                fail("testbench reuses an open ROB index", port);
            end
            req_valid[port]          = 1'b1;
            req_cacheable[port]      = !nc;
            req_size[port*2 +: 2]    = s_size;
            req_mid[port*2 +: 2]     = s_mid;
            req_idx[port*3 +: 3]     = index[2:0];
            req_addr[port*64 +: 64]  = addr;
            rnd(16, s_rand);
            req_pc[port*64 +: 64]    = 64'h4000 + s_rand * 4;
            if (port < 2) begin
                req_is_lr[port] = (kind == K_LR);
            end
            if (port == 2) begin
                req_store_data = data;
                req_is_sc      = (kind == K_SC);
                req_is_amo     = (kind == K_AMO);
                req_amo_op     = 4'd1;
            end
            if (port == 3) begin
                req_vec_write = s_write;
                req_vec_data  = {8{data}} ^ {512'h7766554433221100};
            end
            e_open[s_entry] = 1'b1;
            e_nc[s_entry]   = nc;
            e_kind[s_entry] = kind;
            e_size[s_entry] = s_size;
            e_mid[s_entry]  = s_mid;
            e_ack[s_entry]  = s_write && (kind != K_AMO);
            e_data[s_entry] = 512'd0;
            if (!nc) begin
                open_cacheable = open_cacheable + 1;
                s_line = (addr - POOL_BASE) >> 6;
                s_off  = addr[5:0];
                s_wide = ref_line[s_line];
                if (kind == K_VLD) begin
                    e_data[s_entry] = s_wide;
                    cov_vec = cov_vec + 1;
                end else if (kind == K_VST) begin
                    ref_line[s_line] = req_vec_data;
                    cov_vec = cov_vec + 1;
                end else begin
                    s_old = (s_wide >> (s_off * 8));
                    s_old = s_old & s_mask;
                    s_new = data & s_mask;
                    if (kind == K_AMO) begin
                        s_new = (s_old + data) & s_mask;
                        cov_c_amo = cov_c_amo + 1;
                    end
                    if (s_write) begin
                        s_wide = s_wide & ~({448'd0, s_mask} << (s_off * 8));
                        s_wide = s_wide | ({448'd0, s_new} << (s_off * 8));
                        ref_line[s_line] = s_wide;
                    end
                    if (kind == K_LD || kind == K_LR || kind == K_AMO) begin
                        e_data[s_entry] = {448'd0, s_old};
                    end
                end
            end else begin
                e_seq[s_entry] = nc_sent;
                nc_sent = nc_sent + 1;
                s_legal = (kind == K_LD || kind == K_ST)
                          && (addr[63:52] == 12'd0)
                          && ((addr % (64'd1 << s_size)) == 64'd0);
                if (!s_legal) begin
                    e_data[s_entry] = (kind == K_SC) ? 512'd1 : 512'd0;
                    if (kind == K_LR)       cov_ref_lr  = cov_ref_lr + 1;
                    else if (kind == K_SC)  cov_ref_sc  = cov_ref_sc + 1;
                    else if (kind == K_AMO) cov_ref_amo = cov_ref_amo + 1;
                    else if (port == 3)     cov_ref_vec = cov_ref_vec + 1;
                    else if (addr[63:52] != 12'd0) cov_ref_high = cov_ref_high + 1;
                    else                    cov_ref_align = cov_ref_align + 1;
                end else begin
                    s_off  = addr[2:0];
                    s_word = {22'd0, addr[13], addr[11:3]};
                    s_lane_data = s_write ? ((data & s_mask) << (s_off * 8))
                                          : 64'd0;
                    exp_req[exp_wr % FIFO] = {addr, s_write, s_size, NC_DEV_BIT, 1'b0,
                                              port[1:0], index[2:0], s_lane_data};
                    exp_wr = exp_wr + 1;
                    if (addr[11:8] == 4'hE) begin
                        cov_err01 = cov_err01 + 1;
                    end else if (addr[11:8] == 4'hF) begin
                        cov_err10 = cov_err10 + 1;
                    end else if (s_write) begin
                        ref_dev[s_word] = (ref_dev[s_word] & ~(s_mask << (s_off * 8)))
                                          | s_lane_data;
                    end else begin
                        e_data[s_entry] = {448'd0,
                                           (ref_dev[s_word] >> (s_off * 8)) & s_mask};
                    end
                end
            end
            if (`VERBOSE != 0) begin
                $display("%0t send port %0d idx %0d kind %0d nc %0d size %0d addr %h data %h",
                         $time, port, index, kind, nc, s_size, addr, data);
            end
        end
    endtask
    integer      p_idx, p_try, p_kind, p_size, p_line, p_off, p_r, p_other;
    reg          p_nc, p_page, p_conflict;
    reg  [63:0]  p_addr, p_data;
    task send_random;
        input integer port;
        begin
            rnd(8, p_idx);
            p_try = 0;
            while (p_try < 8 && e_open[port*8 + p_idx]) begin
                p_idx = (p_idx + 1) % 8;
                p_try = p_try + 1;
            end
            if (p_try < 8) begin
                rnd(100, p_r);
                p_nc   = (p_r < nc_pct);
                p_page  = 1'b0;
                p_data = {$random(seed), $random(seed)};
                rnd(4, p_size);
                rnd(100, p_r);
                if (port < 2)       p_kind = K_LD;
                else if (port == 2) p_kind = (p_r < 80) ? K_ST : K_AMO;
                else                p_kind = (p_r < 50) ? K_VLD : K_VST;
                if (p_nc) begin
                    rnd(2, p_r);
                    p_page = p_r[0];
                    rnd(256, p_off);
                    rnd(100, p_r);
                    if (p_r < 5)       p_off = p_off + 32'hE00;
                    else if (p_r < 10) p_off = p_off + 32'hF00;
                    p_off = (p_off >> p_size) << p_size;
                    rnd(100, p_r);
                    if (p_r < 6 && p_size != 0) begin
                        p_off = p_off + 1;
                    end
                    p_addr = NC_BASE + (p_page ? 64'h1000 : 64'h2000) + p_off;
                    if (p_r >= 6 && p_r < 10) begin
                        p_addr[55] = 1'b1;
                    end
                    if (port < 2 && p_r >= 10 && p_r < 15) begin
                        p_kind = K_LR;
                    end
                    if (port == 2 && p_r >= 10 && p_r < 16) begin
                        p_kind = K_SC;
                    end
                    if (port == 3) begin
                        p_addr[5:0] = 6'd0;
                    end
                    send(port, p_idx, p_kind, 1'b1, p_size, p_addr, p_data);
                end else begin
                    rnd(100, p_r);
                    if (p_r < 50) rnd(16, p_line);
                    else          rnd(LINES, p_line);
                    p_conflict = 1'b1;
                    p_try = 0;
                    while (p_conflict && p_try < 8) begin
                        p_conflict = 1'b0;
                        for (p_other = 0; p_other < port; p_other = p_other + 1) begin
                            if (cyc_line[p_other] == p_line
                                && (cyc_write[p_other] || port >= 2)) begin
                                p_conflict = 1'b1;
                            end
                        end
                        if (p_conflict) begin
                            p_line = (p_line + 1) % LINES;
                        end
                        p_try = p_try + 1;
                    end
                    if (!p_conflict) begin
                        cyc_line[port]  = p_line;
                        cyc_write[port] = (port == 2) || (p_kind == K_VST);
                        rnd(64 - (1 << p_size) + 1, p_off);
                        if (p_kind == K_AMO) begin
                            p_size = 2 + p_size % 2;
                            rnd(8, p_off);
                            p_off = p_off * 8;
                        end
                        if (port == 3) begin
                            p_off = 0;
                        end
                        p_addr = POOL_BASE + p_line * 64 + p_off;
                        send(port, p_idx, p_kind, 1'b0, p_size, p_addr, p_data);
                    end
                end
            end
        end
    endtask
    integer      d_port, d_r;
    reg  [3:0]   d_late;
    always @(negedge clk) begin : driver_proc
        req_valid  = 4'd0;
        d_late     = 4'd0;
        for (d_port = 0; d_port < 4; d_port = d_port + 1) begin
            cyc_line[d_port]  = -1;
            cyc_write[d_port] = 1'b0;
        end
        if (!rst) begin
            for (d_port = 0; d_port < 4; d_port = d_port + 1) begin
                rnd(100, d_r);
                rsp_take[d_port] = (d_r < take_pct);
            end
            if (drive_on) begin
                for (d_port = 0; d_port < 4; d_port = d_port + 1) begin
                    rnd(100, d_r);
                    if (!stop[d_port]) begin
                        if (d_r < send_pct) begin
                            send_random(d_port);
                        end
                    end else if (!stop_before[d_port] && d_r < late_pct) begin
                        d_late[d_port] = 1'b1;
                        send_random(d_port);
                    end
                end
            end else if (dir_go) begin
                if (!stop[dir_port]) begin
                    send(dir_port, dir_idx, dir_kind, dir_nc, dir_size,
                         dir_addr, dir_data);
                    dir_go = 1'b0;
                end
            end
            if (req_valid == 4'hF && req_cacheable == 4'h0) begin
                cov_nc4 = cov_nc4 + 1;
            end
            if (|(req_valid & ~req_cacheable) && |(req_valid & req_cacheable)) begin
                cov_mix = cov_mix + 1;
            end
            if (|(req_valid & d_late & ~req_cacheable)) begin
                cov_late_nc = cov_late_nc + 1;
            end
            if (|(req_valid & d_late & req_cacheable)) begin
                cov_late_c = cov_late_c + 1;
            end
            if (maint_busy && |(req_valid & ~req_cacheable)) begin
                cov_flush_nc = cov_flush_nc + 1;
            end
            stop_before = stop;
        end else begin
            stop_before = 4'd0;
            rsp_take    = 4'd0;
        end
    end
    integer      c_port, c_entry;
    reg          c_nc_shown;
    always @(posedge clk) begin : checker_proc
        cycle = cycle + 1;
        if (rst) begin
            last_held    <= 4'd0;
            quiet_cycles = 0;
            maint_busy   = 1'b0;
        end else begin
            c_nc_shown   = 1'b0;
            quiet_cycles = (e_open == 32'd0 && !maint_busy) ? 0 : quiet_cycles + 1;
            if ((^{rsp_valid, stop, mmio_req_valid, mmio_rsp_ready, l2_req_valid}) === 1'bx) begin
                fail("X on a control output", 9);
            end
            for (c_port = 0; c_port < 4; c_port = c_port + 1) begin
                if (last_held[c_port]) begin
                    if (!rsp_valid[c_port]
                        || rsp_data[c_port*512 +: 512] !== last_data[c_port*512 +: 512]
                        || rsp_mid[c_port*2 +: 2] !== last_info[12 + c_port*2 +: 2]
                        || rsp_idx[c_port*3 +: 3] !== last_info[c_port*3 +: 3]) begin
                        fail("an answer changed before it was taken", c_port);
                    end
                end
            end
            last_held <= rsp_valid & ~rsp_take;
            last_data <= rsp_data;
            last_info <= now_info;
            for (c_port = 0; c_port < 4; c_port = c_port + 1) begin
                if (rsp_valid[c_port]) begin
                    c_entry = c_port * 8 + rsp_idx[c_port*3 +: 3];
                    if (!e_open[c_entry]) begin
                        fail("an answer nobody asked for", c_port);
                    end else if (e_nc[c_entry]) begin
                        c_nc_shown = 1'b1;
                        if (!rsp_take[c_port]) begin
                            cov_held_nc = cov_held_nc + 1;
                        end
                    end
                end
                if (rsp_valid[c_port] && rsp_take[c_port] && e_open[c_entry]) begin
                    if (`VERBOSE != 0) begin
                        $display("%0t answer port %0d idx %0d nc %0d data %h", $time, c_port,
                                 rsp_idx[c_port*3 +: 3], e_nc[c_entry], rsp_data[c_port*512 +: 512]);
                    end
                    if (rsp_data[c_port*512 +: 512] !== e_data[c_entry]
                        && (e_nc[c_entry] || e_kind[c_entry] != K_VST)) begin
                        fail("wrong data", c_port);
                        $display("      idx %0d kind %0d nc %0d size %0d got %h want %h",
                                 rsp_idx[c_port*3 +: 3], e_kind[c_entry], e_nc[c_entry],
                                 e_size[c_entry], rsp_data[c_port*512 +: 512], e_data[c_entry]);
                    end
                    if (rsp_ack[c_port] !== e_ack[c_entry]) begin
                        fail("wrong write acknowledge flag", c_port);
                    end
                    if (rsp_size[c_port*2 +: 2] !== e_size[c_entry]) begin
                        fail("wrong size", c_port);
                    end
                    if (rsp_mid[c_port*2 +: 2] !== e_mid[c_entry]) begin
                        fail("wrong master id", c_port);
                    end
                    if (e_nc[c_entry]) begin
                        if (e_seq[c_entry] != nc_done) begin
                            fail("NC answers out of order", c_port);
                        end
                        nc_done = nc_done + 1;
                    end
                end
            end
            if ((mmio_req_valid || c_nc_shown) && open_cacheable != 0) begin
                fail("NC access while a cacheable request is open", 9);
            end
            if (mmio_req_valid && maint_busy) begin
                fail("MMIO request during a flush or clean", 9);
            end
            if (mmio_req_valid && mmio_req_ready) begin
                if (exp_rd == exp_wr) begin
                    fail("an MMIO request nobody asked for", 9);
                end else begin
                    if (mmio_req !== exp_req[exp_rd % FIFO]) begin
                        fail("wrong MMIO packet or order", 9);
                        $display("      got %h want %h", mmio_req, exp_req[exp_rd % FIFO]);
                    end
                    exp_rd = exp_rd + 1;
                end
            end
            for (c_port = 0; c_port < 4; c_port = c_port + 1) begin
                if (rsp_valid[c_port] && rsp_take[c_port]) begin
                    c_entry = c_port * 8 + rsp_idx[c_port*3 +: 3];
                    if (e_open[c_entry]) begin
                        e_open[c_entry] = 1'b0;
                        if (!e_nc[c_entry]) begin
                            open_cacheable = open_cacheable - 1;
                        end
                        answers      = answers + 1;
                        quiet_cycles = 0;
                    end
                end
            end
            if (flush_request || clean_request) begin
                maint_busy   = 1'b1;
                quiet_cycles = 0;
            end else if (flush_complete || clean_complete) begin
                maint_busy   = 1'b0;
                quiet_cycles = 0;
            end
            if (quiet_cycles > LIMIT && (e_open != 32'd0 || maint_busy)) begin
                $display("ERROR %0t no progress for %0d cycles, open %h, stop %b, mmio valid %b ready %b",
                         $time, LIMIT, e_open, stop, mmio_req_valid, mmio_req_ready);
                $display("TEST FAILED (hang)");
                $finish;
            end
        end
    end
    integer      phase, m_i, m_r;
    task wait_cycles;
        input integer count;
        begin
            repeat (count) @(posedge clk);
            #1;
        end
    endtask
    task drain;
        begin
            drive_on = 1'b0;
            wait_cycles(4);
            while (e_open != 32'd0 || stop != 4'd0) begin
                wait_cycles(1);
            end
        end
    endtask
    task directed;
        input integer port;
        input integer index;
        input integer kind;
        input         nc;
        input integer size;
        input [63:0]  addr;
        input [63:0]  data;
        begin
            dir_port = port;
            dir_idx  = index;
            dir_kind = kind;
            dir_nc   = nc;
            dir_size = size;
            dir_addr = addr;
            dir_data = data;
            dir_go   = 1'b1;
            while (dir_go) begin
                wait_cycles(1);
            end
            drain;
        end
    endtask
    task maintenance;
        input is_flush;
        begin
            drain;
            if (is_flush) flush_request = 1'b1; else clean_request = 1'b1;
            wait_cycles(1);
            flush_request = 1'b0;
            clean_request = 1'b0;
            dir_port = 2;
            dir_idx  = 1;
            dir_kind = K_ST;
            dir_nc   = 1'b1;
            dir_size = 2;
            dir_addr = NC_BASE + 64'h1010;
            dir_data = {$random(seed), $random(seed)};
            dir_go   = 1'b1;
            while (maint_busy || dir_go) begin
                wait_cycles(1);
            end
            drain;
            for (m_i = 0; m_i < LINES; m_i = m_i + 1) begin
                if (u_l2.memory[m_i] !== ref_line[m_i]) begin
                    fail("L2 line differs after flush / clean", 9);
                    $display("      line %0d L2 %h want %h", m_i, u_l2.memory[m_i], ref_line[m_i]);
                end
            end
        end
    endtask
    task need;
        input [8*28-1:0] text;
        input integer    count;
        begin
            $display("COVER %0s: %0d", text, count);
            if (count == 0 && `PHASES >= 12) begin
                fail("a case of the plan never happened", 9);
            end
        end
    endtask
    initial begin : main_proc
        seed = `SEED;
        e_open = 32'd0;
        exp_wr = 0; exp_rd = 0; nc_sent = 0; nc_done = 0;
        open_cacheable = 0; errors = 0; answers = 0; quiet_cycles = 0; cycle = 0;
        maint_busy = 1'b0; last_held = 4'd0; stop_before = 4'd0;
        drive_on = 1'b0; dir_go = 1'b0;
        send_pct = 50; nc_pct = 10; take_pct = 100; late_pct = 75;
        cov_nc4 = 0; cov_late_nc = 0; cov_late_c = 0; cov_mix = 0; cov_err01 = 0;
        cov_err10 = 0; cov_held_nc = 0; cov_flush_nc = 0; cov_ref_lr = 0;
        cov_ref_sc = 0; cov_ref_amo = 0; cov_ref_vec = 0; cov_ref_align = 0;
        cov_ref_high = 0; cov_c_amo = 0; cov_vec = 0;
        for (m_i = 0; m_i < LINES; m_i = m_i + 1) begin
            ref_line[m_i] = first_line(m_i);
        end
        for (m_i = 0; m_i < 1024; m_i = m_i + 1) begin
            ref_dev[m_i] = first_value(m_i);
        end
        wait_cycles(10);
        rst = 1'b0;
        wait_cycles(5);
        directed(2, 5, K_ST, 1'b1, 0, 64'h1_0000_1003, 64'hFFFF_FFFF_FFFF_FFAB);
        if (exp_req[0] !== {64'h0000_0001_0000_1003, 1'b1, 2'b00, NC_DEV_BIT, 6'h15,
                            64'h0000_0000_AB00_0000}) begin
            fail("testbench: document example 1", 2);
        end
        directed(0, 3, K_LD, 1'b1, 2, 64'h1_0000_2004, 64'd0);
        if (e_data[3] !== {480'd0, 32'hD000_0200}) begin
            fail("testbench: document example 2", 0);
        end
        if (nc_unsupported !== 1'b0 || mmio_protocol_err !== 1'b0) begin
            fail("a sticky flag is set too early", 9);
        end
        directed(0, 0, K_LR, 1'b1, 3, NC_BASE + 64'h2000, 64'd0);
        directed(2, 0, K_SC, 1'b1, 3, NC_BASE + 64'h1000, 64'h55);
        directed(2, 0, K_AMO, 1'b1, 2, NC_BASE + 64'h1000, 64'h55);
        directed(1, 0, K_LD, 1'b1, 2, NC_BASE + 64'h1002, 64'd0);
        directed(1, 0, K_LD, 1'b1, 2, 64'h0080_0001_0000_1000, 64'd0);
        directed(3, 0, K_VLD, 1'b1, 3, NC_BASE + 64'h2000, 64'd0);
        directed(3, 0, K_VST, 1'b1, 3, NC_BASE + 64'h2000, 64'h77);
        if (nc_unsupported !== 1'b1) begin
            fail("nc_unsupported_sticky is not set", 9);
        end
        if (mmio_error !== 1'b0) begin
            fail("mmio_error_sticky set by a refusal", 9);
        end
        directed(0, 2, K_LD, 1'b1, 3, NC_BASE + 64'h1E08, 64'd0);
        if (mmio_error !== 1'b1) begin
            fail("mmio_error_sticky is not set", 9);
        end
        directed(2, 2, K_ST, 1'b1, 3, NC_BASE + 64'h1F08, 64'h99);
        directed(2, 3, K_ST, 1'b0, 3, POOL_BASE + 64'h40, 64'h0BAD_CAFE_0000_0001);
        directed(0, 1, K_LR, 1'b0, 3, POOL_BASE + 64'h40, 64'd0);
        directed(2, 1, K_SC, 1'b0, 3, POOL_BASE + 64'h40, 64'h1234_5678_9ABC_DEF0);
        directed(1, 1, K_LD, 1'b0, 3, POOL_BASE + 64'h40, 64'd0);
        for (phase = 0; phase < `PHASES; phase = phase + 1) begin
            case (phase % 6)
                0: begin nc_pct = 5;   send_pct = 70;  take_pct = 100; end
                1: begin nc_pct = 30;  send_pct = 50;  take_pct = 60;  end
                2: begin nc_pct = 100; send_pct = 100; take_pct = 100; end
                3: begin nc_pct = 1;   send_pct = 100; take_pct = 90;  end
                4: begin nc_pct = 50;  send_pct = 100; take_pct = 15;  end
                default: begin nc_pct = 15; send_pct = 20; take_pct = 40; end
            endcase
            m_r = 0;
            rnd(3, m_r);
            ready_percent = (m_r == 0) ? 7'd100 : (m_r == 1) ? 7'd50 : 7'd10;
            late_pct      = (phase % 2 == 0) ? 100 : 60;
            pf_enable     = (phase % 4 == 3);
            drive_on      = 1'b1;
            wait_cycles(`PHASE_CYCLES);
            drain;
            $display("phase %0d done: cycle %0d, %0d answers, %0d MMIO requests, %0d errors",
                     phase, cycle, answers, bridge_requests, errors);
            if (phase % 6 == 5) begin
                maintenance((phase % 12) == 11);
            end
        end
        maintenance(1'b0);
        maintenance(1'b1);
        if (mmio_protocol_err !== 1'b0) begin
            fail("mmio_protocol_err_sticky set without a cause", 9);
        end
        stray_go = 1'b1;
        wait_cycles(1);
        stray_go = 1'b0;
        wait_cycles(5);
        if (mmio_protocol_err !== 1'b1) begin
            fail("a stray MMIO answer was not reported", 9);
        end
        directed(1, 2, K_LD, 1'b1, 3, NC_BASE + 64'h1010, 64'd0);
        for (m_i = 0; m_i < 1024; m_i = m_i + 1) begin
            if (u_bridge.memory[m_i] !== ref_dev[m_i]) begin
                fail("device memory differs at the end", 9);
            end
        end
        if (exp_rd != exp_wr || nc_done != nc_sent) begin
            fail("an NC request was lost", 9);
        end
        if (l2_error || ecc_bad || l2_req_nc) begin
            fail("cache status flag set", 9);
        end
        need("NC on 4 ports in one cycle", cov_nc4);
        need("late NC request", cov_late_nc);
        need("late cacheable request", cov_late_c);
        need("NC and cacheable in a cycle", cov_mix);
        need("err 01", cov_err01);
        need("err 10", cov_err10);
        need("NC answer held by the LSU", cov_held_nc);
        need("MMIO request held", bridge_stalls);
        need("NC during flush / clean", cov_flush_nc);
        need("refused LR", cov_ref_lr);
        need("refused SC", cov_ref_sc);
        need("refused AMO", cov_ref_amo);
        need("refused vector", cov_ref_vec);
        need("refused misaligned", cov_ref_align);
        need("refused high address", cov_ref_high);
        need("cacheable AMO", cov_c_amo);
        need("cacheable vector", cov_vec);
        errors = errors + bridge_errors + l2_errors;
        $display("%0d answers, %0d NC (%0d sent to MMIO), %0d cycles, seed %0d",
                 answers, nc_sent, bridge_requests, cycle, `SEED);
        if (errors == 0) begin
            $display("TEST PASSED");
        end else begin
            $display("TEST FAILED (%0d errors)", errors);
        end
        $finish;
    end
endmodule
`default_nettype wire
