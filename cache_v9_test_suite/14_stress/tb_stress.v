`timescale 1ns/1ps
`default_nettype none
`include "l1d_defines.vh"
`ifndef LOOPS
`define LOOPS 3
`endif
`ifndef OPS
`define OPS 20000
`endif
`ifndef SEED
`define SEED 1
`endif
`ifndef VERBOSE
`define VERBOSE 1
`endif
`ifndef PROGRESS
`define PROGRESS 2000
`endif
`ifndef MAX_ERRORS
`define MAX_ERRORS 5
`endif
`ifndef SHARED_PCT
`define SHARED_PCT 20
`endif
`ifndef UD_PCT
`define UD_PCT 10
`endif
`ifndef SNOOPS
`define SNOOPS 1
`endif
`ifndef PREFETCH
`define PREFETCH 1
`endif
`ifndef STRICT_COVER
`define STRICT_COVER 0
`endif
`ifndef STRESS_SETS
`define STRESS_SETS 64
`endif
module tb_stress;
    localparam SETS       = `STRESS_SETS;
    localparam WAYS       = `L1D_WAYS;
    localparam BANKS      = 4;
    localparam PORTS      = 4;
    localparam TAGS       = 16;
    localparam LINES      = SETS * BANKS * TAGS;
    localparam OUTSIDE    = LINES;
    localparam SET_LINES  = SETS * BANKS;
    localparam TAG_LSB    = 8 + $clog2(SETS);
    localparam PAGE_LINES = 64;
    localparam LINE_BITS  = 512;
    localparam HISTORY    = 32;
    localparam NIDX       = 8;
    localparam ENTRIES    = PORTS * NIDX;
    localparam SIDS       = 8;
    localparam TRIDS      = 64;
    localparam REQ_W      = 588;
    localparam RSP_W      = 522;
    localparam SNP_W      = 65;
    localparam ANS_W      = 516;
    localparam SLOTS      = `L1D_VC_SLOTS;
    localparam MSHRS      = `L1D_MSHR_ENTRIES;
    localparam SNP_DEPTH  = `L1D_SNP_BUF_DEPTH;
    localparam EVENTS     = 8192;
    localparam DIRQ       = 32;
    localparam K_LD = 0, K_ST = 1, K_LR = 2, K_SC = 3, K_AMO = 4,
               K_VLD = 5, K_VST = 6;
    localparam E_SEND = 0, E_DONE = 1, E_READ = 2, E_FILL = 3, E_WB = 4,
               E_EVICT = 5, E_ACK = 6, E_SNOOP = 7, E_ANSWER = 8,
               E_OUTWR = 9;
    localparam [1:0] T_FREE = 2'd0, T_READ = 2'd1, T_WRITE = 2'd2,
                     T_OFFER = 2'd3;
    localparam [1:0] D_NONE = 2'd0, D_SHARED = 2'd1, D_UNIQUE = 2'd2;
    localparam [1:0] LS_IDLE = 2'd0, LS_LR = 2'd1, LS_HELD = 2'd2,
                     LS_SC = 2'd3;
    localparam [1:0] SC_ANY = 2'd0, SC_MUST_FAIL = 2'd1,
                     SC_MUST_PASS = 2'd2;
    localparam LIMIT_AGE    = 40000;
    localparam LIMIT_QUIET  = 25000;
`ifdef NO_PROBES
    localparam PROBES     = 0;
`else
    localparam PROBES     = 1;
`endif
`ifdef NO_DIRCHECK
    localparam DIRCHECK   = 0;
`else
    localparam DIRCHECK   = 1;
`endif
    integer cfg_loops, cfg_ops, cfg_seed, cfg_verbose, cfg_progress;
    integer cfg_max_errors, cfg_shared, cfg_ud, cfg_snoops, cfg_prefetch;
    integer cfg_strict;
    reg          clk = 1'b0;
    reg          rst = 1'b1;
    always #5 clk = ~clk;
    reg          flush_request = 1'b0;
    reg          clean_request = 1'b0;
    wire         flush_complete, clean_complete;
    reg          pf_enable = 1'b0;
    reg  [3:0]   req_valid = 4'd0;
    reg  [5:0]   req_size = 6'd0;
    reg  [7:0]   req_mid = 8'd0;
    reg  [11:0]  req_idx = 12'd0;
    reg  [255:0] req_addr = 256'd0;
    reg  [191:0] req_pc = 192'd0;
    reg  [1:0]   req_is_lr = 2'd0;
    reg  [63:0]  req_store_data = 64'd0;
    reg          req_is_sc = 1'b0;
    reg          req_is_amo = 1'b0;
    reg  [3:0]   req_amo_op = 4'd0;
    reg          req_vec_write = 1'b0;
    reg  [511:0] req_vec_data = 512'd0;
    wire [3:0]   stop;
    reg  [3:0]   rsp_take = 4'hF;
    wire [3:0]   rsp_valid;
    wire [3:0]   rsp_is_ack;
    wire [5:0]   rsp_size;
    wire [7:0]   rsp_mid;
    wire [11:0]  rsp_idx;
    wire [191:0] rsp_data;
    wire [511:0] rsp_vec_data;
    wire         l2_error, amo_timeout, ecc_fixed, ecc_bad;
    wire [BANKS-1:0]       l2q_valid;
    wire [BANKS*REQ_W-1:0] l2q_packet;
    wire [BANKS-1:0]       l2q_ready;
    reg  [BANKS-1:0]       l2r_valid = 4'd0;
    reg  [BANKS*RSP_W-1:0] l2r_packet = {(BANKS*RSP_W){1'b0}};
    wire [BANKS-1:0]       l2r_ready;
    reg  [BANKS-1:0]       snp_valid = 4'd0;
    reg  [BANKS*SNP_W-1:0] snp_packet = {(BANKS*SNP_W){1'b0}};
    wire [BANKS-1:0]       snp_ready;
    wire [BANKS-1:0]       ans_valid;
    wire [BANKS*ANS_W-1:0] ans_packet;
    reg  [BANKS-1:0]       ans_ready = 4'd0;
    assign rsp_is_ack[1:0] = 2'b00;
    l1d_top #(
        .SETS (SETS),
        .WAYS (WAYS)
    ) dut (
        .clk (clk), .rst (rst),
        .flush_request (flush_request), .clean_request (clean_request),
        .flush_complete (flush_complete), .clean_complete (clean_complete),
        .cpu_request_valid_0 (req_valid[0]),
        .cpu_request_size_0 (req_size[1:0]),
        .cpu_request_master_id_0 (req_mid[1:0]),
        .cpu_request_rob_index_0 (req_idx[2:0]),
        .cpu_request_addr_0 (req_addr[63:0]),
        .cpu_request_is_lr_0 (req_is_lr[0]),
        .cpu_request_stop_0 (stop[0]),
        .cpu_request_valid_1 (req_valid[1]),
        .cpu_request_size_1 (req_size[3:2]),
        .cpu_request_master_id_1 (req_mid[3:2]),
        .cpu_request_rob_index_1 (req_idx[5:3]),
        .cpu_request_addr_1 (req_addr[127:64]),
        .cpu_request_is_lr_1 (req_is_lr[1]),
        .cpu_request_stop_1 (stop[1]),
        .cpu_request_valid_2 (req_valid[2]),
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
        .lsu_response_data_0 (rsp_data[63:0]),
        .lsu_response_read_enable_1 (rsp_take[1]),
        .lsu_response_valid_1 (rsp_valid[1]),
        .lsu_response_size_1 (rsp_size[3:2]),
        .lsu_response_master_id_1 (rsp_mid[3:2]),
        .lsu_response_rob_index_1 (rsp_idx[5:3]),
        .lsu_response_data_1 (rsp_data[127:64]),
        .lsu_response_read_enable_2 (rsp_take[2]),
        .lsu_response_valid_2 (rsp_valid[2]),
        .lsu_response_is_write_ack_2 (rsp_is_ack[2]),
        .lsu_response_size_2 (rsp_size[5:4]),
        .lsu_response_master_id_2 (rsp_mid[5:4]),
        .lsu_response_rob_index_2 (rsp_idx[8:6]),
        .lsu_response_data_2 (rsp_data[191:128]),
        .lsu_response_read_enable_3 (rsp_take[3]),
        .lsu_response_valid_3 (rsp_valid[3]),
        .lsu_response_is_write_ack_3 (rsp_is_ack[3]),
        .lsu_response_master_id_3 (rsp_mid[7:6]),
        .lsu_response_rob_index_3 (rsp_idx[11:9]),
        .lsu_response_data_3 (rsp_vec_data),
        .l2_error_sticky (l2_error),
        .amo_lock_timeout_sticky (amo_timeout),
        .ecc_correctable_pulse (ecc_fixed),
        .ecc_uncorrectable_sticky (ecc_bad),
        .l1_dcache_req_valid_b0 (l2q_valid[0]),
        .l1_dcache_req_b0 (l2q_packet[0*REQ_W +: REQ_W]),
        .s0_dcache_req_ready_b0 (l2q_ready[0]),
        .l1d_rsp_valid_b0 (l2r_valid[0]),
        .l1d_rsp_data_b0 (l2r_packet[0*RSP_W +: RSP_W]),
        .l1d_rsp_err_b0 (1'b0), .l1d_rsp_ready_b0 (l2r_ready[0]),
        .l1d_snp_valid_b0 (snp_valid[0]),
        .l1d_snp_data_b0 (snp_packet[0*SNP_W +: SNP_W]),
        .l1d_snp_ready_b0 (snp_ready[0]),
        .l1d_ans_valid_b0 (ans_valid[0]),
        .l1d_ans_data_b0 (ans_packet[0*ANS_W +: ANS_W]),
        .l1d_ans_ready_b0 (ans_ready[0]),
        .l1_dcache_req_valid_b1 (l2q_valid[1]),
        .l1_dcache_req_b1 (l2q_packet[1*REQ_W +: REQ_W]),
        .s0_dcache_req_ready_b1 (l2q_ready[1]),
        .l1d_rsp_valid_b1 (l2r_valid[1]),
        .l1d_rsp_data_b1 (l2r_packet[1*RSP_W +: RSP_W]),
        .l1d_rsp_err_b1 (1'b0), .l1d_rsp_ready_b1 (l2r_ready[1]),
        .l1d_snp_valid_b1 (snp_valid[1]),
        .l1d_snp_data_b1 (snp_packet[1*SNP_W +: SNP_W]),
        .l1d_snp_ready_b1 (snp_ready[1]),
        .l1d_ans_valid_b1 (ans_valid[1]),
        .l1d_ans_data_b1 (ans_packet[1*ANS_W +: ANS_W]),
        .l1d_ans_ready_b1 (ans_ready[1]),
        .l1_dcache_req_valid_b2 (l2q_valid[2]),
        .l1_dcache_req_b2 (l2q_packet[2*REQ_W +: REQ_W]),
        .s0_dcache_req_ready_b2 (l2q_ready[2]),
        .l1d_rsp_valid_b2 (l2r_valid[2]),
        .l1d_rsp_data_b2 (l2r_packet[2*RSP_W +: RSP_W]),
        .l1d_rsp_err_b2 (1'b0), .l1d_rsp_ready_b2 (l2r_ready[2]),
        .l1d_snp_valid_b2 (snp_valid[2]),
        .l1d_snp_data_b2 (snp_packet[2*SNP_W +: SNP_W]),
        .l1d_snp_ready_b2 (snp_ready[2]),
        .l1d_ans_valid_b2 (ans_valid[2]),
        .l1d_ans_data_b2 (ans_packet[2*ANS_W +: ANS_W]),
        .l1d_ans_ready_b2 (ans_ready[2]),
        .l1_dcache_req_valid_b3 (l2q_valid[3]),
        .l1_dcache_req_b3 (l2q_packet[3*REQ_W +: REQ_W]),
        .s0_dcache_req_ready_b3 (l2q_ready[3]),
        .l1d_rsp_valid_b3 (l2r_valid[3]),
        .l1d_rsp_data_b3 (l2r_packet[3*RSP_W +: RSP_W]),
        .l1d_rsp_err_b3 (1'b0), .l1d_rsp_ready_b3 (l2r_ready[3]),
        .l1d_snp_valid_b3 (snp_valid[3]),
        .l1d_snp_data_b3 (snp_packet[3*SNP_W +: SNP_W]),
        .l1d_snp_ready_b3 (snp_ready[3]),
        .l1d_ans_valid_b3 (ans_valid[3]),
        .l1d_ans_data_b3 (ans_packet[3*ANS_W +: ANS_W]),
        .l1d_ans_ready_b3 (ans_ready[3])
    );
    integer      seed_lsu, seed_l2;
    integer      cyc;
    integer      cycles_total;
    integer      loop_no, loop_seed;
    integer      errors;
    integer      errors_at_start;
    integer      loops_failed;
    reg          ended;
    reg          running;
    reg [8*12-1:0] phase_name;
    reg [LINE_BITS-1:0] history [0:(LINES+1)*HISTORY-1];
    integer      version_low  [0:LINES];
    integer      version_high [0:LINES];
    integer      open_reqs    [0:LINES];
    integer      read_count   [0:LINES];
    reg          line_block   [0:LINES];
    reg          line_lock    [0:LINES];
    reg [LINE_BITS-1:0] l2_data [0:LINES];
    reg          l2_stale   [0:LINES];
    reg [1:0]    l2_dir     [0:LINES];
    integer      l2_reads   [0:LINES];
    integer      l2_writes  [0:LINES];
    reg          l2_snooped [0:LINES];
    reg          o_valid  [0:ENTRIES-1];
    integer      o_kind   [0:ENTRIES-1];
    integer      o_line   [0:ENTRIES-1];
    integer      o_offset [0:ENTRIES-1];
    integer      o_size   [0:ENTRIES-1];
    reg [1:0]    o_mid    [0:ENTRIES-1];
    reg [511:0]  o_expect [0:ENTRIES-1];
    integer      o_version[0:ENTRIES-1];
    integer      o_time   [0:ENTRIES-1];
    integer      o_reads  [0:ENTRIES-1];
    reg [1:0]    o_sc_rule[0:ENTRIES-1];
    integer      open_port [0:PORTS-1];
    integer      open_total;
    integer      sent_total, done_total;
    integer      sent_loop;
    integer      kind_count [0:6];
    integer      now_count;
    integer      now_line [0:PORTS-1];
    reg          now_write[0:PORTS-1];
    reg [1:0]    ls_state;
    integer      ls_line, ls_offset, ls_size;
    integer      ls_number;
    reg          ls_dead;
    reg [3:0]    stop_prev;
    integer      stop_age [0:PORTS-1];
    reg          walk_open;
    reg          walk_flush;
    reg          pf_was_on;
    integer      last_move;
    integer      last_kind, last_port, last_line, last_offset, last_size;
    integer      last_latency;
    reg          last_miss;
    reg [63:0]   last_data;
    reg [1:0]    t_state [0:BANKS*TRIDS-1];
    integer      t_line  [0:BANKS*TRIDS-1];
    integer      t_due   [0:BANKS*TRIDS-1];
    reg          t_unique[0:BANKS*TRIDS-1];
    integer      t_count [0:BANKS-1];
    integer      w_count [0:BANKS-1];
    reg          r_busy  [0:BANKS-1];
    integer      r_trid  [0:BANKS-1];
    integer      r_line  [0:BANKS-1];
    reg          r_read  [0:BANKS-1];
    reg          s_busy  [0:BANKS-1];
    integer      s_sid   [0:BANKS-1];
    reg          sid_open  [0:BANKS*SIDS-1];
    reg          sid_taken [0:BANKS*SIDS-1];
    integer      sid_line  [0:BANKS*SIDS-1];
    reg          sid_inv   [0:BANKS*SIDS-1];
    reg          sid_write [0:BANKS*SIDS-1];
    reg          sid_wait  [0:BANKS*SIDS-1];
    reg          sid_evict [0:BANKS*SIDS-1];
    reg          sid_kills [0:BANKS*SIDS-1];
    integer      sid_ls    [0:BANKS*SIDS-1];
    integer      sid_time  [0:BANKS*SIDS-1];
    integer      sid_count [0:BANKS-1];
    integer      dq_line   [0:BANKS*DIRQ-1];
    reg          dq_inv    [0:BANKS*DIRQ-1];
    integer      dq_head   [0:BANKS-1];
    integer      dq_tail   [0:BANKS-1];
    integer      recent_line [0:BANKS*8-1];
    integer      recent_next [0:BANKS-1];
    reg [BANKS-1:0] ready_draw;
    reg [BANKS-1:0]       held_req, held_ans;
    reg [BANKS*REQ_W-1:0] held_req_packet;
    reg [BANKS*ANS_W-1:0] held_ans_packet;
    reg [3:0]             held_rsp;
    reg [4*520-1:0]       held_rsp_packet;
    wire [4*520-1:0]      rsp_flat;
    assign rsp_flat = {
        rsp_is_ack[3], 2'b00, rsp_mid[7:6], rsp_idx[11:9], rsp_vec_data,
        rsp_is_ack[2], rsp_size[5:4], rsp_mid[5:4], rsp_idx[8:6],
        448'd0, rsp_data[191:128],
        rsp_is_ack[1], rsp_size[3:2], rsp_mid[3:2], rsp_idx[5:3],
        448'd0, rsp_data[127:64],
        rsp_is_ack[0], rsp_size[1:0], rsp_mid[1:0], rsp_idx[2:0],
        448'd0, rsp_data[63:0]};
    integer      ev_cycle  [0:EVENTS-1];
    integer      ev_kind   [0:EVENTS-1];
    integer      ev_line   [0:EVENTS-1];
    integer      ev_port   [0:EVENTS-1];
    integer      ev_what   [0:EVENTS-1];
    integer      ev_offset [0:EVENTS-1];
    integer      ev_size   [0:EVENTS-1];
    reg [63:0]   ev_data   [0:EVENTS-1];
    integer      ev_total;
    integer k_send [0:PORTS-1];
    integer k_tags, k_sets;
    integer k_set_base;
    integer k_bank;
    integer k_hot;
    integer k_stream;
    integer k_lr, k_amo, k_badsc;
    integer k_vec_store;
    integer k_take;
    reg     k_take_hold;
    integer k_ready;
    integer k_respond;
    integer k_read_lat, k_ack_lat;
    integer k_answer;
    integer k_snoop;
    integer k_inv, k_outside;
    reg     k_coupled;
    reg     k_late;
    reg     read_freeze;
    reg     ack_freeze;
    integer hot_line [0:7];
    integer walk_line [0:PORTS-1];
    integer walk_step [0:PORTS-1];
    localparam GOALS = 53;
    integer      goal_seen [0:GOALS-1];
    integer      goal_need [0:GOALS-1];
    reg [255:0]  goal_bits [0:GOALS-1];
    reg [8*50-1:0] goal_name [0:GOALS-1];
    reg          goal_inside [0:GOALS-1];
    localparam G_LD_PAIR = 0,  G_ST_PAIR = 1,  G_PORT_BANK = 2,
               G_ALL_FOUR = 3, G_FOUR_BANKS = 4, G_ONE_BANK = 5,
               G_LR = 6, G_SC_OK = 7, G_SC_FAIL = 8, G_SC_KILLED = 9,
               G_SC_NO_LR = 10, G_AMO = 11, G_VLD = 12, G_VST = 13,
               G_HIT4 = 14, G_MISS = 15, G_RD_PLAIN = 16,
               G_RD_UNIQUE = 17, G_SHARED = 18, G_UD = 19, G_WB = 20,
               G_EVICT = 21, G_KEEP = 22, G_CLEAN = 23, G_FLUSH = 24,
               G_SN_INV_D = 25, G_SN_DOWN_D = 26, G_SN_CLEAN = 27,
               G_SN_WAIT = 28, G_SN_WALK = 29, G_OUTSIDE = 30,
               G_SID8 = 31, G_PF = 32, G_STOP = 33, G_STOP4 = 34,
               G_LATE = 35, G_REQ_STALL = 36, G_ANS_STALL = 37,
               G_RSP_STALL = 38, G_ORDER = 39, G_W8 = 40,
               G_OPEN8 = 41, G_LINES = 42,
               G_TRACKER = 43, G_MSHR = 44, G_VC = 45, G_SWAP = 46,
               G_SKID = 47, G_RSPFIFO = 48, G_SNPBUF = 49,
               G_VECBUF = 50, G_REFILL_HELD = 51, G_HIT_MISS = 52;
    integer      run_all_four;
    integer      run_all_four_max;
    integer      latency_max [0:PORTS-1];
    integer      max_tracker [0:BANKS-1];
    integer      max_mshr    [0:BANKS-1];
    integer      max_vc      [0:BANKS-1];
    integer      max_snp     [0:BANKS-1];
    integer      max_vec     [0:BANKS-1];
    integer      max_skid    [0:PORTS-1];
    integer      max_rspfifo [0:PORTS-1];
    task goal;
        input integer number;
        begin
            goal_seen[number] = goal_seen[number] + 1;
        end
    endtask
    reg [255:0] goal_word;
    task goal_bit;
        input integer number;
        input integer position;
        begin
            goal_word = goal_bits[number];
            if (!goal_word[position]) begin
                goal_word[position] = 1'b1;
                goal_bits[number]   = goal_word;
                goal_seen[number]   = goal_seen[number] + 1;
            end
        end
    endtask
    task goal_define;
        input integer number;
        input integer need;
        input         inside_cache;
        input [8*50-1:0] text;
        begin
            goal_seen[number]   = 0;
            goal_need[number]   = need;
            goal_bits[number]   = 256'd0;
            goal_inside[number] = inside_cache;
            goal_name[number]   = text;
        end
    endtask
    task goals_setup;
        integer snoops_on;
        begin
            snoops_on = (cfg_snoops != 0) ? 1 : 0;
            goal_define(G_LD_PAIR, 245, 0, "load: size and offset pairs");
            goal_define(G_ST_PAIR, 245, 0, "store: size and offset pairs");
            goal_define(G_PORT_BANK, 16, 0, "port and bank pairs answered");
            goal_define(G_ALL_FOUR, 100, 0, "cycles: all 4 ports send");
            goal_define(G_FOUR_BANKS, 1, 0, "4 ports to 4 different banks");
            goal_define(G_ONE_BANK, 1, 0, "4 ports to the same bank");
            goal_define(G_LR, 1, 0, "LR answered");
            goal_define(G_SC_OK, 1, 0, "SC success");
            goal_define(G_SC_FAIL, 1, 0, "SC fail");
            goal_define(G_SC_KILLED, snoops_on, 0,
                        "SC after a snoop took the reservation");
            goal_define(G_SC_NO_LR, 1, 0, "SC without LR");
            goal_define(G_AMO, 18, 0, "AMO: operation and size pairs");
            goal_define(G_VLD, 1, 0, "vector load");
            goal_define(G_VST, 1, 0, "vector store");
            goal_define(G_HIT4, 1, 0, "answer in 4 cycles");
            goal_define(G_HIT_MISS, 1, 0,
                        "hit under miss: 4 cycles, L2 read open in bank");
            goal_define(G_MISS, 1, 0, "answer that needed an L2 read");
            goal_define(G_RD_PLAIN, 1, 0, "L2 read, plain");
            goal_define(G_RD_UNIQUE, 1, 0, "L2 read, unique");
            goal_define(G_SHARED, (cfg_shared != 0) ? 1 : 0, 0,
                        "line granted shared");
            goal_define(G_UD, (cfg_ud != 0) ? 1 : 0, 0,
                        "line granted dirty (UD)");
            goal_define(G_WB, 1, 0, "dirty write-back");
            goal_define(G_EVICT, 1, 0, "evict of a clean line");
            goal_define(G_KEEP, 1, 0, "write-back of a clean walk (Keep)");
            goal_define(G_CLEAN, 1, 0, "clean walk");
            goal_define(G_FLUSH, 1, 0, "flush walk");
            goal_define(G_SN_INV_D, snoops_on, 0, "invalidate, dirty data");
            goal_define(G_SN_DOWN_D, snoops_on, 0, "downgrade, dirty data");
            goal_define(G_SN_CLEAN, snoops_on, 0, "snoop answer, not dirty");
            goal_define(G_SN_WAIT, snoops_on, 0,
                        "snoop on a write-back in flight");
            goal_define(G_SN_WALK, snoops_on, 0, "snoop during a walk");
            goal_define(G_OUTSIDE, snoops_on, 0, "write by another core");
            goal_define(G_SID8, 4 * snoops_on, 0, "8 snoops open, per bank");
            goal_define(G_PF, (cfg_prefetch != 0) ? 1 : 0, 0,
                        "L2 read made by a prefetcher");
            goal_define(G_STOP, 4, 0, "stop seen, per port");
            goal_define(G_STOP4, 1, 0, "stop on all 4 ports at once");
            goal_define(G_LATE, 4, 0, "late request in a stop cycle, port");
            goal_define(G_REQ_STALL, 4, 0, "L2 request held, per bank");
            goal_define(G_ANS_STALL, 4 * snoops_on, 0,
                        "snoop answer held, per bank");
            goal_define(G_RSP_STALL, 4, 0, "LSU answer held, per port");
            goal_define(G_ORDER, 3, 0, "same line open: RAW, WAR, WAW");
            goal_define(G_W8, 4, 0, "8 writes without ack, per bank");
            goal_define(G_OPEN8, 4, 0, "8 open requests, per port");
            goal_define(G_LINES, 4, 0, "all sets and ways filled, per bank");
            goal_define(G_TRACKER, 4, 1, "request tracker full, per bank");
            goal_define(G_MSHR, 4, 1, "all MSHRs busy, per bank");
            goal_define(G_VC, 4, 1, "victim cache full, per bank");
            goal_define(G_SWAP, 4, 1, "victim cache swap, per bank");
            goal_define(G_SKID, 4, 1, "port skid full, per port");
            goal_define(G_RSPFIFO, 4, 1, "a response FIFO full, per port");
            goal_define(G_SNPBUF, 4 * snoops_on, 1,
                        "snoop buffer full, per bank");
            goal_define(G_VECBUF, 4, 1, "vector store places full, bank");
            goal_define(G_REFILL_HELD, 4, 1,
                        "install waits for a victim slot, bank");
        end
    endtask
    wire [31:0] tracker_used;
    wire [31:0] mshr_used;
    wire [31:0] vc_used;
    wire [31:0] snpbuf_used;
    wire [7:0]  vec_used;
    wire [3:0]  swap_now;
    wire [3:0]  refill_held_now;
    wire [7:0]  skid_level;
    wire [47:0] rspfifo_free;
    genvar probe_bank;
    generate
        if (PROBES != 0) begin : g_probes
            for (probe_bank = 0; probe_bank < BANKS;
                 probe_bank = probe_bank + 1) begin : g_probe
                reg [7:0] place_used;
                integer   place;
                assign tracker_used[probe_bank*8 +: 8] =
                    dut.g_bank[probe_bank].u_bank.u_bank_s0.entry_valid;
                assign mshr_used[probe_bank*8 +: 8] =
                    dut.g_bank[probe_bank].u_bank.u_mshr.entry_busy;
                assign vc_used[probe_bank*8 +: 8] =
                    dut.g_bank[probe_bank].u_bank.u_victim_cache
                        .slot_in_use_q;
                assign vec_used[probe_bank*2 +: 2] =
                    dut.g_bank[probe_bank].u_bank.u_vector_store_buf
                        .slot_used;
                assign swap_now[probe_bank] =
                    dut.g_bank[probe_bank].u_bank.vc_swap_start;
                assign refill_held_now[probe_bank] =
                    dut.g_bank[probe_bank].u_bank.refill_held;
                assign snpbuf_used[probe_bank*8 +: 8] = place_used;
                always @(negedge clk) begin : snoop_places_proc
                    for (place = 0; place < SNP_DEPTH; place = place + 1)
                        place_used[place] = dut.g_bank[probe_bank].u_bank
                            .u_bank_s0.u_snp.entry_valid_q[place];
                end
                initial place_used = 8'd0;
            end
            assign skid_level   = dut.u_port_front.skid_used_cnt;
            assign rspfifo_free = {dut.rsp_free_by_bank_3,
                                   dut.rsp_free_by_bank_2,
                                   dut.rsp_free_by_bank_1,
                                   dut.rsp_free_by_bank_0};
        end else begin : g_no_probes
            assign tracker_used    = 32'd0;
            assign mshr_used       = 32'd0;
            assign vc_used         = 32'd0;
            assign snpbuf_used     = 32'd0;
            assign vec_used        = 8'd0;
            assign swap_now        = 4'd0;
            assign refill_held_now = 4'd0;
            assign skid_level      = 8'd0;
            assign rspfifo_free    = 48'hFFFF_FFFF_FFFF;
        end
    endgenerate
    function integer draw;
        input integer range;
        begin
            draw = {$random(seed_lsu)} % range;
        end
    endfunction
    function integer draw_l2;
        input integer range;
        begin
            draw_l2 = {$random(seed_l2)} % range;
        end
    endfunction
    function [511:0] draw_line;
        input integer unused;
        integer word;
        begin
            draw_line = 512'd0;
            for (word = 0; word < 16; word = word + 1)
                draw_line = {draw_line[479:0], $random(seed_lsu)};
        end
    endfunction
    function [63:0] draw_word;
        input integer unused;
        begin
            case (draw(12))
                0:       draw_word = 64'd0;
                1:       draw_word = 64'hFFFF_FFFF_FFFF_FFFF;
                2:       draw_word = 64'h8000_0000_8000_0000;
                3:       draw_word = 64'h7FFF_FFFF_7FFF_FFFF;
                default: draw_word = {$random(seed_lsu), $random(seed_lsu)};
            endcase
        end
    endfunction
    function [63:0] line_address;
        input integer line;
        reg [63:0] low_part;
        reg [63:0] high_part;
        reg [3:0]  tag;
        begin
            low_part  = line;
            low_part  = low_part << 6;
            tag       = line / SET_LINES;
            high_part = {24'd0, {10{tag ^ 4'h5}}};
            high_part = high_part << (TAG_LSB + 4);
            line_address = low_part | {8'd0, high_part[55:0]};
        end
    endfunction
    function integer address_line;
        input [63:0] address;
        reg [63:0] number;
        begin
            number = (address >> 6) & (LINES - 1);
            address_line = number[31:0];
            if (line_address(number[31:0]) !== {address[63:6], 6'd0})
                address_line = OUTSIDE;
        end
    endfunction
    function [511:0] newest;
        input integer line;
        begin
            newest = history[line*HISTORY + (version_high[line] % HISTORY)];
        end
    endfunction
    function known_version;
        input integer line;
        input [511:0] data;
        integer version;
        begin
            known_version = 1'b0;
            for (version = version_low[line]; version <= version_high[line];
                 version = version + 1)
                if (history[line*HISTORY + (version % HISTORY)] === data)
                    known_version = 1'b1;
        end
    endfunction
    function [63:0] size_mask;
        input integer size;
        begin
            case (size)
                0:       size_mask = 64'h0000_0000_0000_00FF;
                1:       size_mask = 64'h0000_0000_0000_FFFF;
                2:       size_mask = 64'h0000_0000_FFFF_FFFF;
                default: size_mask = 64'hFFFF_FFFF_FFFF_FFFF;
            endcase
        end
    endfunction
    function [63:0] read_bytes;
        input [511:0] data;
        input integer offset;
        input integer size;
        reg [511:0] shifted;
        begin
            shifted    = data >> (offset * 8);
            read_bytes = shifted[63:0] & size_mask(size);
        end
    endfunction
    function [511:0] write_bytes;
        input [511:0] data;
        input integer offset;
        input integer size;
        input [63:0]  value;
        reg [511:0] mask;
        reg [511:0] bytes;
        begin
            mask  = {448'd0, size_mask(size)};
            bytes = {448'd0, value & size_mask(size)};
            write_bytes = (data & ~(mask << (offset * 8))) |
                          (bytes << (offset * 8));
        end
    endfunction
    function [63:0] amo_result;
        input [3:0]   operation;
        input integer size;
        input [63:0]  old_value;
        input [63:0]  operand;
        reg signed [63:0] old_signed;
        reg signed [63:0] operand_signed;
        reg [63:0] old_plain;
        reg [63:0] operand_plain;
        reg        less_signed;
        reg        less_plain;
        begin
            if (size == 3) begin
                old_signed     = old_value;
                operand_signed = operand;
                old_plain      = old_value;
                operand_plain  = operand;
            end else begin
                old_signed     = {{32{old_value[31]}}, old_value[31:0]};
                operand_signed = {{32{operand[31]}}, operand[31:0]};
                old_plain      = {32'd0, old_value[31:0]};
                operand_plain  = {32'd0, operand[31:0]};
            end
            less_signed = (old_signed < operand_signed);
            less_plain  = (old_plain < operand_plain);
            case (operation)
                4'd1:    amo_result = old_value + operand;
                4'd2:    amo_result = old_value ^ operand;
                4'd3:    amo_result = old_value & operand;
                4'd4:    amo_result = old_value | operand;
                4'd5:    amo_result = less_signed ? old_value : operand;
                4'd6:    amo_result = less_signed ? operand : old_value;
                4'd7:    amo_result = less_plain ? old_value : operand;
                4'd8:    amo_result = less_plain ? operand : old_value;
                default: amo_result = operand;
            endcase
        end
    endfunction
    function integer count_ones;
        input [7:0] value;
        integer place;
        begin
            count_ones = 0;
            for (place = 0; place < 8; place = place + 1)
                if (value[place] === 1'b1) count_ones = count_ones + 1;
        end
    endfunction
    function [8*5-1:0] kind_name;
        input integer kind;
        begin
            case (kind)
                K_LD:    kind_name = "LOAD";
                K_ST:    kind_name = "STORE";
                K_LR:    kind_name = "LR";
                K_SC:    kind_name = "SC";
                K_AMO:   kind_name = "AMO";
                K_VLD:   kind_name = "VLOAD";
                default: kind_name = "VSTOR";
            endcase
        end
    endfunction
    task print_event;
        input integer place;
        reg [63:0] address;
        begin
            address = line_address(ev_line[place]) + ev_offset[place];
            case (ev_kind[place])
                E_SEND:
                    $display("    %8d  P%0d send   %0s @%h %0d B data %h",
                        ev_cycle[place], ev_port[place],
                        kind_name(ev_what[place]), address,
                        (ev_what[place] >= K_VLD) ? 64
                                                  : (1 << ev_size[place]),
                        ev_data[place]);
                E_DONE:
                    $display("    %8d  P%0d answer %0s @%h %0d B data %h",
                        ev_cycle[place], ev_port[place],
                        kind_name(ev_what[place]), address,
                        (ev_what[place] >= K_VLD) ? 64
                                                  : (1 << ev_size[place]),
                        ev_data[place]);
                E_READ:
                    $display("    %8d  B%0d L2 read request @%h unique %0d",
                        ev_cycle[place], ev_port[place], address,
                        ev_what[place]);
                E_FILL:
                    $display("    %8d  B%0d L2 read answer  @%h %0s data %h",
                        ev_cycle[place], ev_port[place], address,
                        (ev_what[place] == 2) ? "shared" :
                        (ev_what[place] == 1) ? "dirty" : "exclusive",
                        ev_data[place]);
                E_WB:
                    $display("    %8d  B%0d write-back @%h keep %0d data %h",
                        ev_cycle[place], ev_port[place], address,
                        ev_what[place], ev_data[place]);
                E_EVICT:
                    $display("    %8d  B%0d evict (clean) @%h",
                        ev_cycle[place], ev_port[place], address);
                E_ACK:
                    $display("    %8d  B%0d write acknowledged @%h",
                        ev_cycle[place], ev_port[place], address);
                E_SNOOP:
                    $display("    %8d  B%0d snoop %0s @%h",
                        ev_cycle[place], ev_port[place],
                        (ev_what[place] != 0) ? "invalidate" : "downgrade",
                        address);
                E_ANSWER:
                    $display("    %8d  B%0d snoop answer @%h dirty %0d data %h",
                        ev_cycle[place], ev_port[place], address,
                        ev_what[place], ev_data[place]);
                default:
                    $display("    %8d  B%0d write by another core @%h data %h",
                        ev_cycle[place], ev_port[place], address,
                        ev_data[place]);
            endcase
        end
    endtask
    integer log_place;
    task log_event;
        input integer kind;
        input integer line;
        input integer port;
        input integer what;
        input integer offset;
        input integer size;
        input [63:0]  data;
        begin
            log_place            = ev_total % EVENTS;
            ev_cycle[log_place]  = cyc;
            ev_kind[log_place]   = kind;
            ev_line[log_place]   = line;
            ev_port[log_place]   = port;
            ev_what[log_place]   = what;
            ev_offset[log_place] = offset;
            ev_size[log_place]   = size;
            ev_data[log_place]   = data;
            ev_total             = ev_total + 1;
            if (cfg_verbose >= 3 ||
                (cfg_verbose == 2 && kind == E_DONE))
                print_event(log_place);
        end
    endtask
    integer hist_step, hist_found;
    task print_history;
        input integer line;
        begin
            $display("  last operations on this line (newest first):");
            hist_found = 0;
            for (hist_step = 1; hist_step <= EVENTS &&
                 hist_step <= ev_total && hist_found < 16;
                 hist_step = hist_step + 1)
                if (ev_line[(ev_total - hist_step) % EVENTS] == line) begin
                    print_event((ev_total - hist_step) % EVENTS);
                    hist_found = hist_found + 1;
                end
            if (hist_found == 0) $display("    none in the log");
        end
    endtask
    integer state_idx;
    task print_state;
        begin
            $display("  cycle %0d phase %0s: stop %b, %0d open requests, walk %b",
                     cyc, phase_name, stop, open_total, walk_open);
            for (state_idx = 0; state_idx < ENTRIES;
                 state_idx = state_idx + 1)
                if (o_valid[state_idx])
                    $display("    P%0d idx %0d %0s @%h sent at %0d",
                        state_idx / NIDX, state_idx % NIDX,
                        kind_name(o_kind[state_idx]),
                        line_address(o_line[state_idx]) +
                        o_offset[state_idx], o_time[state_idx]);
            for (state_idx = 0; state_idx < BANKS; state_idx = state_idx + 1)
                $display("    B%0d L2: %0d requests open (%0d writes), %0d snoops open, snoop offered %b taken %b, response offered %b",
                    state_idx, t_count[state_idx], w_count[state_idx],
                    sid_count[state_idx], snp_valid[state_idx],
                    snp_ready[state_idx], l2r_valid[state_idx]);
            for (state_idx = 0; state_idx < BANKS * SIDS;
                 state_idx = state_idx + 1)
                if (sid_open[state_idx])
                    $display("    B%0d snoop id %0d @%h since %0d",
                        state_idx / SIDS, state_idx % SIDS,
                        line_address(sid_line[state_idx]),
                        sid_time[state_idx]);
            print_levels;
        end
    endtask
    task print_rerun;
        begin
            $display("  rerun only this loop: LOOPS=1 SEED=%0d OPS=%0d SETS=%0d SHARED_PCT=%0d UD_PCT=%0d SNOOPS=%0d PREFETCH=%0d VERBOSE=3 bash run_stress_vivado.sh (or run_stress_icarus.sh)",
                     loop_seed, cfg_ops, SETS, cfg_shared, cfg_ud,
                     cfg_snoops, cfg_prefetch);
        end
    endtask
    task error_head;
        input integer    line;
        input [8*80-1:0] text;
        begin
            errors = errors + 1;
            $display("");
            $display("ERROR %0d: %0s", errors, text);
            $display("  loop %0d (loop seed %0d), cycle %0d, phase %0s",
                     loop_no, loop_seed, cyc, phase_name);
            if (line >= 0 && line < LINES)
                $display("  line @%h: bank %0d, set %0d, tag %0d, versions %0d..%0d",
                    line_address(line), line % BANKS,
                    (line / BANKS) % SETS, line / SET_LINES,
                    version_low[line], version_high[line]);
        end
    endtask
    task error_tail;
        input integer line;
        begin
            if (line >= 0 && line < LINES) print_history(line);
            print_rerun;
            if (errors >= cfg_max_errors && !ended) begin
                $display("stopped: %0d errors (MAX_ERRORS)", errors);
                verdict;
            end
        end
    endtask
    task fail;
        input integer    line;
        input [8*80-1:0] text;
        begin
            if (!ended) begin
                error_head(line, text);
                error_tail(line);
            end
        end
    endtask
    task fail_line;
        input integer    line;
        input [511:0]    got;
        input [8*80-1:0] text;
        begin
            if (!ended) begin
                error_head(line, text);
                $display("  expected (newest) %h", newest(line));
                $display("  got               %h", got);
                error_tail(line);
            end
        end
    endtask
    task fail_answer;
        input integer    entry;
        input [511:0]    got;
        input [8*80-1:0] text;
        begin
            if (!ended) begin
                error_head(o_line[entry], text);
                $display("  port %0d, ROB index %0d, %0s, address %h, offset %0d, %0d bytes, sent at cycle %0d",
                    entry / NIDX, entry % NIDX, kind_name(o_kind[entry]),
                    line_address(o_line[entry]) + o_offset[entry],
                    o_offset[entry], (o_kind[entry] >= K_VLD) ? 64
                                                 : (1 << o_size[entry]),
                    o_time[entry]);
                if (o_kind[entry] >= K_VLD) begin
                    $display("  expected %h", o_expect[entry]);
                    $display("  got      %h", got);
                end else begin
                    $display("  expected %h", o_expect[entry][63:0]);
                    $display("  got      %h", got[63:0]);
                end
                error_tail(o_line[entry]);
            end
        end
    endtask
    task hang;
        input [8*80-1:0] text;
        begin
            if (!ended) begin
                error_head(-1, text);
                print_state;
                print_rerun;
                verdict;
            end
        end
    endtask
    integer live_bank;
    task print_levels;
        begin
            if (PROBES != 0)
                $display("    fill bank 0/1/2/3: tracker %0d/%0d/%0d/%0d of 8, MSHR %0d/%0d/%0d/%0d of %0d, victim %0d/%0d/%0d/%0d of %0d, snoops %0d/%0d/%0d/%0d of %0d",
                    count_ones(tracker_used[7:0]),
                    count_ones(tracker_used[15:8]),
                    count_ones(tracker_used[23:16]),
                    count_ones(tracker_used[31:24]),
                    count_ones(mshr_used[7:0]), count_ones(mshr_used[15:8]),
                    count_ones(mshr_used[23:16]),
                    count_ones(mshr_used[31:24]), MSHRS,
                    count_ones(vc_used[7:0]), count_ones(vc_used[15:8]),
                    count_ones(vc_used[23:16]),
                    count_ones(vc_used[31:24]), SLOTS,
                    count_ones(snpbuf_used[7:0]),
                    count_ones(snpbuf_used[15:8]),
                    count_ones(snpbuf_used[23:16]),
                    count_ones(snpbuf_used[31:24]), SNP_DEPTH);
        end
    endtask
    task print_live;
        begin
            $display("[loop %0d/%0d seed %0d] cycle %0d %0s: sent %0d, answered %0d, open %0d, stop %b | now P%0d %0s @%h data %h %0s %0d cycles",
                loop_no, cfg_loops, loop_seed, cyc, phase_name, sent_total,
                done_total, open_total, stop, last_port,
                kind_name(last_kind),
                line_address(last_line) + last_offset, last_data,
                last_miss ? "MISS" : "HIT", last_latency);
            print_levels;
        end
    endtask
    integer watch_idx, watch_bank, watch_level;
    task watch_levels;
        begin
            for (watch_idx = 0; watch_idx < BANKS;
                 watch_idx = watch_idx + 1) begin
                watch_level = count_ones(tracker_used[watch_idx*8 +: 8]);
                if (watch_level > max_tracker[watch_idx])
                    max_tracker[watch_idx] = watch_level;
                if (watch_level == `L1D_TRK_ENTRIES)
                    goal_bit(G_TRACKER, watch_idx);
                watch_level = count_ones(mshr_used[watch_idx*8 +: 8]);
                if (watch_level > max_mshr[watch_idx])
                    max_mshr[watch_idx] = watch_level;
                if (watch_level == MSHRS) goal_bit(G_MSHR, watch_idx);
                watch_level = count_ones(vc_used[watch_idx*8 +: 8]);
                if (watch_level > max_vc[watch_idx])
                    max_vc[watch_idx] = watch_level;
                if (watch_level == SLOTS) goal_bit(G_VC, watch_idx);
                watch_level = count_ones(snpbuf_used[watch_idx*8 +: 8]);
                if (watch_level > max_snp[watch_idx])
                    max_snp[watch_idx] = watch_level;
                if (watch_level == SNP_DEPTH)
                    goal_bit(G_SNPBUF, watch_idx);
                watch_level = count_ones({6'd0, vec_used[watch_idx*2 +: 2]});
                if (watch_level > max_vec[watch_idx])
                    max_vec[watch_idx] = watch_level;
                if (watch_level == `L1D_VEC_SLOTS)
                    goal_bit(G_VECBUF, watch_idx);
                if (swap_now[watch_idx] === 1'b1)
                    goal_bit(G_SWAP, watch_idx);
                if (refill_held_now[watch_idx] === 1'b1)
                    goal_bit(G_REFILL_HELD, watch_idx);
                if (w_count[watch_idx] >= SLOTS) goal_bit(G_W8, watch_idx);
                if (sid_count[watch_idx] == SIDS)
                    goal_bit(G_SID8, watch_idx);
            end
            for (watch_idx = 0; watch_idx < PORTS;
                 watch_idx = watch_idx + 1) begin
                watch_level = skid_level[watch_idx*2 +: 2];
                if (watch_level > max_skid[watch_idx])
                    max_skid[watch_idx] = watch_level;
                if (watch_level == `L1D_PORT_QUEUE_DEPTH)
                    goal_bit(G_SKID, watch_idx);
                if (PROBES != 0)
                    for (watch_bank = 0; watch_bank < BANKS;
                         watch_bank = watch_bank + 1) begin
                        watch_level = `L1D_RESP_FIFO_DEPTH -
                            rspfifo_free[(watch_idx*4 + watch_bank)*3 +: 3];
                        if (watch_level > max_rspfifo[watch_idx])
                            max_rspfifo[watch_idx] = watch_level;
                        if (watch_level == `L1D_RESP_FIFO_DEPTH)
                            goal_bit(G_RSPFIFO, watch_idx);
                    end
                if (stop[watch_idx]) goal_bit(G_STOP, watch_idx);
                if (open_port[watch_idx] == NIDX)
                    goal_bit(G_OPEN8, watch_idx);
            end
            if (stop === 4'hF) goal(G_STOP4);
        end
    endtask
    task add_version;
        input integer line;
        input [511:0] data;
        begin
            version_high[line] = version_high[line] + 1;
            history[line*HISTORY + (version_high[line] % HISTORY)] = data;
        end
    endtask
    function may_send;
        input integer port;
        begin
            may_send = !(k_late ? stop_prev[port] : stop[port]) &&
                       (open_port[port] < NIDX) && !req_valid[port];
        end
    endfunction
    function line_free;
        input integer line;
        input         is_write;
        integer place;
        begin
            line_free = !line_block[line] && !line_lock[line];
            for (place = 0; place < now_count; place = place + 1)
                if (now_line[place] == line &&
                    (is_write || now_write[place]))
                    line_free = 1'b0;
        end
    endfunction
    function kind_writes;
        input integer kind;
        begin
            kind_writes = (kind == K_ST) || (kind == K_SC) ||
                          (kind == K_AMO) || (kind == K_VST);
        end
    endfunction
    integer      iss_idx, iss_entry, iss_other;
    reg [511:0]  iss_old, iss_new;
    reg [63:0]   iss_word;
    task issue;
        input integer port;
        input integer kind;
        input integer line;
        input integer offset;
        input integer size;
        input [511:0] data;
        input [3:0]   operation;
        input [1:0]   sc_rule;
        begin
            iss_idx = draw(NIDX);
            while (o_valid[port*NIDX + iss_idx])
                iss_idx = (iss_idx + 1) % NIDX;
            iss_entry = port * NIDX + iss_idx;
            if (open_reqs[line] != 0)
                for (iss_other = 0; iss_other < ENTRIES;
                     iss_other = iss_other + 1)
                    if (o_valid[iss_other] && o_line[iss_other] == line) begin
                        if (kind_writes(o_kind[iss_other]))
                            goal_bit(G_ORDER, kind_writes(kind) ? 2 : 0);
                        else if (kind_writes(kind))
                            goal_bit(G_ORDER, 1);
                    end
            if (stop[port]) goal_bit(G_LATE, port);
            req_valid[port]           = 1'b1;
            req_mid[port*2 +: 2]      = draw(2);
            req_idx[port*3 +: 3]      = iss_idx;
            req_addr[port*64 +: 64]   = line_address(line) + offset;
            if (port < 3) begin
                req_size[port*2 +: 2] = size;
                req_pc[port*64 +: 64] = (k_stream != 0)
                    ? (64'h0000_0000_8000_1000 + port * 16)
                    : (64'h0000_0000_8000_2000 + draw(64) * 4);
            end
            if (port < 2) req_is_lr[port] = (kind == K_LR);
            if (port == 2) begin
                req_store_data = data[63:0];
                req_is_sc      = (kind == K_SC);
                req_is_amo     = (kind == K_AMO);
                req_amo_op     = (kind == K_AMO) ? operation : 4'd0;
            end
            if (port == 3) begin
                req_vec_write = (kind == K_VST);
                req_vec_data  = data;
            end
            iss_old  = newest(line);
            iss_word = read_bytes(iss_old, offset, size);
            iss_new  = iss_old;
            o_expect[iss_entry] = 512'd0;
            case (kind)
                K_ST, K_SC: iss_new = write_bytes(iss_old, offset, size,
                                                  data[63:0]);
                K_AMO: begin
                    o_expect[iss_entry] = {448'd0, iss_word};
                    iss_new = write_bytes(iss_old, offset, size,
                        amo_result(operation, size, iss_word, data[63:0]));
                    goal_bit(G_AMO, operation * 2 + (size - 2));
                end
                K_VST:   iss_new = data;
                K_VLD:   o_expect[iss_entry] = iss_old;
                default: o_expect[iss_entry] = {448'd0, iss_word};
            endcase
            if (kind_writes(kind)) add_version(line, iss_new);
            o_valid[iss_entry]   = 1'b1;
            o_kind[iss_entry]    = kind;
            o_line[iss_entry]    = line;
            o_offset[iss_entry]  = offset;
            o_size[iss_entry]    = size;
            o_mid[iss_entry]     = req_mid[port*2 +: 2];
            o_version[iss_entry] = version_high[line];
            o_time[iss_entry]    = cyc;
            o_reads[iss_entry]   = read_count[line];
            o_sc_rule[iss_entry] = sc_rule;
            open_reqs[line]      = open_reqs[line] + 1;
            open_port[port]      = open_port[port] + 1;
            open_total           = open_total + 1;
            sent_total           = sent_total + 1;
            sent_loop            = sent_loop + 1;
            now_line[now_count]  = line;
            now_write[now_count] = kind_writes(kind);
            now_count            = now_count + 1;
            if (kind == K_LR) begin
                ls_state  = LS_LR;
                ls_line   = line;
                ls_offset = offset;
                ls_size   = size;
                ls_number = ls_number + 1;
                ls_dead   = 1'b0;
            end
            if (kind == K_SC) begin
                ls_state         = LS_SC;
                line_block[line] = 1'b1;
            end
            recent_line[(line % BANKS)*8 + recent_next[line % BANKS]] = line;
            recent_next[line % BANKS] = (recent_next[line % BANKS] + 1) % 8;
            log_event(E_SEND, line, port, kind, offset, size, data[63:0]);
        end
    endtask
    integer      chk_entry, chk_line, chk_kind, chk_latency;
    reg [511:0]  chk_data;
    task check_answer;
        input integer port;
        begin
            chk_entry = port * NIDX + rsp_idx[port*3 +: 3];
            chk_data  = (port == 3) ? rsp_vec_data
                                    : {448'd0, rsp_data[port*64 +: 64]};
            last_move = cyc;
            if ((^rsp_idx[port*3 +: 3]) === 1'bx) begin
                fail(-1, "the ROB index of an answer is X");
            end else if (!o_valid[chk_entry]) begin
                $display("answer on port %0d for ROB index %0d", port,
                         rsp_idx[port*3 +: 3]);
                fail(-1, "answer without an open request (twice or wrong port)");
            end else begin
                chk_line    = o_line[chk_entry];
                chk_kind    = o_kind[chk_entry];
                chk_latency = cyc - 1 - o_time[chk_entry];
                if (rsp_mid[port*2 +: 2] !== o_mid[chk_entry])
                    fail_answer(chk_entry, chk_data, "wrong master id");
                if (port < 3)
                    if (rsp_size[port*2 +: 2] !== o_size[chk_entry][1:0])
                        fail_answer(chk_entry, chk_data, "wrong size field");
                if (port >= 2)
                    if (rsp_is_ack[port] !== (chk_kind == K_ST ||
                            chk_kind == K_SC || chk_kind == K_VST))
                        fail_answer(chk_entry, chk_data,
                                    "wrong write acknowledge bit");
                if (chk_latency < 4)
                    fail_answer(chk_entry, chk_data,
                                "answer earlier than 4 cycles");
                case (chk_kind)
                    K_LD, K_LR, K_AMO, K_VLD:
                        if (chk_data !== o_expect[chk_entry])
                            fail_answer(chk_entry, chk_data,
                                        "WRONG READ DATA");
                    K_SC: check_sc;
                    default: ;
                endcase
                if (kind_writes(chk_kind) && chk_kind != K_SC)
                    if (o_version[chk_entry] > version_low[chk_line])
                        version_low[chk_line] = o_version[chk_entry];
                if (chk_kind == K_LR) begin
                    ls_state = LS_HELD;
                    goal(G_LR);
                end
                kind_count[chk_kind] = kind_count[chk_kind] + 1;
                goal_bit(G_PORT_BANK, port * 4 + (chk_line % BANKS));
                if (chk_kind == K_LD)
                    goal_bit(G_LD_PAIR,
                             o_size[chk_entry] * 64 + o_offset[chk_entry]);
                if (chk_kind == K_ST)
                    goal_bit(G_ST_PAIR,
                             o_size[chk_entry] * 64 + o_offset[chk_entry]);
                if (chk_kind == K_VLD) goal(G_VLD);
                if (chk_kind == K_VST) goal(G_VST);
                if (chk_latency == 4) goal(G_HIT4);
                if (chk_latency == 4 &&
                    t_count[chk_line % BANKS] > w_count[chk_line % BANKS])
                    goal(G_HIT_MISS);
                if (chk_latency > latency_max[port])
                    latency_max[port] = chk_latency;
                last_miss = (read_count[chk_line] != o_reads[chk_entry]);
                if (last_miss) goal(G_MISS);
                last_kind    = chk_kind;
                last_port    = port;
                last_line    = chk_line;
                last_offset  = o_offset[chk_entry];
                last_size    = o_size[chk_entry];
                last_data    = chk_data[63:0];
                last_latency = chk_latency;
                log_event(E_DONE, chk_line, port, chk_kind,
                          o_offset[chk_entry], o_size[chk_entry],
                          chk_data[63:0]);
                o_valid[chk_entry]  = 1'b0;
                open_reqs[chk_line] = open_reqs[chk_line] - 1;
                open_port[port]     = open_port[port] - 1;
                open_total          = open_total - 1;
                done_total          = done_total + 1;
            end
        end
    endtask
    task check_sc;
        begin
            line_block[chk_line] = 1'b0;
            ls_state             = LS_IDLE;
            if (chk_data === 512'd0) begin
                version_low[chk_line] = version_high[chk_line];
                goal(G_SC_OK);
                if (o_sc_rule[chk_entry] == SC_MUST_FAIL)
                    fail_answer(chk_entry, chk_data,
                                "SC succeeds without a reservation");
            end else begin
                version_high[chk_line] = version_high[chk_line] - 1;
                goal(G_SC_FAIL);
                if (chk_data !== 512'd1)
                    fail_answer(chk_entry, chk_data,
                                "SC result is not 0 or 1");
                if (o_sc_rule[chk_entry] == SC_MUST_PASS)
                    fail_answer(chk_entry, chk_data,
                                "SC fails although nothing disturbed it");
            end
        end
    endtask
    wire [BANKS-1:0] l2_blocked;
    assign l2_blocked = {BANKS{k_coupled}} & snp_valid & ~snp_ready;
    assign l2q_ready  = ready_draw & ~l2_blocked;
    integer      m_line, m_place, m_trid, m_scan, m_start, m_found;
    reg [511:0]  m_data;
    reg          m_shared, m_dirty;
    task take_snoop_answer;
        input integer bank;
        input [ANS_W-1:0] packet;
        begin
            m_place = bank * SIDS + packet[2:0];
            m_data  = packet[515:4];
            if (!sid_open[m_place] || !sid_taken[m_place]) begin
                fail(-1, "snoop answer with an id that is not open");
            end else begin
                m_line = sid_line[m_place];
                log_event(E_ANSWER, m_line, bank, packet[3], 0, 0,
                          m_data[63:0]);
                if (sid_wait[m_place])
                    fail(m_line, "snoop answered before the write-back ack");
                if (packet[3] === 1'b1) begin
                    if (DIRCHECK != 0 && l2_dir[m_line] != D_UNIQUE &&
                        !sid_evict[m_place])
                        fail(m_line, "dirty answer, line was not unique");
                    if (!known_version(m_line, m_data))
                        fail_line(m_line, m_data,
                                  "WRONG DATA in a snoop answer");
                    l2_data[m_line]  = m_data;
                    l2_stale[m_line] = 1'b0;
                    goal(sid_inv[m_place] ? G_SN_INV_D : G_SN_DOWN_D);
                end else begin
                    if (packet[3] !== 1'b0)
                        fail(m_line, "dirty bit of a snoop answer is X");
                    if (l2_stale[m_line] ||
                        !known_version(m_line, l2_data[m_line]))
                        fail_line(m_line, l2_data[m_line],
                                  "LOST WRITE: answer not dirty, L2 is old");
                    goal(G_SN_CLEAN);
                end
                if (sid_inv[m_place])
                    l2_dir[m_line] = D_NONE;
                else if (l2_dir[m_line] == D_UNIQUE)
                    l2_dir[m_line] = D_SHARED;
                if (sid_kills[m_place] && ls_state == LS_HELD &&
                    sid_ls[m_place] == ls_number)
                    ls_dead = 1'b1;
                if (walk_open) goal(G_SN_WALK);
                if (sid_write[m_place]) begin
                    m_data = write_bytes(newest(m_line), draw_l2(8) * 8, 3,
                                 {$random(seed_l2), $random(seed_l2)});
                    m_data = write_bytes(m_data, draw_l2(64), 0,
                                         {32'd0, $random(seed_l2)});
                    add_version(m_line, m_data);
                    version_low[m_line] = version_high[m_line];
                    l2_data[m_line]     = m_data;
                    line_lock[m_line]   = 1'b0;
                    goal(G_OUTSIDE);
                    log_event(E_OUTWR, m_line, bank, 0, 0, 0, m_data[63:0]);
                end
                l2_snooped[m_line] = 1'b0;
                sid_open[m_place]  = 1'b0;
                sid_count[bank]    = sid_count[bank] - 1;
            end
        end
    endtask
    task take_write;
        input integer bank;
        input [REQ_W-1:0] packet;
        begin
            m_data = packet[514:3];
            if (m_line == OUTSIDE) begin
                if (packet[1]) fail(-1, "write-back of a foreign line");
            end else if (packet[1]) begin
                goal(G_WB);
                log_event(E_WB, m_line, bank, packet[0], 0, 0, m_data[63:0]);
                if (DIRCHECK != 0 && l2_dir[m_line] != D_UNIQUE)
                    fail(m_line, "write-back of a line that is not unique");
                if (!known_version(m_line, m_data))
                    fail_line(m_line, m_data, "WRONG WRITE-BACK DATA");
                l2_data[m_line]  = m_data;
                l2_stale[m_line] = 1'b0;
                if (packet[0]) begin
                    goal(G_KEEP);
                    if (!(walk_open && !walk_flush))
                        fail(m_line, "Keep = 1 without a clean walk");
                end else begin
                    l2_dir[m_line] = D_NONE;
                end
            end else begin
                goal(G_EVICT);
                log_event(E_EVICT, m_line, bank, 0, 0, 0, m_data[63:0]);
                if (packet[0]) fail(m_line, "evict with Keep = 1");
                if (DIRCHECK != 0 && l2_dir[m_line] == D_NONE)
                    fail(m_line, "evict of a line L1D does not hold");
                if (l2_snooped[m_line]) begin
                    for (m_scan = 0; m_scan < SIDS; m_scan = m_scan + 1)
                        if (sid_open[bank*SIDS + m_scan] &&
                            sid_line[bank*SIDS + m_scan] == m_line)
                            sid_evict[bank*SIDS + m_scan] = 1'b1;
                end else if (l2_stale[m_line] ||
                             !known_version(m_line, l2_data[m_line])) begin
                    fail_line(m_line, m_data,
                              "LOST WRITE: evict as clean, L2 is old");
                end else if (m_data !== l2_data[m_line]) begin
                    fail_line(m_line, m_data,
                              "data of an evict differs from L2");
                end
                l2_dir[m_line] = D_NONE;
            end
            l2_writes[m_line] = l2_writes[m_line] + 1;
            w_count[bank]     = w_count[bank] + 1;
            t_state[m_place]  = T_WRITE;
            t_due[m_place]    = cyc + 1 + draw_l2(k_ack_lat + 1);
        end
    endtask
    task take_read;
        input integer bank;
        input [REQ_W-1:0] packet;
        begin
            goal(packet[0] ? G_RD_UNIQUE : G_RD_PLAIN);
            log_event(E_READ, (m_line == OUTSIDE) ? 0 : m_line, bank,
                      packet[0], 0, 0, 64'd0);
            if (packet[1]) fail(m_line, "read request with PD = 1");
            if (m_line != OUTSIDE) begin
                read_count[m_line] = read_count[m_line] + 1;
                if (l2_reads[m_line] != 0)
                    fail(m_line, "two reads of one line are open");
                if (DIRCHECK != 0 && !packet[0] && !l2_snooped[m_line] &&
                    l2_dir[m_line] != D_NONE)
                    fail(m_line, "read of a line that left L1D silently");
            end
            if (m_line == OUTSIDE || open_reqs[m_line] == 0) begin
                goal(G_PF);
                if (!pf_was_on)
                    fail((m_line == OUTSIDE) ? -1 : m_line,
                         "L2 read nobody asked for (prefetch is off)");
            end
            l2_reads[m_line]  = l2_reads[m_line] + 1;
            t_state[m_place]  = T_READ;
            t_unique[m_place] = packet[0];
            t_due[m_place]    = cyc + 3 + draw_l2(k_read_lat + 1);
        end
    endtask
    task take_request;
        input integer bank;
        input [REQ_W-1:0] packet;
        begin
            m_place = bank * TRIDS + packet[520:515];
            m_line  = address_line(packet[587:524]);
            last_move = cyc;
            if ((^{packet[587:515], packet[2:0]}) === 1'bx)
                fail(-1, "X in the control bits of an L2 request");
            if (packet[522:521] !== 2'b01 || packet[2] !== 1'b0 ||
                packet[529:524] !== 6'd0)
                fail(-1, "wrong MID, IS or low address bits in a request");
            if (packet[531:530] !== bank[1:0])
                fail(-1, "request on the L2 port of another bank");
            if (t_state[m_place] != T_FREE)
                fail(m_line, "request id is already in use");
            t_line[m_place] = m_line;
            t_count[bank]   = t_count[bank] + 1;
            if (packet[523]) take_write(bank, packet);
            else             take_read(bank, packet);
        end
    endtask
    task start_response;
        input integer bank;
        begin
            m_start = draw_l2(TRIDS);
            m_found = -1;
            for (m_scan = 0; m_scan < TRIDS && m_found < 0;
                 m_scan = m_scan + 1) begin
                m_trid  = (m_start + m_scan) % TRIDS;
                m_place = bank * TRIDS + m_trid;
                if (t_state[m_place] == T_READ && !read_freeze &&
                    t_due[m_place] <= cyc && !l2_snooped[t_line[m_place]])
                    m_found = m_trid;
                if (t_state[m_place] == T_WRITE && !ack_freeze &&
                    t_due[m_place] <= cyc)
                    m_found = m_trid;
            end
            if (m_found >= 0) begin
                m_place      = bank * TRIDS + m_found;
                m_line       = t_line[m_place];
                r_busy[bank] = 1'b1;
                r_trid[bank] = m_found;
                r_line[bank] = m_line;
                r_read[bank] = (t_state[m_place] == T_READ);
                m_shared     = 1'b0;
                m_dirty      = 1'b0;
                m_data       = 512'd0;
                if (r_read[bank] && m_line != OUTSIDE) begin
                    m_data = l2_data[m_line];
                    if (l2_stale[m_line] || !known_version(m_line, m_data))
                        fail_line(m_line, m_data,
                                  "LOST WRITE: line read again, L2 is old");
                    if (!t_unique[m_place])
                        m_shared = (draw_l2(100) < cfg_shared);
                    if (!m_shared) m_dirty = (draw_l2(100) < cfg_ud);
                    l2_dir[m_line] = m_shared ? D_SHARED : D_UNIQUE;
                    if (m_shared) goal(G_SHARED);
                    if (m_dirty) begin
                        goal(G_UD);
                        l2_data[m_line]  = ~m_data;
                        l2_stale[m_line] = 1'b1;
                    end
                    log_event(E_FILL, m_line, bank,
                              m_shared ? 2 : (m_dirty ? 1 : 0), 0, 0,
                              m_data[63:0]);
                end else if (!r_read[bank] && m_line != OUTSIDE) begin
                    log_event(E_ACK, m_line, bank, 0, 0, 0, 64'd0);
                end
                t_state[m_place] = T_OFFER;
                l2r_valid[bank] <= 1'b1;
                l2r_packet[bank*RSP_W +: RSP_W] <=
                    {2'b01, m_found[5:0], m_data, m_shared, m_dirty};
            end
        end
    endtask
    reg          sn_go, sn_inv, sn_directed;
    integer      sn_id;
    reg [63:0]   sn_address;
    task start_snoop;
        input integer bank;
        begin
            sn_go       = 1'b0;
            sn_directed = (dq_head[bank] != dq_tail[bank]);
            if (sn_directed) begin
                m_line = dq_line[bank*DIRQ + (dq_head[bank] % DIRQ)];
                sn_inv = dq_inv[bank*DIRQ + (dq_head[bank] % DIRQ)];
                sn_go  = 1'b1;
            end else if (cfg_snoops != 0 && draw_l2(100) < k_snoop) begin
                if (draw_l2(100) < 60)
                    m_line = recent_line[bank*8 + draw_l2(8)];
                else
                    m_line = draw_l2(k_tags) * SET_LINES +
                        ((k_set_base + draw_l2(k_sets)) % SETS) * BANKS +
                        bank;
                sn_inv = (draw_l2(100) < k_inv);
                sn_go  = 1'b1;
            end
            if (sn_go)
                if (l2_snooped[m_line] || sid_count[bank] >= SIDS ||
                    (r_busy[bank] && r_read[bank] && r_line[bank] == m_line))
                    sn_go = 1'b0;
            if (sn_go) begin
                sn_id = draw_l2(SIDS);
                while (sid_open[bank*SIDS + sn_id])
                    sn_id = (sn_id + 1) % SIDS;
                m_place            = bank * SIDS + sn_id;
                sid_open[m_place]  = 1'b1;
                sid_taken[m_place] = 1'b0;
                sid_line[m_place]  = m_line;
                sid_inv[m_place]   = sn_inv;
                sid_write[m_place] = sn_inv && (open_reqs[m_line] == 0) &&
                                     (draw_l2(100) < k_outside);
                sid_wait[m_place]  = 1'b0;
                sid_evict[m_place] = 1'b0;
                sid_kills[m_place] = 1'b0;
                sid_time[m_place]  = cyc;
                sid_count[bank]    = sid_count[bank] + 1;
                l2_snooped[m_line] = 1'b1;
                if (sid_write[m_place]) line_lock[m_line] = 1'b1;
                if (sn_directed) dq_head[bank] = dq_head[bank] + 1;
                s_busy[bank] = 1'b1;
                s_sid[bank]  = sn_id;
                sn_address   = line_address(m_line) + draw_l2(64);
                snp_valid[bank] <= 1'b1;
                snp_packet[bank*SNP_W +: SNP_W] <=
                    {sn_address[59:0], sn_id[2:0], 1'b0, !sn_inv};
            end
        end
    endtask
    task l2_bank;
        input integer bank;
        begin
            if (ans_valid[bank] && ans_ready[bank]) begin
                last_move = cyc;
                take_snoop_answer(bank, ans_packet[bank*ANS_W +: ANS_W]);
            end
            if (l2r_valid[bank] && l2r_ready[bank]) begin
                last_move    = cyc;
                r_busy[bank] = 1'b0;
                l2r_valid[bank] <= 1'b0;
                m_line       = r_line[bank];
                t_state[bank*TRIDS + r_trid[bank]] = T_FREE;
                t_count[bank] = t_count[bank] - 1;
                if (r_read[bank]) begin
                    l2_reads[m_line] = l2_reads[m_line] - 1;
                end else begin
                    l2_writes[m_line] = l2_writes[m_line] - 1;
                    w_count[bank]     = w_count[bank] - 1;
                    for (m_scan = 0; m_scan < SIDS; m_scan = m_scan + 1)
                        if (sid_line[bank*SIDS + m_scan] == m_line)
                            sid_wait[bank*SIDS + m_scan] = 1'b0;
                end
            end
            if (snp_valid[bank] && snp_ready[bank]) begin
                last_move    = cyc;
                s_busy[bank] = 1'b0;
                snp_valid[bank] <= 1'b0;
                m_place = bank * SIDS + s_sid[bank];
                m_line  = sid_line[m_place];
                sid_taken[m_place] = 1'b1;
                sid_kills[m_place] = (ls_state == LS_HELD) &&
                                     (ls_line == m_line);
                sid_ls[m_place]    = ls_number;
                if (l2_writes[m_line] != 0) begin
                    sid_wait[m_place] = 1'b1;
                    goal(G_SN_WAIT);
                end
                log_event(E_SNOOP, m_line, bank, sid_inv[m_place], 0, 0,
                          64'd0);
            end
            if (l2q_valid[bank] && l2q_ready[bank])
                take_request(bank, l2q_packet[bank*REQ_W +: REQ_W]);
            if (!r_busy[bank] && !l2_blocked[bank] && t_count[bank] != 0)
                if (draw_l2(100) < k_respond) start_response(bank);
            if (!s_busy[bank]) start_snoop(bank);
            ready_draw[bank] <= (draw_l2(100) < k_ready);
            ans_ready[bank]  <= (draw_l2(100) < k_answer);
        end
    endtask
    integer hs_idx;
    task check_handshakes;
        begin
            if ((^{stop, rsp_valid, l2q_valid, l2r_ready, snp_ready,
                   ans_valid, flush_complete, clean_complete}) === 1'bx)
                hang("X on a handshake pin");
            for (hs_idx = 0; hs_idx < PORTS; hs_idx = hs_idx + 1) begin
                if (held_rsp[hs_idx] && (rsp_valid[hs_idx] !== 1'b1 ||
                    rsp_flat[hs_idx*520 +: 520] !==
                    held_rsp_packet[hs_idx*520 +: 520])) begin
                    $display("port %0d", hs_idx);
                    fail(-1, "an answer changed or vanished before read enable");
                end
                held_rsp[hs_idx] = rsp_valid[hs_idx] && !rsp_take[hs_idx];
                if (held_rsp[hs_idx]) goal_bit(G_RSP_STALL, hs_idx);
                if (stop[hs_idx]) stop_age[hs_idx] = stop_age[hs_idx] + 1;
                else              stop_age[hs_idx] = 0;
                if (stop_age[hs_idx] > LIMIT_AGE)
                    hang("a port's stop never goes away");
            end
            held_rsp_packet = rsp_flat;
            for (hs_idx = 0; hs_idx < BANKS; hs_idx = hs_idx + 1) begin
                if (held_req[hs_idx] && (l2q_valid[hs_idx] !== 1'b1 ||
                    l2q_packet[hs_idx*REQ_W +: REQ_W] !==
                    held_req_packet[hs_idx*REQ_W +: REQ_W])) begin
                    $display("bank %0d", hs_idx);
                    fail(-1, "an L2 request changed before it was taken");
                end
                if (held_ans[hs_idx] && (ans_valid[hs_idx] !== 1'b1 ||
                    ans_packet[hs_idx*ANS_W +: ANS_W] !==
                    held_ans_packet[hs_idx*ANS_W +: ANS_W])) begin
                    $display("bank %0d", hs_idx);
                    fail(-1, "a snoop answer changed before it was taken");
                end
                held_req[hs_idx] = l2q_valid[hs_idx] && !l2q_ready[hs_idx];
                held_ans[hs_idx] = ans_valid[hs_idx] && !ans_ready[hs_idx];
                if (held_req[hs_idx]) goal_bit(G_REQ_STALL, hs_idx);
                if (held_ans[hs_idx]) goal_bit(G_ANS_STALL, hs_idx);
            end
            held_req_packet = l2q_packet;
            held_ans_packet = ans_packet;
        end
    endtask
    integer pat_idx;
    reg [3:0] pat_banks;
    task watch_requests;
        begin
            if (req_valid === 4'hF) begin
                goal(G_ALL_FOUR);
                run_all_four = run_all_four + 1;
                if (run_all_four > run_all_four_max)
                    run_all_four_max = run_all_four;
                pat_banks = 4'd0;
                for (pat_idx = 0; pat_idx < PORTS; pat_idx = pat_idx + 1)
                    pat_banks[req_addr[pat_idx*64 + 6 +: 2]] = 1'b1;
                if (pat_banks == 4'hF) goal(G_FOUR_BANKS);
                if (count_ones({4'd0, pat_banks}) == 1) goal(G_ONE_BANK);
            end else begin
                run_all_four = 0;
            end
        end
    endtask
    integer age_idx;
    task check_ages;
        begin
            for (age_idx = 0; age_idx < ENTRIES; age_idx = age_idx + 1)
                if (o_valid[age_idx] && cyc - o_time[age_idx] > LIMIT_AGE)
                    hang("HANG: a request is never answered");
            for (age_idx = 0; age_idx < BANKS * SIDS; age_idx = age_idx + 1)
                if (sid_open[age_idx] && cyc - sid_time[age_idx] > LIMIT_AGE)
                    hang("HANG: a snoop is never answered");
            if ((open_total != 0 || walk_open) &&
                cyc - last_move > LIMIT_QUIET)
                hang("HANG: nothing moves any more");
        end
    endtask
    integer edge_idx;
    always @(posedge clk) begin : bench_proc
        if (rst) begin
            l2r_valid  <= 4'd0;
            snp_valid  <= 4'd0;
            ans_ready  <= 4'd0;
            ready_draw <= 4'd0;
            stop_prev  <= 4'd0;
        end else if (running && !ended) begin
            cyc          = cyc + 1;
            cycles_total = cycles_total + 1;
            watch_requests;
            check_handshakes;
            for (edge_idx = 0; edge_idx < PORTS; edge_idx = edge_idx + 1)
                if (rsp_valid[edge_idx] && rsp_take[edge_idx])
                    check_answer(edge_idx);
            for (edge_idx = 0; edge_idx < BANKS; edge_idx = edge_idx + 1)
                l2_bank(edge_idx);
            if (flush_complete || clean_complete) begin
                last_move = cyc;
                if (!walk_open || flush_complete != walk_flush ||
                    clean_complete == walk_flush)
                    fail(-1, "unexpected flush or clean complete pulse");
                walk_open = 1'b0;
            end
            if (l2_error || amo_timeout || ecc_bad || ecc_fixed)
                hang("an error output of the cache is 1");
            watch_levels;
            stop_prev <= stop;
            if (cyc % 256 == 0) check_ages;
            if (cfg_verbose >= 1 && cfg_progress > 0)
                if (cyc % cfg_progress == 0) print_live;
        end
    end
    integer step_port;
    task step;
        begin
            @(negedge clk);
            req_valid = 4'd0;
            now_count = 0;
            for (step_port = 0; step_port < PORTS; step_port = step_port + 1)
                rsp_take[step_port] = !k_take_hold && (draw(100) < k_take);
        end
    endtask
    function integer window_line;
        input integer unused;
        integer bank;
        begin
            bank = (k_bank < 0) ? draw(BANKS) : k_bank;
            window_line = draw(k_tags) * SET_LINES +
                ((k_set_base + draw(k_sets)) % SETS) * BANKS + bank;
        end
    endfunction
    task new_page;
        input integer port;
        begin
            walk_line[port] = draw(LINES / PAGE_LINES) * PAGE_LINES;
            walk_step[port] = (port == 0) ? 1 : (1 + draw(3));
        end
    endtask
    integer gen_kind, gen_line, gen_size, gen_offset;
    reg [1:0] gen_rule;
    task try_port;
        input integer port;
        begin
            gen_rule = SC_ANY;
            gen_size = draw(4);
            if (port < 2) begin
                gen_kind = (ls_state == LS_IDLE && draw(100) < k_lr)
                           ? K_LR : K_LD;
            end else if (port == 2) begin
                gen_kind = (draw(100) < k_amo) ? K_AMO : K_ST;
                if (ls_state == LS_HELD && draw(100) < 25) begin
                    gen_kind = K_SC;
                end else if (ls_state == LS_IDLE && draw(1000) < k_badsc)
                begin
                    gen_kind = K_SC;
                    gen_rule = SC_MUST_FAIL;
                end
            end else begin
                gen_kind = (draw(100) < k_vec_store) ? K_VST : K_VLD;
            end
            if (k_stream != 0 && gen_kind != K_SC && gen_kind != K_LR)
                gen_line = walk_line[port];
            else if (draw(100) < k_hot)
                gen_line = hot_line[draw(8)];
            else
                gen_line = window_line(0);
            gen_offset = draw(65 - (1 << gen_size));
            if (gen_kind == K_LR || gen_kind == K_SC || gen_kind == K_AMO)
            begin
                gen_size   = 2 + draw(2);
                gen_offset = draw(64 >> gen_size) << gen_size;
            end
            if (port == 3) begin
                gen_size   = 3;
                gen_offset = 0;
            end
            if (gen_kind == K_SC && ls_state == LS_HELD) begin
                if (draw(100) < 90) begin
                    gen_line   = ls_line;
                    gen_size   = ls_size;
                    gen_offset = ls_offset;
                end
                if (ls_dead || gen_line != ls_line) gen_rule = SC_MUST_FAIL;
            end
            if (line_free(gen_line, kind_writes(gen_kind))) begin
                if (gen_kind == K_SC && ls_state == LS_IDLE)
                    goal(G_SC_NO_LR);
                if (gen_kind == K_SC && ls_state == LS_HELD && ls_dead)
                    goal(G_SC_KILLED);
                issue(port, gen_kind, gen_line, gen_offset, gen_size,
                      (port == 3) ? draw_line(0) : {448'd0, draw_word(0)},
                      draw(9), gen_rule);
                if (k_stream != 0 && gen_kind != K_SC && gen_kind != K_LR)
                begin
                    if ((walk_line[port] % PAGE_LINES) + walk_step[port] >=
                        PAGE_LINES)
                        new_page(port);
                    else
                        walk_line[port] = walk_line[port] + walk_step[port];
                end
            end
        end
    endtask
    integer drive_turn, drive_idx, drive_port;
    task drive_ports;
        begin
            drive_turn = drive_turn + 1;
            for (drive_idx = 0; drive_idx < PORTS; drive_idx = drive_idx + 1)
            begin
                drive_port = (drive_turn + drive_idx) % PORTS;
                if (may_send(drive_port) &&
                    draw(100) < k_send[drive_port])
                    try_port(drive_port);
            end
        end
    endtask
    task drain;
        begin
            k_take_hold = 1'b0;
            step;
            while (open_total != 0 && !ended) step;
        end
    endtask
    integer traffic_end;
    task traffic;
        input integer count;
        begin
            traffic_end = sent_loop + count;
            while (sent_loop < traffic_end && !ended) begin
                step;
                drive_ports;
            end
            drain;
        end
    endtask
    integer hot_idx;
    task pick_hot;
        begin
            for (hot_idx = 0; hot_idx < 8; hot_idx = hot_idx + 1)
                hot_line[hot_idx] = window_line(0);
            for (hot_idx = 0; hot_idx < PORTS; hot_idx = hot_idx + 1)
                new_page(hot_idx);
        end
    endtask
    task knobs_calm;
        begin
            k_send[0] = 80; k_send[1] = 80; k_send[2] = 80; k_send[3] = 50;
            k_tags = TAGS; k_sets = SETS; k_set_base = 0; k_bank = -1;
            k_hot = 30; k_stream = 0;
            k_lr = 0; k_amo = 0; k_badsc = 0; k_vec_store = 50;
            k_take = 100; k_take_hold = 1'b0;
            k_ready = 100; k_respond = 100;
            k_read_lat = 6; k_ack_lat = 4;
            k_answer = 100; k_snoop = 0; k_inv = 50; k_outside = 60;
            k_coupled = 1'b0; k_late = 1'b0;
            read_freeze = 1'b0; ack_freeze = 1'b0;
        end
    endtask
    task run_phase;
        input integer number;
        input integer count;
        begin
            knobs_calm;
            pf_enable = 1'b0;
            case (number)
                0: begin
                    phase_name = "HITS";
                    k_send[0] = 100; k_send[1] = 100;
                    k_send[2] = 100; k_send[3] = 100;
                    k_hot = 100;
                end
                1: begin
                    phase_name = "MISSES";
                    k_send[0] = 100; k_send[1] = 100; k_send[3] = 100;
                    k_hot = 0; k_read_lat = 120; k_ready = 60;
                    k_late = 1'b1;
                end
                2: begin
                    phase_name = "CONFLICT";
                    k_sets = 1 + draw(2); k_set_base = draw(SETS);
                    k_hot = 0; k_ack_lat = 60; k_snoop = 2;
                end
                3: begin
                    phase_name = "ATOMICS";
                    k_lr = 20; k_amo = 50; k_badsc = 20; k_hot = 80;
                    k_sets = 4; k_snoop = 3;
                end
                4: begin
                    phase_name = "VECTOR";
                    k_send[3] = 100; k_vec_store = 60; k_hot = 40;
                    k_sets = 4; k_set_base = draw(SETS); k_snoop = 2;
                end
                5: begin
                    phase_name = "SNOOPS";
                    k_snoop = 60; k_sets = 2; k_tags = 8; k_hot = 50;
                    k_set_base = draw(SETS); k_lr = 10; k_amo = 15;
                    k_answer = 60; k_coupled = draw(2);
                end
                6: begin
                    phase_name = "PRESSURE";
                    k_take = 15; k_ready = 20; k_respond = 25;
                    k_answer = 20; k_snoop = 5; k_late = 1'b1;
                    k_sets = 8; k_ack_lat = 80; k_read_lat = 40;
                    k_amo = 10;
                end
                7: begin
                    phase_name = "PREFETCH";
                    k_stream = 1; k_hot = 0; k_send[3] = 20;
                    k_read_lat = 30; k_snoop = 2; k_lr = 1;
                    if (cfg_prefetch != 0) begin
                        pf_enable = 1'b1;
                        pf_was_on = 1'b1;
                    end
                end
                default: begin
                    phase_name = "CHAOS";
                    k_send[0] = 20 + draw(81); k_send[1] = 20 + draw(81);
                    k_send[2] = 20 + draw(81); k_send[3] = 10 + draw(91);
                    k_tags = 5 + draw(12); k_sets = 1 + draw(SETS);
                    k_set_base = draw(SETS);
                    k_bank = (draw(4) == 0) ? draw(BANKS) : -1;
                    k_hot = draw(80); k_lr = draw(20); k_amo = draw(40);
                    k_badsc = draw(10); k_vec_store = draw(101);
                    k_take = 20 + draw(81); k_ready = 20 + draw(81);
                    k_respond = 20 + draw(81); k_answer = 20 + draw(81);
                    k_read_lat = draw(100); k_ack_lat = draw(100);
                    k_snoop = draw(30); k_inv = draw(101);
                    k_outside = draw(101); k_coupled = draw(2);
                    k_late = draw(2);
                    if (cfg_prefetch != 0 && draw(2) == 1) begin
                        pf_enable = 1'b1;
                        pf_was_on = 1'b1;
                    end
                end
            endcase
            pick_hot;
            phase_line;
            traffic(count);
        end
    endtask
    task phase_line;
        begin
            if (cfg_verbose >= 1)
                $display("[loop %0d/%0d seed %0d] cycle %0d ---- phase %0s",
                         loop_no, cfg_loops, loop_seed, cyc, phase_name);
        end
    endtask
    task send_one;
        input integer port;
        input integer kind;
        input integer line;
        input integer offset;
        input integer size;
        input [511:0] data;
        input [3:0]   operation;
        input [1:0]   sc_rule;
        begin
            step;
            while (!ended && !(may_send(port) &&
                               line_free(line, kind_writes(kind)))) step;
            if (!ended)
                issue(port, kind, line, offset, size, data, operation,
                      sc_rule);
        end
    endtask
    integer quiet_count, quiet_bank, quiet_steps;
    reg     quiet_now;
    task settle;
        begin
            k_snoop     = 0;
            pf_enable   = 1'b0;
            read_freeze = 1'b0;
            ack_freeze  = 1'b0;
            quiet_count = 0;
            quiet_steps = 0;
            while (quiet_count < 80 && !ended) begin
                step;
                quiet_steps = quiet_steps + 1;
                if (quiet_steps > LIMIT_QUIET)
                    hang("HANG: the L2 side never becomes quiet");
                quiet_now = (open_total == 0) && (l2q_valid == 4'd0);
                for (quiet_bank = 0; quiet_bank < BANKS;
                     quiet_bank = quiet_bank + 1)
                    if (t_count[quiet_bank] != 0 ||
                        sid_count[quiet_bank] != 0 ||
                        dq_head[quiet_bank] != dq_tail[quiet_bank])
                        quiet_now = 1'b0;
                quiet_count = quiet_now ? quiet_count + 1 : 0;
            end
        end
    endtask
    task walk_start;
        input is_flush;
        begin
            step;
            walk_open     = 1'b1;
            walk_flush    = is_flush;
            ls_dead       = 1'b1;
            last_move     = cyc;
            flush_request = is_flush;
            clean_request = !is_flush;
            goal(is_flush ? G_FLUSH : G_CLEAN);
            step;
            flush_request = 1'b0;
            clean_request = 1'b0;
        end
    endtask
    task walk_wait;
        begin
            while (walk_open && !ended) step;
        end
    endtask
    integer image_line, image_bad;
    task check_image;
        input after_flush;
        begin
            image_bad = 0;
            for (image_line = 0; image_line < LINES && !ended;
                 image_line = image_line + 1) begin
                if (version_low[image_line] != version_high[image_line])
                    fail(image_line, "bench: a write is still open");
                if (l2_stale[image_line] ||
                    l2_data[image_line] !== newest(image_line)) begin
                    image_bad = image_bad + 1;
                    fail_line(image_line, l2_data[image_line],
                              "FINAL IMAGE: L2 differs after the walk");
                end
                if (DIRCHECK != 0 && after_flush &&
                    l2_dir[image_line] != D_NONE)
                    fail(image_line, "line left L1D without a report");
            end
            if (cfg_verbose >= 1 && image_bad == 0)
                $display("[loop %0d/%0d seed %0d] cycle %0d L2 image compared after %0s: %0d lines equal",
                    loop_no, cfg_loops, loop_seed, cyc,
                    after_flush ? "flush" : "clean", LINES);
        end
    endtask
    integer sw_size, sw_offset, sw_line;
    task part_sweep;
        begin
            phase_name = "SWEEP";
            knobs_calm;
            pick_hot;
            phase_line;
            for (sw_size = 0; sw_size < 4; sw_size = sw_size + 1)
                for (sw_offset = 0; sw_offset + (1 << sw_size) <= 64;
                     sw_offset = sw_offset + 1) begin
                    sw_line = hot_line[draw(8)];
                    send_one(2, K_ST, sw_line, sw_offset, sw_size,
                             {448'd0, $random(seed_lsu), $random(seed_lsu)},
                             4'd0, SC_ANY);
                    send_one(draw(2), K_LD, sw_line, sw_offset, sw_size,
                             512'd0, 4'd0, SC_ANY);
                    send_one(draw(2), K_LD, hot_line[draw(8)], sw_offset,
                             sw_size, 512'd0, 4'd0, SC_ANY);
                end
            drain;
        end
    endtask
    integer am_op, am_size, am_line, am_offset, am_round;
    task part_amo;
        begin
            phase_name = "AMO SWEEP";
            knobs_calm;
            phase_line;
            for (am_op = 0; am_op < 9; am_op = am_op + 1)
                for (am_size = 2; am_size < 4; am_size = am_size + 1) begin
                    am_line   = window_line(0);
                    am_offset = draw(64 >> am_size) << am_size;
                    for (am_round = 0; am_round < 4; am_round = am_round + 1)
                        send_one(2, K_AMO, am_line, am_offset, am_size,
                                 {448'd0, draw_word(0)}, am_op, SC_ANY);
                    send_one(draw(2), K_LD, am_line, am_offset, am_size,
                             512'd0, 4'd0, SC_ANY);
                end
            drain;
        end
    endtask
    integer lr_round, lr_line, lr_size, lr_wait;
    task part_lrsc;
        begin
            phase_name = "LR SC";
            knobs_calm;
            settle;
            phase_line;
            if (ls_state == LS_HELD)
                send_one(2, K_SC, ls_line, ls_offset, ls_size,
                         {448'd0, draw_word(0)}, 4'd0, SC_ANY);
            drain;
            for (lr_round = 0; lr_round < 8 && !ended;
                 lr_round = lr_round + 1) begin
                lr_line = draw(TAGS) * SET_LINES + draw(SETS) * BANKS +
                          (lr_round % BANKS);
                lr_size = 2 + (lr_round / BANKS);
                send_one(lr_round % 2, K_LR, lr_line, 8, lr_size, 512'd0,
                         4'd0, SC_ANY);
                drain;
                repeat (40) step;
                send_one(2, K_SC, lr_line, 8, lr_size,
                         {448'd0, draw_word(0)}, 4'd0, SC_MUST_PASS);
                drain;
                goal(G_SC_NO_LR);
                send_one(2, K_SC, lr_line, 8, lr_size,
                         {448'd0, draw_word(0)}, 4'd0, SC_MUST_FAIL);
                drain;
                if (cfg_snoops != 0) begin
                    send_one(lr_round % 2, K_LR, lr_line, 16, lr_size,
                             512'd0, 4'd0, SC_ANY);
                    drain;
                    queue_snoop(lr_line, lr_round[0]);
                    lr_wait = 0;
                    while (!ls_dead && lr_wait < 2000 && !ended) begin
                        step;
                        lr_wait = lr_wait + 1;
                    end
                    if (!ls_dead) fail(lr_line, "directed snoop not answered");
                    goal(G_SC_KILLED);
                    send_one(2, K_SC, lr_line, 16, lr_size,
                             {448'd0, draw_word(0)}, 4'd0, SC_MUST_FAIL);
                    drain;
                end
            end
        end
    endtask
    task queue_snoop;
        input integer line;
        input         invalidate;
        begin
            dq_line[(line % BANKS)*DIRQ + (dq_tail[line % BANKS] % DIRQ)] =
                line;
            dq_inv[(line % BANKS)*DIRQ + (dq_tail[line % BANKS] % DIRQ)] =
                invalidate;
            dq_tail[line % BANKS] = dq_tail[line % BANKS] + 1;
        end
    endtask
    integer fi_idx, fi_tag, fi_line, fi_set, fi_held;
    reg     fi_full;
    task part_fill;
        begin
            phase_name = "FILL ALL";
            knobs_calm;
            settle;
            phase_line;
            fi_tag = draw(TAGS);
            for (fi_idx = 0; fi_idx < SET_LINES * WAYS && !ended;
                 fi_idx = fi_idx + 1) begin
                fi_line = ((fi_tag + fi_idx / SET_LINES) % TAGS) * SET_LINES +
                          (fi_idx % SET_LINES);
                send_one(3, K_VST, fi_line, 0, 3, draw_line(0), 4'd0,
                         SC_ANY);
            end
            drain;
            settle;
            for (fi_idx = 0; fi_idx < BANKS; fi_idx = fi_idx + 1) begin
                fi_full = 1'b1;
                for (fi_set = 0; fi_set < SETS; fi_set = fi_set + 1) begin
                    fi_held = 0;
                    for (fi_line = fi_set * BANKS + fi_idx; fi_line < LINES;
                         fi_line = fi_line + SET_LINES)
                        if (l2_dir[fi_line] != D_NONE) fi_held = fi_held + 1;
                    if (fi_held < WAYS) fi_full = 1'b0;
                end
                if (fi_full) goal_bit(G_LINES, fi_idx);
            end
            phase_name = "CLEAN";
            phase_line;
            walk_start(1'b0);
            walk_wait;
            settle;
            check_image(1'b0);
            phase_name = "READ ALL";
            phase_line;
            for (fi_idx = 0; fi_idx < SET_LINES * WAYS && !ended;
                 fi_idx = fi_idx + 1) begin
                fi_line = ((fi_tag + fi_idx / SET_LINES) % TAGS) * SET_LINES +
                          (fi_idx % SET_LINES);
                if (fi_idx % 4 == 3)
                    send_one(3, K_VLD, fi_line, 0, 3, 512'd0, 4'd0, SC_ANY);
                else
                    send_one(fi_idx % 2, K_LD, fi_line, draw(8) * 8, 3,
                             512'd0, 4'd0, SC_ANY);
            end
            drain;
        end
    endtask
    integer fu_bank, fu_time;
    task part_full;
        begin
            for (fu_bank = 0; fu_bank < BANKS && !ended;
                 fu_bank = fu_bank + 1) begin
                phase_name = "FULL BANK";
                knobs_calm;
                k_send[0] = 100; k_send[1] = 100;
                k_send[2] = 100; k_send[3] = 100;
                k_hot = 0; k_bank = fu_bank; k_late = 1'b1;
                phase_line;
                read_freeze = 1'b1;
                fu_time = 0;
                while (stop !== 4'hF && fu_time < 1500 && !ended) begin
                    step;
                    drive_ports;
                    fu_time = fu_time + 1;
                end
                repeat (30) begin
                    step;
                    drive_ports;
                end
                read_freeze = 1'b0;
                drain;
                phase_name = "FULL VICTIM";
                k_sets = 2; k_set_base = draw(SETS);
                phase_line;
                ack_freeze = 1'b1;
                repeat (600) begin
                    step;
                    drive_ports;
                end
                ack_freeze = 1'b0;
                drain;
            end
        end
    endtask
    integer rf_bank, rf_idx;
    task part_answers;
        begin
            for (rf_bank = 0; rf_bank < BANKS && !ended;
                 rf_bank = rf_bank + 1) begin
                phase_name = "FULL ANSWER";
                knobs_calm;
                k_send[0] = 100; k_send[1] = 100;
                k_send[2] = 100; k_send[3] = 100;
                k_hot = 100; k_bank = rf_bank; k_sets = 8;
                k_vec_store = 0;
                pick_hot;
                phase_line;
                for (rf_idx = 0; rf_idx < 8; rf_idx = rf_idx + 1)
                    send_one(2, K_ST, hot_line[rf_idx], 0, 3,
                             {448'd0, draw_word(0)}, 4'd0, SC_ANY);
                drain;
                k_take_hold = 1'b1;
                repeat (150) begin
                    step;
                    drive_ports;
                end
                k_take_hold = 1'b0;
                repeat (100) begin
                    step;
                    drive_ports;
                end
                drain;
            end
        end
    endtask
    integer sb_bank, sb_idx, sb_time, sb_count;
    reg     sb_ready;
    task part_snoop_buffer;
        begin
            phase_name = "SNOOP QUEUE";
            knobs_calm;
            settle;
            phase_line;
            for (sb_idx = 0; sb_idx < 12 * BANKS && !ended;
                 sb_idx = sb_idx + 1)
                send_one(3, K_VST, draw(TAGS) * SET_LINES + sb_idx, 0, 3,
                         draw_line(0), 4'd0, SC_ANY);
            drain;
            settle;
            ack_freeze = 1'b1;
            walk_start(1'b0);
            sb_time  = 0;
            sb_ready = 1'b0;
            while (!sb_ready && sb_time < 6000 && walk_open && !ended) begin
                step;
                sb_time  = sb_time + 1;
                sb_ready = 1'b1;
                for (sb_bank = 0; sb_bank < BANKS; sb_bank = sb_bank + 1)
                    if (w_count[sb_bank] < SLOTS) sb_ready = 1'b0;
            end
            if (cfg_snoops != 0) begin
                for (sb_bank = 0; sb_bank < BANKS; sb_bank = sb_bank + 1)
                begin
                    sb_count = 0;
                    for (sb_idx = 0; sb_idx < TRIDS; sb_idx = sb_idx + 1)
                        if (t_state[sb_bank*TRIDS + sb_idx] == T_WRITE &&
                            sb_count < SIDS &&
                            t_line[sb_bank*TRIDS + sb_idx] != OUTSIDE)
                        begin
                            queue_snoop(t_line[sb_bank*TRIDS + sb_idx],
                                        draw(2));
                            sb_count = sb_count + 1;
                        end
                end
                repeat (120) step;
            end
            ack_freeze = 1'b0;
            k_snoop    = 20;
            walk_wait;
            settle;
            check_image(1'b0);
        end
    endtask
    task part_flush;
        input last;
        begin
            phase_name = "FLUSH";
            settle;
            if (!last) begin
                knobs_calm;
                k_snoop = 10; k_answer = 50; k_ack_lat = 30; k_ready = 70;
            end
            phase_line;
            walk_start(1'b1);
            walk_wait;
            settle;
            check_image(1'b1);
        end
    endtask
    integer clr_idx, clr_word;
    reg [511:0] clr_data;
    task loop_begin;
        begin
            running       = 1'b0;
            rst           = 1'b1;
            req_valid     = 4'd0;
            flush_request = 1'b0;
            clean_request = 1'b0;
            pf_enable     = 1'b0;
            seed_lsu      = loop_seed * 32'd2654435 + 32'd17;
            seed_l2       = loop_seed * 32'd1103515 + 32'd12345;
            cyc = 0; last_move = 0; ev_total = 0; sent_loop = 0;
            open_total = 0; now_count = 0; drive_turn = 0;
            ls_state = LS_IDLE; ls_dead = 1'b0; ls_number = 0;
            ls_line = 0; ls_offset = 0; ls_size = 3;
            walk_open = 1'b0; walk_flush = 1'b0; pf_was_on = 1'b0;
            last_kind = 0; last_port = 0; last_line = 0; last_offset = 0;
            last_size = 0; last_latency = 0; last_miss = 1'b0;
            last_data = 64'd0; run_all_four = 0;
            held_req = 4'd0; held_ans = 4'd0; held_rsp = 4'd0;
            knobs_calm;
            for (clr_idx = 0; clr_idx <= LINES; clr_idx = clr_idx + 1) begin
                for (clr_word = 0; clr_word < 16; clr_word = clr_word + 1)
                    clr_data[clr_word*32 +: 32] =
                        (clr_idx * 32'h0001_0193 + clr_word) *
                        32'h0100_4B97 + loop_seed;
                l2_data[clr_idx]         = clr_data;
                history[clr_idx*HISTORY] = clr_data;
                version_low[clr_idx]  = 0;
                version_high[clr_idx] = 0;
                open_reqs[clr_idx]    = 0;
                read_count[clr_idx]   = 0;
                line_block[clr_idx]   = 1'b0;
                line_lock[clr_idx]    = 1'b0;
                l2_stale[clr_idx]     = 1'b0;
                l2_dir[clr_idx]       = D_NONE;
                l2_reads[clr_idx]     = 0;
                l2_writes[clr_idx]    = 0;
                l2_snooped[clr_idx]   = 1'b0;
            end
            for (clr_idx = 0; clr_idx < ENTRIES; clr_idx = clr_idx + 1)
                o_valid[clr_idx] = 1'b0;
            for (clr_idx = 0; clr_idx < PORTS; clr_idx = clr_idx + 1) begin
                open_port[clr_idx] = 0;
                stop_age[clr_idx]  = 0;
                walk_line[clr_idx] = 0;
                walk_step[clr_idx] = 1;
            end
            for (clr_idx = 0; clr_idx < 8; clr_idx = clr_idx + 1)
                hot_line[clr_idx] = 0;
            for (clr_idx = 0; clr_idx < BANKS*TRIDS; clr_idx = clr_idx + 1)
            begin
                t_state[clr_idx]  = T_FREE;
                t_line[clr_idx]   = 0;
                t_due[clr_idx]    = 0;
                t_unique[clr_idx] = 1'b0;
            end
            for (clr_idx = 0; clr_idx < BANKS*SIDS; clr_idx = clr_idx + 1)
            begin
                sid_open[clr_idx]  = 1'b0;
                sid_taken[clr_idx] = 1'b0;
                sid_line[clr_idx]  = 0;
                sid_inv[clr_idx]   = 1'b0;
                sid_write[clr_idx] = 1'b0;
                sid_wait[clr_idx]  = 1'b0;
                sid_evict[clr_idx] = 1'b0;
                sid_kills[clr_idx] = 1'b0;
                sid_ls[clr_idx]    = 0;
                sid_time[clr_idx]  = 0;
            end
            for (clr_idx = 0; clr_idx < BANKS; clr_idx = clr_idx + 1) begin
                t_count[clr_idx]   = 0;
                w_count[clr_idx]   = 0;
                r_busy[clr_idx]    = 1'b0;
                r_trid[clr_idx]    = 0;
                r_line[clr_idx]    = 0;
                r_read[clr_idx]    = 1'b0;
                s_busy[clr_idx]    = 1'b0;
                s_sid[clr_idx]     = 0;
                sid_count[clr_idx] = 0;
                dq_head[clr_idx]   = 0;
                dq_tail[clr_idx]   = 0;
                recent_next[clr_idx] = 0;
            end
            for (clr_idx = 0; clr_idx < BANKS*8; clr_idx = clr_idx + 1)
                recent_line[clr_idx] = clr_idx / 8;
            repeat (10) @(negedge clk);
            rst     = 1'b0;
            running = 1'b1;
            repeat (30) step;
        end
    endtask
    integer ph_first, ph_idx;
    task run_loop;
        begin
            errors_at_start = errors;
            phase_name = "RESET";
            loop_begin;
            part_sweep;
            part_amo;
            part_lrsc;
            part_fill;
            ph_first = draw(9);
            for (ph_idx = 0; ph_idx < 9 && !ended; ph_idx = ph_idx + 1) begin
                run_phase((ph_first + ph_idx) % 9, cfg_ops / 10 + 1);
                if (ph_idx == 2 && !ended) part_full;
                if (ph_idx == 4 && !ended) part_answers;
                if (ph_idx == 5 && !ended) part_flush(1'b0);
                if (ph_idx == 6 && !ended) part_snoop_buffer;
            end
            if (!ended) run_phase(8, cfg_ops / 10 + 1);
            if (!ended) part_flush(1'b1);
            if (!ended) begin
                if (errors != errors_at_start)
                    loops_failed = loops_failed + 1;
                $display("LOOP %0d of %0d: %0s  seed %0d, %0d requests, %0d cycles, %0d errors",
                    loop_no, cfg_loops,
                    (errors == errors_at_start) ? "PASS" : "FAIL",
                    loop_seed, sent_loop, cyc, errors - errors_at_start);
            end
        end
    endtask
    integer rep_idx, goals_missing;
    task print_report;
        begin
            $display("");
            $display("==== numbers ====");
            $display("cycles %0d, requests sent %0d, answered %0d",
                     cycles_total, sent_total, done_total);
            $display("answers: load %0d, store %0d, LR %0d, SC %0d, AMO %0d, vector load %0d, vector store %0d",
                kind_count[0], kind_count[1], kind_count[2], kind_count[3],
                kind_count[4], kind_count[5], kind_count[6]);
            $display("longest latency per port %0d / %0d / %0d / %0d, longest run of 4-port cycles %0d",
                latency_max[0], latency_max[1], latency_max[2],
                latency_max[3], run_all_four_max);
            if (PROBES != 0) begin
                $display("highest fill, bank 0..3: tracker %0d %0d %0d %0d of %0d; MSHR %0d %0d %0d %0d of %0d; victim cache %0d %0d %0d %0d of %0d",
                    max_tracker[0], max_tracker[1], max_tracker[2],
                    max_tracker[3], `L1D_TRK_ENTRIES,
                    max_mshr[0], max_mshr[1], max_mshr[2], max_mshr[3],
                    MSHRS, max_vc[0], max_vc[1], max_vc[2], max_vc[3],
                    SLOTS);
                $display("highest fill, bank 0..3: snoop buffer %0d %0d %0d %0d of %0d; vector stores %0d %0d %0d %0d of %0d",
                    max_snp[0], max_snp[1], max_snp[2], max_snp[3],
                    SNP_DEPTH, max_vec[0], max_vec[1], max_vec[2],
                    max_vec[3], `L1D_VEC_SLOTS);
                $display("highest fill, port 0..3: skid %0d %0d %0d %0d of %0d; response FIFO %0d %0d %0d %0d of %0d",
                    max_skid[0], max_skid[1], max_skid[2], max_skid[3],
                    `L1D_PORT_QUEUE_DEPTH, max_rspfifo[0], max_rspfifo[1],
                    max_rspfifo[2], max_rspfifo[3], `L1D_RESP_FIFO_DEPTH);
            end
            $display("==== coverage (seen / needed) ====");
            goals_missing = 0;
            for (rep_idx = 0; rep_idx < GOALS; rep_idx = rep_idx + 1) begin
                if (goal_need[rep_idx] == 0 ||
                    (goal_inside[rep_idx] && PROBES == 0)) begin
                    $display("COVER  off          %0d  %0s",
                             goal_seen[rep_idx], goal_name[rep_idx]);
                end else if (goal_seen[rep_idx] >= goal_need[rep_idx]) begin
                    $display("COVER  ok           %0d / %0d  %0s",
                             goal_seen[rep_idx], goal_need[rep_idx],
                             goal_name[rep_idx]);
                end else begin
                    goals_missing = goals_missing + 1;
                    $display("COVER  NOT COVERED  %0d / %0d  %0s",
                             goal_seen[rep_idx], goal_need[rep_idx],
                             goal_name[rep_idx]);
                end
            end
        end
    endtask
    task verdict;
        begin
            ended = 1'b1;
            print_report;
            $display("");
            if (goals_missing != 0)
                $display("COVERAGE INCOMPLETE: %0d goals NOT COVERED",
                         goals_missing);
            if (errors != 0)
                $display("TEST FAILED: tb_stress, %0d errors, last loop %0d (seed %0d), %0d earlier loops failed",
                         errors, loop_no, loop_seed, loops_failed);
            else if (done_total == 0)
                $display("TEST FAILED: tb_stress, nothing was tested (LOOPS = 0?)");
            else if (goals_missing != 0 && cfg_strict != 0)
                $display("TEST FAILED: tb_stress, no error but %0d goals not covered (STRICT_COVER)",
                         goals_missing);
            else
                $display("TEST PASSED: tb_stress, %0d loops, first seed %0d, %0d requests, %0d goals not covered",
                         cfg_loops, cfg_seed, done_total, goals_missing);
            $finish;
        end
    endtask
    integer ini_idx;
    initial begin : main_proc
        cfg_loops      = `LOOPS;
        cfg_ops        = `OPS;
        cfg_seed       = `SEED;
        cfg_verbose    = `VERBOSE;
        cfg_progress   = `PROGRESS;
        cfg_max_errors = `MAX_ERRORS;
        cfg_shared     = `SHARED_PCT;
        cfg_ud         = `UD_PCT;
        cfg_snoops     = `SNOOPS;
        cfg_prefetch   = `PREFETCH;
        cfg_strict     = `STRICT_COVER;
        if ($value$plusargs("LOOPS=%d", cfg_loops)) ;
        if ($value$plusargs("OPS=%d", cfg_ops)) ;
        if ($value$plusargs("SEED=%d", cfg_seed)) ;
        if ($value$plusargs("VERBOSE=%d", cfg_verbose)) ;
        if ($value$plusargs("PROGRESS=%d", cfg_progress)) ;
        if ($value$plusargs("MAX_ERRORS=%d", cfg_max_errors)) ;
        if ($value$plusargs("SHARED_PCT=%d", cfg_shared)) ;
        if ($value$plusargs("UD_PCT=%d", cfg_ud)) ;
        if ($value$plusargs("SNOOPS=%d", cfg_snoops)) ;
        if ($value$plusargs("PREFETCH=%d", cfg_prefetch)) ;
        if ($value$plusargs("STRICT_COVER=%d", cfg_strict)) ;
        ended = 1'b0; running = 1'b0; errors = 0; loops_failed = 0;
        cyc = 0; cycles_total = 0; sent_total = 0; done_total = 0;
        run_all_four_max = 0; goals_missing = 0; loop_no = 0;
        loop_seed = cfg_seed;
        stop_prev = 4'd0; ready_draw = 4'd0;
        for (ini_idx = 0; ini_idx < 7; ini_idx = ini_idx + 1)
            kind_count[ini_idx] = 0;
        for (ini_idx = 0; ini_idx < 4; ini_idx = ini_idx + 1) begin
            latency_max[ini_idx] = 0;
            max_tracker[ini_idx] = 0;
            max_mshr[ini_idx]    = 0;
            max_vc[ini_idx]      = 0;
            max_snp[ini_idx]     = 0;
            max_vec[ini_idx]     = 0;
            max_skid[ini_idx]    = 0;
            max_rspfifo[ini_idx] = 0;
        end
        goals_setup;
        $display("tb_stress: %0d loops, %0d random requests per loop, first seed %0d, %0d sets, shared %0d %%, UD %0d %%, snoops %0d, prefetch %0d, verbose %0d",
            cfg_loops, cfg_ops, cfg_seed, SETS, cfg_shared, cfg_ud,
            cfg_snoops, cfg_prefetch, cfg_verbose);
        for (loop_no = 1; loop_no <= cfg_loops && !ended;
             loop_no = loop_no + 1) begin
            loop_seed = cfg_seed + loop_no - 1;
            run_loop;
        end
        if (!ended) begin
            loop_no = cfg_loops;
            verdict;
        end
    end
endmodule
`default_nettype wire
