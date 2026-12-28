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
`ifndef CHAIN
`define CHAIN 64
`endif
`ifndef CORNERS
`define CORNERS 1
`endif
`ifndef TRIES
`define TRIES 200
`endif
`ifndef STARVE
`define STARVE 100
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
`define SHARED_PCT 30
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
`ifndef STRICT_PROGRESS
`define STRICT_PROGRESS 0
`endif
`ifndef STRESS_SETS
`define STRESS_SETS 64
`endif
module tb_amo_stress;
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
    localparam [1:0] SC_SEEN = 2'd3;
    localparam [1:0] SM_PLAIN = 2'd0;
    localparam [1:0] SM_LOCKED = 2'd1;
    localparam [1:0] SM_RACE = 2'd2;
    localparam P_MISS = 0, P_EXCL = 1, P_DIRTY = 2, P_SHARED = 3,
               P_VICTIM = 4, P_WB = 5, P_PEND = 6;
    localparam PLACES = 7;
    localparam [1:0] GR_RANDOM = 2'd0, GR_EXCL = 2'd1, GR_SHARED = 2'd2;
    localparam LIMIT_BACKOFF = 12000;
    localparam WAIT_BOUND = 3000;
    integer cfg_loops, cfg_ops, cfg_seed, cfg_verbose, cfg_progress;
    integer cfg_max_errors, cfg_shared, cfg_ud, cfg_snoops, cfg_prefetch;
    integer cfg_strict, cfg_strict_progress;
    integer cfg_chain, cfg_corners, cfg_tries, cfg_starve;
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
    integer      last_kind, last_port, last_line, last_offset;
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
    reg [3:0]    o_op      [0:ENTRIES-1];
    reg [63:0]   o_operand [0:ENTRIES-1];
    reg [63:0]   o_result  [0:ENTRIES-1];
    reg          o_safe    [0:ENTRIES-1];
    integer      o_chain   [0:ENTRIES-1];
    integer      o_snoops  [0:ENTRIES-1];
    reg          o_starved [0:ENTRIES-1];
    integer      o_starve_time [0:ENTRIES-1];
    integer      open_unsafe [0:LINES];
    integer      open_amo    [0:LINES];
    reg          line_race   [0:LINES];
    integer      ls_prev;
    reg [63:0]   lr_data;
    reg          sc_ok_last;
    integer      sc_failed_quiet;
    reg [1:0]    sid_mode   [0:BANKS*SIDS-1];
    integer      sid_low    [0:BANKS*SIDS-1];
    reg [1:0]    dq_mode    [0:BANKS*DIRQ-1];
    integer      drain_line [0:BANKS-1];
    reg          snoop_off;
    reg          contest_on;
    integer      contest_line, contest_offset;
    integer      contest_outside;
    integer      hot_word [0:LINES];
    integer      bank_amos   [0:BANKS-1];
    integer      place_count [0:PLACES-1];
    reg [511:0]  o_wide    [0:ENTRIES-1];
    reg [3:0]    ev_op     [0:EVENTS-1];
    reg [63:0]   ev_old    [0:EVENTS-1];
    reg [63:0]   ev_new    [0:EVENTS-1];
    integer      findings;
    integer      issue_chain;
    reg [63:0]   issue_pc;
    reg [1:0]    force_grant;
    integer      chain_open_max;
    integer k_send [0:PORTS-1];
    integer k_tags, k_sets;
    integer k_set_base;
    integer k_bank;
    integer k_hot;
    integer k_hot_lines;
    integer k_word;
    integer k_lr, k_amo, k_badsc;
    integer k_safe;
    integer k_vec_store;
    integer k_take;
    reg     k_take_hold;
    integer k_ready;
    integer k_respond;
    integer k_read_lat, k_ack_lat;
    integer k_answer;
    integer k_snoop;
    integer k_inv, k_outside;
    integer k_aim;
    reg     k_coupled;
    reg     k_late;
    reg     read_freeze;
    reg     ack_freeze;
    integer hot_line [0:7];
    localparam GOALS = 78;
    integer      goal_seen [0:GOALS-1];
    integer      goal_need [0:GOALS-1];
    reg [255:0]  goal_bits [0:GOALS-1];
    reg [8*50-1:0] goal_name [0:GOALS-1];
    reg          goal_inside [0:GOALS-1];
    localparam G_OP = 0, G_HALF = 1, G_OP_BANK = 2, G_CORNER = 3,
               G_AT = 4,
               G_KEEP_OLD = 11, G_TAKE_NEW = 12, G_EQUAL = 13,
               G_CARRY = 14, G_WRAP32 = 15, G_SAME = 16, G_CHAIN8 = 17,
               G_CHAIN = 18, G_GAP = 19, G_OPEN_INV = 20, G_OPEN_DOWN = 21,
               G_RACE = 22, G_RACE_SPLIT = 23, G_RACE_SC_FAIL = 24,
               G_RACE_SC_OK = 25, G_CONTEST = 26, G_LOOP_QUIET = 27,
               G_LOOP_BUSY = 28, G_LR = 29, G_LR_MOVED = 30, G_SC_OK = 31,
               G_SC_FAIL = 32, G_SC_KILLED = 33, G_SC_NO_LR = 34,
               G_SC_WORD = 35, G_SCENARIO = 36, G_MIX_LOAD = 37,
               G_MIX_STORE = 38, G_MIX_VLD = 39, G_MIX_VST = 40,
               G_S2_HIT = 41, G_S2_MSHR = 42, G_S2_ANY = 43, G_S2_VC = 44,
               G_AMO_FULL = 45,
               G_PORT_BANK = 46, G_VLD = 47, G_VST = 48, G_FAST = 49,
               G_MISS = 50, G_RD_PLAIN = 51, G_RD_UNIQUE = 52,
               G_SHARED = 53, G_UD = 54, G_WB = 55, G_EVICT = 56,
               G_KEEP = 57, G_CLEAN = 58, G_FLUSH = 59, G_SN_INV_D = 60,
               G_SN_DOWN_D = 61, G_SN_CLEAN = 62, G_SN_WAIT = 63,
               G_SN_WALK = 64, G_OUTSIDE = 65, G_SID8 = 66, G_PF = 67,
               G_STOP = 68, G_LATE = 69, G_REQ_STALL = 70,
               G_ANS_STALL = 71, G_RSP_STALL = 72, G_OPEN8 = 73,
               G_TRACKER = 74, G_MSHR = 75, G_VC = 76, G_SNPBUF = 77;
    integer      latency_max [0:PORTS-1];
    integer      amo_latency_max;
    integer      max_tracker [0:BANKS-1];
    integer      max_mshr    [0:BANKS-1];
    integer      max_vc      [0:BANKS-1];
    integer      max_snp     [0:BANKS-1];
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
        integer snoops_on, shared_on, corners_on;
        begin
            snoops_on  = (cfg_snoops != 0) ? 1 : 0;
            shared_on  = (cfg_shared != 0) ? 1 : 0;
            corners_on = (cfg_corners != 0) ? 1 : 0;
            goal_define(G_OP, 18, 0, "AMO: operation x size");
            goal_define(G_HALF, 18, 0, "32-bit AMO: operation x word half");
            goal_define(G_OP_BANK, 36, 0, "AMO: operation x bank");
            goal_define(G_CORNER, 1134 * corners_on, 0,
                        "AMO corner value cases");
            goal_define(G_AT + P_MISS, 18, 0, "AMO op x size: line absent");
            goal_define(G_AT + P_EXCL, 18, 0, "AMO op x size: clean, own");
            goal_define(G_AT + P_DIRTY, 18, 0, "AMO op x size: dirty");
            goal_define(G_AT + P_SHARED, 18 * shared_on, 0,
                        "AMO op x size: shared, needs upgrade");
            goal_define(G_AT + P_VICTIM, 18, 1,
                        "AMO op x size: in the victim cache");
            goal_define(G_AT + P_WB, 18, 0,
                        "AMO op x size: write-back in flight");
            goal_define(G_AT + P_PEND, 18, 0,
                        "AMO op x size: line being fetched");
            goal_define(G_KEEP_OLD, 8, 0, "MIN/MAX op x size: old stays");
            goal_define(G_TAKE_NEW, 8, 0, "MIN/MAX op x size: operand wins");
            goal_define(G_EQUAL, 8, 0, "MIN/MAX op x size: both equal");
            goal_define(G_CARRY, 1, 0, "64-bit ADD: carry from bit 31 to 32");
            goal_define(G_WRAP32, 1, 0, "32-bit ADD in the low half wraps");
            goal_define(G_SAME, 100, 0, "AMO sent, older AMO open, same word");
            goal_define(G_CHAIN8, 4, 0, "8 open AMOs on one line, per bank");
            goal_define(G_CHAIN, 8, 0, "directed chain kinds");
            goal_define(G_GAP, 96, 0, "AMO, 1..8 cycles, next: kind x line");
            goal_define(G_OPEN_INV, snoops_on, 0, "invalidate, AMO open");
            goal_define(G_OPEN_DOWN, snoops_on, 0, "downgrade, AMO open");
            goal_define(G_RACE, snoops_on, 0,
                        "foreign write while atomics are open");
            goal_define(G_RACE_SPLIT, snoops_on, 0,
                        "... after some of them, before others");
            goal_define(G_RACE_SC_FAIL, snoops_on, 0,
                        "foreign write just before an open SC");
            goal_define(G_RACE_SC_OK, snoops_on, 0,
                        "foreign write just after an open SC");
            goal_define(G_CONTEST, 4 * snoops_on, 0,
                        "two-core counter right, per bank");
            goal_define(G_LOOP_QUIET, 4, 0, "LR/SC counter loop alone, bank");
            goal_define(G_LOOP_BUSY, snoops_on, 0,
                        "LR/SC counter loop under snoops succeeds");
            goal_define(G_LR, 1, 0, "LR answered");
            goal_define(G_LR_MOVED, 1, 0, "LR while a reservation is held");
            goal_define(G_SC_OK, 1, 0, "SC success");
            goal_define(G_SC_FAIL, 1, 0, "SC fail");
            goal_define(G_SC_KILLED, 1, 0, "SC sent, reservation was ended");
            goal_define(G_SC_NO_LR, 1, 0, "SC without LR");
            goal_define(G_SC_WORD, 1, 0, "SC to another word of the line");
            goal_define(G_SCENARIO, 48 + 12 * snoops_on, 0,
                        "LR, something, SC: scenario x bank");
            goal_define(G_MIX_LOAD, 1, 0, "load sent, AMO open on the line");
            goal_define(G_MIX_STORE, 1, 0, "store sent, AMO open on line");
            goal_define(G_MIX_VLD, 1, 0, "vector load sent, AMO open");
            goal_define(G_MIX_VST, 1, 0, "vector store sent, AMO open");
            goal_define(G_S2_HIT, 4, 1, "AMO in S2: hit, answered, bank");
            goal_define(G_S2_MSHR, 4, 1, "AMO in S2: waits for an MSHR, bank");
            goal_define(G_S2_ANY, 1, 1, "AMO in S2: waits for any MSHR");
            goal_define(G_S2_VC, 1, 1, "AMO in S2: waits for a write-back");
            goal_define(G_AMO_FULL, 4, 1,
                        "tracker full with an AMO open, per bank");
            goal_define(G_PORT_BANK, 16, 0, "port and bank pairs answered");
            goal_define(G_VLD, 1, 0, "vector load");
            goal_define(G_VST, 1, 0, "vector store");
            goal_define(G_FAST, 1, 0, "AMO answered in 4 cycles");
            goal_define(G_MISS, 1, 0, "AMO that needed an L2 read");
            goal_define(G_RD_PLAIN, 1, 0, "L2 read, plain");
            goal_define(G_RD_UNIQUE, 1, 0, "L2 read, unique");
            goal_define(G_SHARED, shared_on, 0, "line granted shared");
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
            goal_define(G_LATE, 4, 0, "late request in a stop cycle, port");
            goal_define(G_REQ_STALL, 4, 0, "L2 request held, per bank");
            goal_define(G_ANS_STALL, 4 * snoops_on, 0,
                        "snoop answer held, per bank");
            goal_define(G_RSP_STALL, 4, 0, "LSU answer held, per port");
            goal_define(G_OPEN8, 4, 0, "8 open requests, per port");
            goal_define(G_TRACKER, 4, 1, "request tracker full, per bank");
            goal_define(G_MSHR, 4, 1, "all MSHRs busy, per bank");
            goal_define(G_VC, 4, 1, "victim cache full, per bank");
            goal_define(G_SNPBUF, 4 * snoops_on, 1,
                        "snoop buffer full, per bank");
        end
    endtask
    wire [31:0] tracker_used;
    wire [31:0] mshr_used;
    wire [31:0] vc_used;
    wire [31:0] snpbuf_used;
    wire [31:0] vc_slot_valid;
    wire [4*8*58-1:0] vc_slot_line;
    wire [3:0]  s2_amo_now;
    wire [3:0]  s2_answer_now;
    wire [3:0]  s2_action_now;
    wire [11:0] s2_action_code;
    genvar probe_bank;
    genvar probe_slot;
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
                assign vc_slot_line[probe_bank*8*58 +: 8*58] =
                    dut.g_bank[probe_bank].u_bank.vc_slot_line_addr_flat;
                for (probe_slot = 0; probe_slot < 8;
                     probe_slot = probe_slot + 1) begin : g_slot
                    assign vc_slot_valid[probe_bank*8 + probe_slot] =
                        (dut.g_bank[probe_bank].u_bank.u_victim_cache
                            .slot_state[probe_slot] == 2'd1);
                end
                assign s2_amo_now[probe_bank] =
                    dut.g_bank[probe_bank].u_bank.u_bank_s2.s2_live &&
                    dut.g_bank[probe_bank].u_bank.u_bank_s2.s2_is_amo;
                assign s2_answer_now[probe_bank] =
                    dut.g_bank[probe_bank].u_bank.u_bank_s2.s2_rsp_valid;
                assign s2_action_now[probe_bank] =
                    dut.g_bank[probe_bank].u_bank.u_bank_s2.s2_action_valid;
                assign s2_action_code[probe_bank*3 +: 3] =
                    dut.g_bank[probe_bank].u_bank.u_bank_s2.s2_action_code;
                assign snpbuf_used[probe_bank*8 +: 8] = place_used;
                always @(negedge clk) begin : snoop_places_proc
                    for (place = 0; place < SNP_DEPTH; place = place + 1)
                        place_used[place] = dut.g_bank[probe_bank].u_bank
                            .u_bank_s0.u_snp.entry_valid_q[place];
                end
                initial place_used = 8'd0;
            end
        end else begin : g_no_probes
            assign tracker_used   = 32'd0;
            assign mshr_used      = 32'd0;
            assign vc_used        = 32'd0;
            assign snpbuf_used    = 32'd0;
            assign vc_slot_valid  = 32'd0;
            assign vc_slot_line   = {(4*8*58){1'b0}};
            assign s2_amo_now     = 4'd0;
            assign s2_answer_now  = 4'd0;
            assign s2_action_now  = 4'd0;
            assign s2_action_code = 12'd0;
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
    function [63:0] corner_value;
        input integer number;
        input integer size;
        begin
            case (number)
                0:       corner_value = 64'd0;
                1:       corner_value = 64'hFFFF_FFFF_FFFF_FFFF;
                2:       corner_value = (size == 3)
                                        ? 64'h8000_0000_0000_0000
                                        : 64'h0000_0000_8000_0000;
                3:       corner_value = (size == 3)
                                        ? 64'h7FFF_FFFF_FFFF_FFFF
                                        : 64'h0000_0000_7FFF_FFFF;
                4:       corner_value = 64'd1;
                default: corner_value = {$random(seed_lsu),
                                         $random(seed_lsu)};
            endcase
            if (size == 2)
                corner_value = {$random(seed_lsu), corner_value[31:0]};
        end
    endfunction
    function [63:0] draw_word;
        input integer size;
        begin
            if (draw(10) < 6) draw_word = corner_value(5, size);
            else              draw_word = corner_value(draw(5), size);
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
        reg [63:0] left_value;
        reg [63:0] right_value;
        reg [63:0] left_key;
        reg [63:0] right_key;
        reg [63:0] sign_turn;
        reg        left_is_less;
        begin
            left_value  = old_value & size_mask(size);
            right_value = operand & size_mask(size);
            sign_turn   = 64'd0;
            if (operation == 4'd5 || operation == 4'd6)
                sign_turn = (size == 3) ? 64'h8000_0000_0000_0000
                                        : 64'h0000_0000_8000_0000;
            left_key     = left_value ^ sign_turn;
            right_key    = right_value ^ sign_turn;
            left_is_less = (left_key < right_key);
            case (operation)
                4'd0:    amo_result = right_value;
                4'd1:    amo_result = left_value + right_value;
                4'd2:    amo_result = left_value ^ right_value;
                4'd3:    amo_result = left_value & right_value;
                4'd4:    amo_result = left_value | right_value;
                4'd5,
                4'd7:    amo_result = left_is_less ? left_value : right_value;
                default: amo_result = left_is_less ? right_value : left_value;
            endcase
            amo_result = amo_result & size_mask(size);
        end
    endfunction
    function [8*4-1:0] op_name;
        input [3:0] operation;
        begin
            case (operation)
                4'd0:    op_name = "SWAP";
                4'd1:    op_name = "ADD";
                4'd2:    op_name = "XOR";
                4'd3:    op_name = "AND";
                4'd4:    op_name = "OR";
                4'd5:    op_name = "MIN";
                4'd6:    op_name = "MAX";
                4'd7:    op_name = "MINU";
                4'd8:    op_name = "MAXU";
                default: op_name = "?";
            endcase
        end
    endfunction
    function [8*24-1:0] place_name;
        input integer number;
        begin
            case (number)
                P_MISS:   place_name = "not in L1D";
                P_EXCL:   place_name = "clean, own";
                P_DIRTY:  place_name = "dirty";
                P_SHARED: place_name = "shared";
                P_VICTIM: place_name = "victim cache";
                P_WB:     place_name = "write-back in flight";
                default:  place_name = "being fetched";
            endcase
        end
    endfunction
    function in_victim;
        input integer line;
        integer slot;
        reg [63:0] address;
        begin
            in_victim = 1'b0;
            address   = line_address(line);
            for (slot = 0; slot < 8; slot = slot + 1)
                if (vc_slot_valid[(line % BANKS)*8 + slot] === 1'b1 &&
                    vc_slot_line[((line % BANKS)*8 + slot)*58 +: 58]
                    === address[63:6])
                    in_victim = 1'b1;
        end
    endfunction
    function integer line_place;
        input integer line;
        begin
            if (l2_reads[line] != 0)        line_place = P_PEND;
            else if (l2_writes[line] != 0)  line_place = P_WB;
            else if (in_victim(line))       line_place = P_VICTIM;
            else if (l2_dir[line] == D_NONE)   line_place = P_MISS;
            else if (l2_dir[line] == D_SHARED) line_place = P_SHARED;
            else if (l2_stale[line] || l2_data[line] !== newest(line))
                line_place = P_DIRTY;
            else line_place = P_EXCL;
        end
    endfunction
    function [511:0] line_after;
        input [511:0] data;
        input integer kind;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [511:0] value;
        begin
            case (kind)
                K_ST, K_SC: line_after = write_bytes(data, offset, size,
                                                     value[63:0]);
                K_AMO: line_after = write_bytes(data, offset, size,
                           amo_result(operation, size,
                               read_bytes(data, offset, size), value[63:0]));
                K_VST:   line_after = value;
                default: line_after = data;
            endcase
        end
    endfunction
    function is_safe;
        input integer line;
        input integer kind;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [511:0] value;
        begin
            is_safe = 1'b0;
            if (kind == K_SC || (kind == K_AMO && operation <= 4'd2 &&
                                 (value[63:0] & size_mask(size)) != 64'd0))
                is_safe = !known_version(line,
                    line_after(newest(line), kind, offset, size, operation,
                               value));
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
                    if (ev_what[place] == K_AMO)
                        $display("    %8d  P%0d send   AMO %0s @%h %0d B operand %h, old %h -> new %h",
                            ev_cycle[place], ev_port[place],
                            op_name(ev_op[place]), address,
                            (1 << ev_size[place]), ev_data[place],
                            ev_old[place], ev_new[place]);
                    else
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
                    $display("    %8d  B%0d WRITE BY ANOTHER CORE @%h data %h, %0d open atomics come after it",
                        ev_cycle[place], ev_port[place], address,
                        ev_data[place], ev_what[place]);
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
        input [3:0]   operation;
        input [63:0]  old_word;
        input [63:0]  new_word;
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
            ev_op[log_place]     = operation;
            ev_old[log_place]    = old_word;
            ev_new[log_place]    = new_word;
            ev_total             = ev_total + 1;
            if (cfg_verbose >= 3 ||
                (cfg_verbose == 2 && kind == E_DONE))
                print_event(log_place);
        end
    endtask
    task log_line_event;
        input integer kind;
        input integer line;
        input integer bank;
        input integer what;
        input [511:0] data;
        reg [511:0] shifted;
        begin
            shifted = data >> (hot_word[line] * 8);
            log_event(kind, line, bank, what, hot_word[line], 3,
                      shifted[63:0], 4'd0, 64'd0, 64'd0);
        end
    endtask
    integer hist_step, hist_found, hist_place;
    task print_history;
        input integer line;
        input integer word;
        begin
            if (word >= 0)
                $display("  last operations on this 8-byte word and on its whole line (newest first):");
            else
                $display("  last operations on this line (newest first):");
            hist_found = 0;
            for (hist_step = 1; hist_step <= EVENTS &&
                 hist_step <= ev_total && hist_found < 24;
                 hist_step = hist_step + 1) begin
                hist_place = (ev_total - hist_step) % EVENTS;
                if (ev_line[hist_place] == line &&
                    (word < 0 || ev_kind[hist_place] > E_DONE ||
                     ev_what[hist_place] >= K_VLD ||
                     (ev_offset[hist_place] / 8) == word ||
                     ((ev_offset[hist_place] + (1 << ev_size[hist_place])
                       - 1) / 8) == word)) begin
                    print_event(hist_place);
                    hist_found = hist_found + 1;
                end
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
            $display("  rerun only this loop: LOOPS=1 SEED=%0d OPS=%0d SETS=%0d CHAIN=%0d CORNERS=%0d TRIES=%0d STARVE=%0d SHARED_PCT=%0d UD_PCT=%0d SNOOPS=%0d PREFETCH=%0d VERBOSE=3 bash run_amo_stress_vivado.sh (or run_amo_stress_icarus.sh)",
                     loop_seed, cfg_ops, SETS, cfg_chain, cfg_corners,
                     cfg_tries, cfg_starve, cfg_shared, cfg_ud, cfg_snoops,
                     cfg_prefetch);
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
        input integer word;
        begin
            if (line >= 0 && line < LINES) print_history(line, word);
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
                error_tail(line, -1);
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
                error_tail(line, -1);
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
                $display("  port %0d, ROB index %0d, %0s, address %h, offset %0d, %0d bytes, sent at cycle %0d, %0d snoops since then",
                    entry / NIDX, entry % NIDX, kind_name(o_kind[entry]),
                    line_address(o_line[entry]) + o_offset[entry],
                    o_offset[entry], (o_kind[entry] >= K_VLD) ? 64
                                                 : (1 << o_size[entry]),
                    o_time[entry], o_snoops[entry]);
                if (o_kind[entry] >= K_VLD) begin
                    $display("  expected %h", o_expect[entry]);
                    $display("  got      %h", got);
                end else if (o_kind[entry] == K_AMO) begin
                    $display("  operation     AMO%0s, %0d bits",
                             op_name(o_op[entry]), 8 << o_size[entry]);
                    $display("  operand       %h", o_operand[entry]);
                    $display("  expected old  %h", o_expect[entry][63:0]);
                    $display("  got (old)     %h", got[63:0]);
                    $display("  expected new  %h", o_result[entry]);
                end else if (o_kind[entry] == K_SC) begin
                    $display("  SC data       %h", o_operand[entry]);
                    $display("  got (result)  %h  (0 = written, 1 = failed)",
                             got[63:0]);
                    $display("  reservation   line @%h, ended before the SC was sent: %b",
                             line_address(ls_line), ls_dead);
                end else begin
                    $display("  expected      %h", o_expect[entry][63:0]);
                    $display("  got           %h", got[63:0]);
                end
                if (o_chain[entry] >= 0)
                    $display("  counter chain: this answer must be %0d",
                             o_chain[entry]);
                error_tail(o_line[entry], (o_kind[entry] >= K_VLD) ? -1
                                          : o_offset[entry] / 8);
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
    integer watch_idx, watch_level;
    task watch_levels;
        begin
            for (watch_idx = 0; watch_idx < BANKS;
                 watch_idx = watch_idx + 1) begin
                watch_level = count_ones(tracker_used[watch_idx*8 +: 8]);
                if (watch_level > max_tracker[watch_idx])
                    max_tracker[watch_idx] = watch_level;
                if (watch_level == `L1D_TRK_ENTRIES) begin
                    goal_bit(G_TRACKER, watch_idx);
                    if (bank_amos[watch_idx] != 0)
                        goal_bit(G_AMO_FULL, watch_idx);
                end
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
                if (sid_count[watch_idx] == SIDS)
                    goal_bit(G_SID8, watch_idx);
                if (s2_amo_now[watch_idx] === 1'b1) begin
                    if (s2_answer_now[watch_idx] === 1'b1)
                        goal_bit(G_S2_HIT, watch_idx);
                    if (s2_action_now[watch_idx] === 1'b1)
                        case (s2_action_code[watch_idx*3 +: 3])
                            3'd1:    goal_bit(G_S2_MSHR, watch_idx);
                            3'd2:    goal(G_S2_ANY);
                            3'd3:    goal(G_S2_VC);
                            default: ;
                        endcase
                end
            end
            for (watch_idx = 0; watch_idx < PORTS;
                 watch_idx = watch_idx + 1) begin
                if (stop[watch_idx]) goal_bit(G_STOP, watch_idx);
                if (open_port[watch_idx] == NIDX)
                    goal_bit(G_OPEN8, watch_idx);
            end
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
    function kind_writes;
        input integer kind;
        begin
            kind_writes = (kind == K_ST) || (kind == K_SC) ||
                          (kind == K_AMO) || (kind == K_VST);
        end
    endfunction
    function line_ok;
        input integer line;
        input integer kind;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [511:0] value;
        integer place;
        begin
            line_ok = !line_block[line] && !line_lock[line];
            for (place = 0; place < now_count; place = place + 1)
                if (now_line[place] == line &&
                    (kind_writes(kind) || now_write[place]))
                    line_ok = 1'b0;
            if (line_ok && line_race[line])
                line_ok = is_safe(line, kind, offset, size, operation,
                                  value);
        end
    endfunction
    integer      ap_line;
    reg [511:0]  ap_old;
    reg [63:0]   ap_word;
    task apply_request;
        input integer entry;
        begin
            ap_line = o_line[entry];
            ap_old  = newest(ap_line);
            ap_word = read_bytes(ap_old, o_offset[entry], o_size[entry]);
            o_expect[entry] = 512'd0;
            o_result[entry] = ap_word;
            case (o_kind[entry])
                K_ST, K_SC: begin
                    o_result[entry] = o_operand[entry] &
                                      size_mask(o_size[entry]);
                    add_version(ap_line, write_bytes(ap_old, o_offset[entry],
                        o_size[entry], o_operand[entry]));
                end
                K_AMO: begin
                    o_expect[entry] = {448'd0, ap_word};
                    o_result[entry] = amo_result(o_op[entry], o_size[entry],
                                                 ap_word, o_operand[entry]);
                    add_version(ap_line, write_bytes(ap_old, o_offset[entry],
                        o_size[entry], o_result[entry]));
                end
                K_VST:   add_version(ap_line, o_wide[entry]);
                K_VLD:   o_expect[entry] = ap_old;
                default: o_expect[entry] = {448'd0, ap_word};
            endcase
            o_version[entry] = version_high[ap_line];
        end
    endtask
    integer cov_pair, cov_place, cov_pick;
    task cover_amo;
        input integer line;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [63:0]  operand;
        reg [63:0] old_value;
        reg [63:0] value;
        reg [32:0] low_sum;
        begin
            cov_pair  = operation * 2 + (size - 2);
            old_value = read_bytes(newest(line), offset, size);
            value     = operand & size_mask(size);
            goal_bit(G_OP, cov_pair);
            goal_bit(G_OP_BANK, operation * 4 + (line % BANKS));
            if (size == 2)
                goal_bit(G_HALF, operation * 2 + ((offset / 4) % 2));
            if (open_reqs[line] == 0 || l2_reads[line] != 0) begin
                cov_place = line_place(line);
                goal_bit(G_AT + cov_place, cov_pair);
                place_count[cov_place] = place_count[cov_place] + 1;
            end
            if (operation >= 4'd5) begin
                cov_pick = (operation - 5) * 2 + (size - 2);
                if (old_value == value)
                    goal_bit(G_EQUAL, cov_pick);
                else if (amo_result(operation, size, old_value, operand)
                         == old_value)
                    goal_bit(G_KEEP_OLD, cov_pick);
                else
                    goal_bit(G_TAKE_NEW, cov_pick);
            end
            if (operation == 4'd1) begin
                low_sum = {1'b0, old_value[31:0]} + {1'b0, value[31:0]};
                if (low_sum[32] && size == 3) goal(G_CARRY);
                if (low_sum[32] && size == 2 && (offset % 8) == 0)
                    goal(G_WRAP32);
            end
            if (open_amo[line] != 0 && hot_word[line] == offset)
                goal(G_SAME);
        end
    endtask
    integer iss_idx, iss_entry;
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
            if (stop[port]) goal_bit(G_LATE, port);
            req_valid[port]           = 1'b1;
            req_mid[port*2 +: 2]      = draw(2);
            req_idx[port*3 +: 3]      = iss_idx;
            req_addr[port*64 +: 64]   = line_address(line) + offset;
            if (port < 3) begin
                req_size[port*2 +: 2] = size;
                req_pc[port*64 +: 64] = (issue_pc != 64'd0) ? issue_pc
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
            if (open_amo[line] != 0) begin
                if (kind == K_LD || kind == K_LR) goal(G_MIX_LOAD);
                if (kind == K_ST)                 goal(G_MIX_STORE);
                if (kind == K_VLD)                goal(G_MIX_VLD);
                if (kind == K_VST)                goal(G_MIX_VST);
            end
            if (kind == K_AMO)
                cover_amo(line, offset, size, operation, data[63:0]);
            o_valid[iss_entry]    = 1'b1;
            o_kind[iss_entry]     = kind;
            o_line[iss_entry]     = line;
            o_offset[iss_entry]   = offset;
            o_size[iss_entry]     = size;
            o_op[iss_entry]       = operation;
            o_operand[iss_entry]  = data[63:0];
            o_wide[iss_entry]     = data;
            o_mid[iss_entry]      = req_mid[port*2 +: 2];
            o_time[iss_entry]     = cyc;
            o_reads[iss_entry]    = read_count[line];
            o_sc_rule[iss_entry]  = (kind == K_SC && sc_rule == SC_ANY)
                                    ? sc_rule_now(line) : sc_rule;
            o_chain[iss_entry]    = issue_chain;
            o_snoops[iss_entry]   = 0;
            o_starved[iss_entry]  = 1'b0;
            o_starve_time[iss_entry] = 0;
            o_safe[iss_entry] = is_safe(line, kind, offset, size, operation,
                                        data);
            apply_request(iss_entry);
            issue_chain           = -1;
            issue_pc              = 64'd0;
            open_reqs[line]       = open_reqs[line] + 1;
            if (!o_safe[iss_entry]) open_unsafe[line] = open_unsafe[line] + 1;
            open_port[port]       = open_port[port] + 1;
            open_total            = open_total + 1;
            sent_total            = sent_total + 1;
            sent_loop             = sent_loop + 1;
            now_line[now_count]   = line;
            now_write[now_count]  = kind_writes(kind);
            now_count             = now_count + 1;
            if (kind == K_AMO) begin
                open_amo[line]         = open_amo[line] + 1;
                bank_amos[line % BANKS] = bank_amos[line % BANKS] + 1;
                hot_word[line]         = offset;
                if (open_amo[line] > chain_open_max)
                    chain_open_max = open_amo[line];
                if (open_amo[line] == NIDX) goal_bit(G_CHAIN8, line % BANKS);
            end
            if (kind != K_SC && kind_writes(kind) && line == ls_line &&
                (ls_state == LS_LR || ls_state == LS_HELD))
                ls_dead = 1'b1;
            if (kind == K_LR) begin
                if (ls_state == LS_HELD) begin
                    ls_prev = ls_line;
                    goal(G_LR_MOVED);
                end
                ls_state  = LS_LR;
                ls_line   = line;
                ls_offset = offset;
                ls_size   = size;
                ls_number = ls_number + 1;
                ls_dead   = 1'b0;
            end
            if (kind == K_SC) begin
                if (ls_state == LS_IDLE) goal(G_SC_NO_LR);
                else if (ls_dead)        goal(G_SC_KILLED);
                if (ls_state == LS_HELD && line == ls_line &&
                    offset != ls_offset)
                    goal(G_SC_WORD);
                ls_state         = LS_SC;
                line_block[line] = 1'b1;
            end
            recent_line[(line % BANKS)*8 + recent_next[line % BANKS]] = line;
            recent_next[line % BANKS] = (recent_next[line % BANKS] + 1) % 8;
            log_event(E_SEND, line, port, kind, offset, size, data[63:0],
                      operation, o_expect[iss_entry][63:0],
                      o_result[iss_entry]);
        end
    endtask
    function [1:0] sc_rule_now;
        input integer line;
        begin
            if (ls_state != LS_HELD || ls_dead || line != ls_line)
                sc_rule_now = SC_MUST_FAIL;
            else
                sc_rule_now = SC_ANY;
        end
    endfunction
    integer      chk_entry, chk_line, chk_kind, chk_latency;
    integer eb_idx;
    task end_backoff;
        begin
            snoop_off = 1'b0;
            for (eb_idx = 0; eb_idx < ENTRIES; eb_idx = eb_idx + 1)
                if (o_valid[eb_idx] && eb_idx != chk_entry) begin
                    if (o_starved[eb_idx]) snoop_off = 1'b1;
                    if (o_line[eb_idx] == o_line[chk_entry])
                        o_snoops[eb_idx] = 0;
                end
        end
    endtask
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
                    K_AMO:
                        if (chk_data !== o_expect[chk_entry])
                            fail_answer(chk_entry, chk_data,
                                        "WRONG OLD VALUE OF AN AMO");
                    K_LD, K_LR, K_VLD:
                        if (chk_data !== o_expect[chk_entry])
                            fail_answer(chk_entry, chk_data,
                                        "WRONG READ DATA");
                    K_SC: check_sc;
                    default:
                        if (port == 2 && chk_data !== 512'd0)
                            fail_answer(chk_entry, chk_data,
                                        "data of a store answer is not 0");
                endcase
                if (o_chain[chk_entry] >= 0)
                    if (chk_data[31:0] !== o_chain[chk_entry])
                        fail_answer(chk_entry, chk_data,
                                    "ATOMIC ORDER: wrong place in the chain");
                if (kind_writes(chk_kind) && chk_kind != K_SC)
                    if (o_version[chk_entry] > version_low[chk_line])
                        version_low[chk_line] = o_version[chk_entry];
                if (chk_kind == K_LR) begin
                    ls_state = LS_HELD;
                    lr_data  = chk_data[63:0];
                    goal(G_LR);
                end
                kind_count[chk_kind] = kind_count[chk_kind] + 1;
                goal_bit(G_PORT_BANK, port * 4 + (chk_line % BANKS));
                if (chk_kind == K_VLD) goal(G_VLD);
                if (chk_kind == K_VST) goal(G_VST);
                if (chk_latency > latency_max[port])
                    latency_max[port] = chk_latency;
                last_miss = (read_count[chk_line] != o_reads[chk_entry]);
                if (chk_kind == K_AMO) begin
                    if (chk_latency == 4) goal(G_FAST);
                    if (last_miss)        goal(G_MISS);
                    if (chk_latency > amo_latency_max)
                        amo_latency_max = chk_latency;
                    open_amo[chk_line] = open_amo[chk_line] - 1;
                    bank_amos[chk_line % BANKS] =
                        bank_amos[chk_line % BANKS] - 1;
                end
                last_kind    = chk_kind;
                last_port    = port;
                last_line    = chk_line;
                last_offset  = o_offset[chk_entry];
                last_data    = chk_data[63:0];
                last_latency = chk_latency;
                log_event(E_DONE, chk_line, port, chk_kind,
                          o_offset[chk_entry], o_size[chk_entry],
                          chk_data[63:0], 4'd0, 64'd0, 64'd0);
                if (o_starved[chk_entry]) begin
                    $display("FINDING ends: the request on port %0d was answered %0d cycles after the snoops stopped",
                             port, cyc - o_starve_time[chk_entry]);
                    end_backoff;
                end
                o_valid[chk_entry]  = 1'b0;
                open_reqs[chk_line] = open_reqs[chk_line] - 1;
                if (!o_safe[chk_entry])
                    open_unsafe[chk_line] = open_unsafe[chk_line] - 1;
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
            sc_ok_last           = (chk_data === 512'd0);
            if (sc_ok_last) begin
                version_low[chk_line] = version_high[chk_line];
                goal(G_SC_OK);
                if (o_sc_rule[chk_entry] == SC_MUST_FAIL)
                    fail_answer(chk_entry, chk_data,
                                "SC SUCCEEDS WITHOUT A VALID RESERVATION");
            end else begin
                version_high[chk_line] = version_high[chk_line] - 1;
                goal(G_SC_FAIL);
                if (chk_data !== 512'd1)
                    fail_answer(chk_entry, chk_data,
                                "SC result is not 0 or 1");
                if (o_sc_rule[chk_entry] == SC_MUST_PASS)
                    fail_answer(chk_entry, chk_data,
                                "SC fails although nothing disturbed it");
                if (o_sc_rule[chk_entry] == SC_SEEN)
                    fail_answer(chk_entry, chk_data,
                                "SC answers failed, but its data was written");
                if (o_sc_rule[chk_entry] == SC_ANY &&
                    o_snoops[chk_entry] == 0)
                    sc_failed_quiet = sc_failed_quiet + 1;
            end
        end
    endtask
    wire [BANKS-1:0] l2_blocked;
    assign l2_blocked = {BANKS{k_coupled}} & snp_valid & ~snp_ready;
    assign l2q_ready  = ready_draw & ~l2_blocked;
    integer      m_line, m_place, m_trid, m_scan, m_start, m_found;
    reg [511:0]  m_data;
    reg          m_shared, m_dirty;
    integer fv_version, fv_count, fv_scan;
    task find_version;
        input integer line;
        input [511:0] data;
        begin
            fv_count   = 0;
            fv_version = version_high[line];
            for (fv_scan = version_low[line]; fv_scan <= version_high[line];
                 fv_scan = fv_scan + 1)
                if (history[line*HISTORY + (fv_scan % HISTORY)] === data)
                begin
                    fv_count   = fv_count + 1;
                    fv_version = fv_scan;
                end
        end
    endtask
    integer      ns_scan;
    task note_sc_data;
        input integer line;
        input [511:0] data;
        begin
            if (line_block[line] && data === newest(line)) begin
                find_version(line, data);
                if (fv_count == 1)
                    for (ns_scan = 2*NIDX; ns_scan < 3*NIDX;
                         ns_scan = ns_scan + 1)
                        if (o_valid[ns_scan] && o_kind[ns_scan] == K_SC &&
                            o_line[ns_scan] == line) begin
                            if (o_sc_rule[ns_scan] == SC_MUST_FAIL)
                                fail_answer(ns_scan, 512'd0,
                                    "an SC that must fail has written its data");
                            o_sc_rule[ns_scan] = SC_SEEN;
                        end
            end
        end
    endtask
    integer      ow_high, ow_scan, ow_found, ow_count, ow_entry;
    integer      ow_list [0:HISTORY-1];
    reg [511:0]  ow_data;
    reg [63:0]   ow_word;
    reg          ow_safe;
    task outside_write;
        input integer line;
        input integer after;
        input integer bank;
        begin
            ow_high  = version_high[line];
            ow_count = 0;
            for (ow_scan = after + 1; ow_scan <= ow_high;
                 ow_scan = ow_scan + 1) begin
                ow_found = -1;
                for (ow_entry = 0; ow_entry < ENTRIES;
                     ow_entry = ow_entry + 1)
                    if (o_valid[ow_entry] && o_line[ow_entry] == line &&
                        kind_writes(o_kind[ow_entry]) &&
                        o_version[ow_entry] == ow_scan)
                        ow_found = ow_entry;
                if (ow_found < 0)
                    fail(line, "bench: a version without an open request");
                else begin
                    ow_list[ow_count] = ow_found;
                    ow_count          = ow_count + 1;
                end
            end
            ow_data = history[line*HISTORY + (after % HISTORY)];
            if (contest_on && line == contest_line) begin
                ow_word = read_bytes(ow_data, contest_offset, 3) +
                          64'h0000_0001_0000_0000;
                ow_data = write_bytes(ow_data, contest_offset, 3, ow_word);
                contest_outside = contest_outside + 1;
            end else begin
                if (draw_l2(2) == 0)
                    ow_data = write_bytes(ow_data, (hot_word[line]/8)*8, 3,
                                  {$random(seed_l2), $random(seed_l2)});
                else
                    ow_data = write_bytes(ow_data, draw_l2(8) * 8, 3,
                                  {$random(seed_l2), $random(seed_l2)});
                ow_data = write_bytes(ow_data, draw_l2(64), 0,
                                      {32'd0, $random(seed_l2)});
            end
            version_high[line] = after;
            add_version(line, ow_data);
            version_low[line]  = version_high[line];
            l2_data[line]      = ow_data;
            l2_stale[line]     = 1'b0;
            goal(G_OUTSIDE);
            log_line_event(E_OUTWR, line, bank, ow_count, ow_data);
            for (ow_scan = 0; ow_scan < ow_count; ow_scan = ow_scan + 1)
            begin
                ow_entry = ow_list[ow_scan];
                ow_safe  = is_safe(line, o_kind[ow_entry], o_offset[ow_entry],
                                   o_size[ow_entry], o_op[ow_entry],
                                   {448'd0, o_operand[ow_entry]});
                if (o_safe[ow_entry] && !ow_safe)
                    open_unsafe[line] = open_unsafe[line] + 1;
                if (!o_safe[ow_entry] && ow_safe)
                    open_unsafe[line] = open_unsafe[line] - 1;
                o_safe[ow_entry] = ow_safe;
                apply_request(ow_list[ow_scan]);
                if (o_kind[ow_list[ow_scan]] == K_SC) begin
                    if (o_sc_rule[ow_list[ow_scan]] == SC_MUST_PASS)
                        fail(line, "bench: a race on a directed SC");
                    o_sc_rule[ow_list[ow_scan]] = SC_MUST_FAIL;
                    goal(G_RACE_SC_FAIL);
                end
            end
        end
    endtask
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
                log_line_event(E_ANSWER, m_line, bank, packet[3], m_data);
                if (sid_wait[m_place])
                    fail(m_line, "snoop answered before the write-back ack");
                if (packet[3] === 1'b1) begin
                    if (DIRCHECK != 0 && l2_dir[m_line] != D_UNIQUE &&
                        !sid_evict[m_place])
                        fail(m_line, "dirty answer, line was not unique");
                    if (!known_version(m_line, m_data))
                        fail_line(m_line, m_data,
                                  "WRONG DATA in a snoop answer");
                    note_sc_data(m_line, m_data);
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
                if (sid_mode[m_place] == SM_LOCKED) begin
                    outside_write(m_line, version_high[m_line], bank);
                    line_lock[m_line] = 1'b0;
                end
                if (sid_mode[m_place] == SM_RACE) begin
                    find_version(m_line, l2_data[m_line]);
                    if (fv_count > 1)
                        fail(m_line, "bench: two open versions are equal");
                    if (version_high[m_line] != version_low[m_line]) begin
                        goal(G_RACE);
                        if (fv_version > sid_low[m_place] &&
                            fv_version < version_high[m_line])
                            goal(G_RACE_SPLIT);
                    end
                    if (line_block[m_line] &&
                        fv_version == version_high[m_line] &&
                        fv_count == 1) begin
                        note_sc_data(m_line, l2_data[m_line]);
                        goal(G_RACE_SC_OK);
                    end
                    outside_write(m_line, fv_version, bank);
                    line_race[m_line] = 1'b0;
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
                log_line_event(E_WB, m_line, bank, packet[0], m_data);
                if (DIRCHECK != 0 && l2_dir[m_line] != D_UNIQUE)
                    fail(m_line, "write-back of a line that is not unique");
                if (!known_version(m_line, m_data))
                    fail_line(m_line, m_data, "WRONG WRITE-BACK DATA");
                note_sc_data(m_line, m_data);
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
                log_line_event(E_EVICT, m_line, bank, 0, m_data);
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
            if (m_line != OUTSIDE)
                log_line_event(E_READ, m_line, bank, packet[0], 512'd0);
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
                        m_shared = (force_grant == GR_SHARED) ||
                                   (force_grant == GR_RANDOM &&
                                    draw_l2(100) < cfg_shared);
                    if (!m_shared && force_grant == GR_RANDOM)
                        m_dirty = (draw_l2(100) < cfg_ud);
                    l2_dir[m_line] = m_shared ? D_SHARED : D_UNIQUE;
                    if (m_shared) goal(G_SHARED);
                    if (m_dirty) begin
                        goal(G_UD);
                        l2_data[m_line]  = ~m_data;
                        l2_stale[m_line] = 1'b1;
                    end
                    log_line_event(E_FILL, m_line, bank,
                              m_shared ? 2 : (m_dirty ? 1 : 0), m_data);
                end else if (!r_read[bank] && m_line != OUTSIDE) begin
                    log_line_event(E_ACK, m_line, bank, 0, 512'd0);
                end
                t_state[m_place] = T_OFFER;
                l2r_valid[bank] <= 1'b1;
                l2r_packet[bank*RSP_W +: RSP_W] <=
                    {2'b01, m_found[5:0], m_data, m_shared, m_dirty};
            end
        end
    endtask
    reg          sn_go, sn_inv, sn_directed, sn_drained;
    reg [1:0]    sn_mode;
    integer      sn_id;
    reg [63:0]   sn_address;
    task start_snoop;
        input integer bank;
        begin
            sn_go       = 1'b0;
            sn_inv      = 1'b1;
            sn_mode     = SM_PLAIN;
            sn_drained  = 1'b0;
            sn_directed = (dq_head[bank] != dq_tail[bank]);
            if (sn_directed) begin
                m_line  = dq_line[bank*DIRQ + (dq_head[bank] % DIRQ)];
                sn_inv  = dq_inv[bank*DIRQ + (dq_head[bank] % DIRQ)];
                sn_mode = dq_mode[bank*DIRQ + (dq_head[bank] % DIRQ)];
                sn_go   = 1'b1;
                if (sn_mode == SM_LOCKED &&
                    (open_reqs[m_line] != 0 || line_lock[m_line]))
                    sn_go = 1'b0;
                if (sn_mode == SM_RACE && open_unsafe[m_line] != 0)
                    sn_go = 1'b0;
            end else if (drain_line[bank] >= 0) begin
                m_line     = drain_line[bank];
                sn_mode    = SM_LOCKED;
                sn_drained = 1'b1;
                sn_go      = (open_reqs[m_line] == 0);
            end else if (cfg_snoops != 0 && !snoop_off &&
                         draw_l2(100) < k_snoop) begin
                sn_go = 1'b1;
                if (k_aim >= 0) begin
                    m_line = k_aim;
                    if ((m_line % BANKS) != bank) sn_go = 1'b0;
                end else if (draw_l2(100) < 60) begin
                    m_line = recent_line[bank*8 + draw_l2(8)];
                end else begin
                    m_line = draw_l2(k_tags) * SET_LINES +
                        ((k_set_base + draw_l2(k_sets)) % SETS) * BANKS +
                        bank;
                end
                sn_inv = (draw_l2(100) < k_inv);
                if (sn_go && sn_inv && draw_l2(100) < k_outside) begin
                    if (open_reqs[m_line] == 0 && !line_lock[m_line])
                        sn_mode = SM_LOCKED;
                    else if (open_unsafe[m_line] == 0)
                        sn_mode = SM_RACE;
                    else if (!line_lock[m_line] && !walk_open &&
                             draw_l2(4) == 0) begin
                        line_lock[m_line] = 1'b1;
                        drain_line[bank]  = m_line;
                        sn_go             = 1'b0;
                    end
                end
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
                sid_mode[m_place]  = sn_mode;
                sid_low[m_place]   = version_low[m_line];
                sid_wait[m_place]  = 1'b0;
                sid_evict[m_place] = 1'b0;
                sid_kills[m_place] = 1'b0;
                sid_time[m_place]  = cyc;
                sid_count[bank]    = sid_count[bank] + 1;
                l2_snooped[m_line] = 1'b1;
                if (sn_mode == SM_LOCKED) line_lock[m_line] = 1'b1;
                if (sn_mode == SM_RACE)   line_race[m_line] = 1'b1;
                if (sn_directed) dq_head[bank]    = dq_head[bank] + 1;
                if (sn_drained)  drain_line[bank] = -1;
                s_busy[bank] = 1'b1;
                s_sid[bank]  = sn_id;
                sn_address   = line_address(m_line) + draw_l2(64);
                snp_valid[bank] <= 1'b1;
                snp_packet[bank*SNP_W +: SNP_W] <=
                    {sn_address[59:0], sn_id[2:0], 1'b0, !sn_inv};
            end
        end
    endtask
    integer sc_scan;
    task count_snoop;
        input integer line;
        input         invalidate;
        begin
            for (sc_scan = 0; sc_scan < ENTRIES; sc_scan = sc_scan + 1)
                if (o_valid[sc_scan] && o_line[sc_scan] == line)
                    o_snoops[sc_scan] = o_snoops[sc_scan] + 1;
            if (open_amo[line] != 0)
                goal(invalidate ? G_OPEN_INV : G_OPEN_DOWN);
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
                count_snoop(m_line, sid_inv[m_place]);
                log_line_event(E_SNOOP, m_line, bank, sid_inv[m_place],
                               512'd0);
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
    integer age_idx;
    function oldest_on_line;
        input integer entry;
        integer other;
        begin
            oldest_on_line = 1'b1;
            for (other = 0; other < ENTRIES; other = other + 1)
                if (o_valid[other] && o_line[other] == o_line[entry] &&
                    o_time[other] < o_time[entry])
                    oldest_on_line = 1'b0;
        end
    endfunction
    task check_starving;
        begin
            for (age_idx = 0; age_idx < ENTRIES; age_idx = age_idx + 1)
                if (o_valid[age_idx]) begin
                    if (!o_starved[age_idx] && !read_freeze && !ack_freeze &&
                        !k_take_hold && o_snoops[age_idx] >= cfg_starve &&
                        oldest_on_line(age_idx))
                    begin
                        findings                = findings + 1;
                        o_starved[age_idx]      = 1'b1;
                        o_starve_time[age_idx]  = cyc;
                        snoop_off               = 1'b1;
                        $display("");
                        $display("FINDING %0d: no progress under snoops (no guarantee in the RTL, RVA23_SUPPORT.md)",
                                 findings);
                        $display("  loop %0d (loop seed %0d), cycle %0d, phase %0s: P%0d %0s @%h waits since cycle %0d and saw %0d snoops on its line; %0d requests open on the line",
                            loop_no, loop_seed, cyc, phase_name,
                            age_idx / NIDX, kind_name(o_kind[age_idx]),
                            line_address(o_line[age_idx]) +
                            o_offset[age_idx], o_time[age_idx],
                            o_snoops[age_idx], open_reqs[o_line[age_idx]]);
                        if (findings <= 3)
                            print_history(o_line[age_idx],
                                          o_offset[age_idx] / 8);
                        $display("  random snoops stop until it is answered");
                    end
                    if (o_starved[age_idx] &&
                        cyc - o_starve_time[age_idx] > LIMIT_BACKOFF)
                        hang("HANG: not answered although the snoops stopped");
                end
        end
    endtask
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
            if (cyc % 256 == 0) begin
                check_starving;
                check_ages;
            end
            if (cfg_verbose >= 1 && cfg_progress > 0)
                if (cyc % cfg_progress == 0) print_live;
        end
    end
    integer step_port;
    task next_cycle;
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
    integer gen_kind, gen_line, gen_size, gen_offset;
    reg [1:0]   gen_rule;
    reg [3:0]   gen_op;
    reg [511:0] gen_value;
    task try_port;
        input integer port;
        begin
            gen_rule = SC_ANY;
            gen_op   = 4'd0;
            if (port < 2) begin
                gen_kind = K_LD;
                if ((ls_state == LS_IDLE ||
                     (ls_state == LS_HELD && draw(100) < 10)) &&
                    draw(100) < k_lr)
                    gen_kind = K_LR;
            end else if (port == 2) begin
                gen_kind = (draw(100) < k_amo) ? K_AMO : K_ST;
                if (ls_state == LS_HELD && draw(100) < 25)
                    gen_kind = K_SC;
                else if (ls_state == LS_IDLE && draw(1000) < k_badsc)
                    gen_kind = K_SC;
            end else begin
                gen_kind = (draw(100) < k_vec_store) ? K_VST : K_VLD;
            end
            if (draw(100) < k_hot) gen_line = hot_line[draw(k_hot_lines)];
            else                   gen_line = window_line(0);
            if (gen_kind == K_LR || gen_kind == K_SC || gen_kind == K_AMO)
            begin
                gen_size   = 2 + draw(2);
                gen_offset = draw(64 >> gen_size) << gen_size;
                if (draw(100) < k_word)
                    gen_offset = ((gen_line / 3) % 8) * 8 +
                                 ((gen_size == 2) ? draw(2) * 4 : 0);
            end else begin
                gen_size   = draw(4);
                gen_offset = draw(65 - (1 << gen_size));
                if (draw(100) < k_word) begin
                    gen_size   = 2 + draw(2);
                    gen_offset = ((gen_line / 3) % 8) * 8;
                end
            end
            if (port == 3) begin
                gen_size   = 3;
                gen_offset = 0;
            end
            if (gen_kind == K_SC) begin
                if (ls_state == LS_HELD)
                    case (draw(20))
                        0:       if (ls_prev >= 0) gen_line = ls_prev;
                        1:       gen_line = ls_line;
                        2:       ;
                        default: begin
                            gen_line   = ls_line;
                            gen_size   = ls_size;
                            gen_offset = ls_offset;
                        end
                    endcase
                gen_rule = sc_rule_now(gen_line);
            end
            if (port == 3)
                gen_value = draw_line(0);
            else
                gen_value = {448'd0, draw_word(gen_size)};
            if (gen_kind == K_AMO) begin
                gen_op = draw(9);
                if (draw(100) < k_safe || line_race[gen_line]) begin
                    gen_op    = draw(3);
                    gen_value = {448'd0, corner_value(5, gen_size)};
                end
            end
            if (line_ok(gen_line, gen_kind, gen_offset, gen_size, gen_op,
                        gen_value))
                issue(port, gen_kind, gen_line, gen_offset, gen_size,
                      gen_value, gen_op, gen_rule);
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
            next_cycle;
            while (open_total != 0 && !ended) next_cycle;
        end
    endtask
    integer traffic_end;
    task traffic;
        input integer count;
        begin
            traffic_end = sent_loop + count;
            while (sent_loop < traffic_end && !ended) begin
                next_cycle;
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
        end
    endtask
    task knobs_calm;
        begin
            k_send[0] = 80; k_send[1] = 80; k_send[2] = 100; k_send[3] = 30;
            k_tags = TAGS; k_sets = SETS; k_set_base = 0; k_bank = -1;
            k_hot = 30; k_hot_lines = 8; k_word = 50;
            k_lr = 0; k_amo = 0; k_badsc = 0; k_safe = 20; k_vec_store = 40;
            k_take = 100; k_take_hold = 1'b0;
            k_ready = 100; k_respond = 100;
            k_read_lat = 6; k_ack_lat = 4;
            k_answer = 100; k_snoop = 0; k_inv = 50; k_outside = 60;
            k_aim = -1;
            k_coupled = 1'b0; k_late = 1'b0;
            read_freeze = 1'b0; ack_freeze = 1'b0;
            snoop_off = 1'b0; contest_on = 1'b0;
            force_grant = GR_RANDOM;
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
                    phase_name = "AMO HITS";
                    k_send[0] = 30; k_send[1] = 30; k_send[3] = 10;
                    k_amo = 90; k_hot = 100;
                end
                1: begin
                    phase_name = "AMO MISSES";
                    k_amo = 85; k_hot = 0; k_read_lat = 120; k_ready = 60;
                    k_late = 1'b1;
                end
                2: begin
                    phase_name = "CONFLICT";
                    k_amo = 70; k_sets = 1 + draw(2);
                    k_set_base = draw(SETS);
                    k_hot = 0; k_ack_lat = 60; k_snoop = 2;
                end
                3: begin
                    phase_name = "AMO MIX";
                    k_send[0] = 100; k_send[1] = 100; k_send[3] = 60;
                    k_amo = 60; k_hot = 100; k_hot_lines = 2; k_word = 80;
                end
                4: begin
                    phase_name = "LR SC";
                    k_lr = 60; k_amo = 15; k_badsc = 30; k_hot = 95;
                    k_hot_lines = 4; k_send[2] = 60; k_send[3] = 5;
                    k_sets = 4; k_snoop = 3;
                end
                5: begin
                    phase_name = "AMO SNOOPS";
                    k_snoop = 40; k_sets = 2; k_tags = 8; k_hot = 50;
                    k_set_base = draw(SETS); k_lr = 10; k_amo = 70;
                    k_answer = 60; k_coupled = draw(2);
                end
                6: begin
                    phase_name = "AMO RACE";
                    k_send[0] = 4; k_send[1] = 4; k_send[3] = 0;
                    k_amo = 98; k_safe = 95; k_hot = 100; k_lr = 50;
                    k_hot_lines = 3; k_snoop = 25; k_inv = 90;
                    k_outside = 100; k_word = 80;
                end
                7: begin
                    phase_name = "PRESSURE";
                    k_take = 15; k_ready = 20; k_respond = 25;
                    k_answer = 20; k_snoop = 5; k_late = 1'b1;
                    k_sets = 8; k_ack_lat = 80; k_read_lat = 40;
                    k_amo = 70; k_lr = 5;
                end
                default: begin
                    phase_name = "CHAOS";
                    k_send[0] = 10 + draw(91); k_send[1] = 10 + draw(91);
                    k_send[2] = 40 + draw(61); k_send[3] = draw(81);
                    k_tags = 5 + draw(12); k_sets = 1 + draw(SETS);
                    k_set_base = draw(SETS);
                    k_bank = (draw(4) == 0) ? draw(BANKS) : -1;
                    k_hot = draw(101); k_hot_lines = 1 + draw(8);
                    k_word = draw(101); k_lr = draw(40);
                    k_amo = 30 + draw(71); k_safe = draw(101);
                    k_badsc = draw(20); k_vec_store = draw(101);
                    k_take = 20 + draw(81); k_ready = 20 + draw(81);
                    k_respond = 20 + draw(81); k_answer = 20 + draw(81);
                    k_read_lat = draw(100); k_ack_lat = draw(100);
                    k_snoop = draw(25); k_inv = draw(101);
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
            next_cycle;
            while (!ended && !(may_send(port) &&
                               line_ok(line, kind, offset, size, operation,
                                       data))) next_cycle;
            if (!ended)
                issue(port, kind, line, offset, size, data, operation,
                      sc_rule);
        end
    endtask
    task send_amo;
        input integer line;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [63:0]  operand;
        begin
            send_one(2, K_AMO, line, offset, size, {448'd0, operand},
                     operation, SC_ANY);
        end
    endtask
    task send_store;
        input integer line;
        input integer offset;
        input integer size;
        input [63:0]  value;
        begin
            send_one(2, K_ST, line, offset, size, {448'd0, value}, 4'd0,
                     SC_ANY);
        end
    endtask
    task send_load;
        input integer line;
        input integer offset;
        input integer size;
        begin
            send_one(draw(2), K_LD, line, offset, size, 512'd0, 4'd0,
                     SC_ANY);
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
                next_cycle;
                quiet_steps = quiet_steps + 1;
                if (quiet_steps > LIMIT_QUIET)
                    hang("HANG: the L2 side never becomes quiet");
                quiet_now = (open_total == 0) && (l2q_valid == 4'd0);
                for (quiet_bank = 0; quiet_bank < BANKS;
                     quiet_bank = quiet_bank + 1)
                    if (t_count[quiet_bank] != 0 ||
                        sid_count[quiet_bank] != 0 ||
                        drain_line[quiet_bank] >= 0 ||
                        dq_head[quiet_bank] != dq_tail[quiet_bank])
                        quiet_now = 1'b0;
                quiet_count = quiet_now ? quiet_count + 1 : 0;
            end
        end
    endtask
    integer wl_time;
    task wait_line;
        input integer line;
        begin
            wl_time = 0;
            next_cycle;
            while (!ended && wl_time < WAIT_BOUND &&
                   (open_reqs[line] != 0 || l2_reads[line] != 0 ||
                    l2_writes[line] != 0 || l2_snooped[line])) begin
                next_cycle;
                wl_time = wl_time + 1;
            end
            repeat (14) next_cycle;
        end
    endtask
    task queue_snoop;
        input integer line;
        input         invalidate;
        input [1:0]   mode;
        begin
            dq_line[(line % BANKS)*DIRQ + (dq_tail[line % BANKS] % DIRQ)] =
                line;
            dq_inv[(line % BANKS)*DIRQ + (dq_tail[line % BANKS] % DIRQ)] =
                invalidate;
            dq_mode[(line % BANKS)*DIRQ + (dq_tail[line % BANKS] % DIRQ)] =
                mode;
            dq_tail[line % BANKS] = dq_tail[line % BANKS] + 1;
        end
    endtask
    integer pick_line, pick_try;
    task pick_absent;
        input integer bank;
        begin
            pick_try  = 0;
            pick_line = draw(TAGS) * SET_LINES + draw(SETS) * BANKS + bank;
            while (pick_try < 200 && (l2_dir[pick_line] != D_NONE ||
                   l2_reads[pick_line] != 0 || l2_writes[pick_line] != 0 ||
                   open_reqs[pick_line] != 0)) begin
                pick_line = draw(TAGS) * SET_LINES + draw(SETS) * BANKS +
                            bank;
                pick_try  = pick_try + 1;
            end
        end
    endtask
    task walk_start;
        input is_flush;
        begin
            next_cycle;
            walk_open     = 1'b1;
            walk_flush    = is_flush;
            ls_dead       = 1'b1;
            last_move     = cyc;
            flush_request = is_flush;
            clean_request = !is_flush;
            goal(is_flush ? G_FLUSH : G_CLEAN);
            next_cycle;
            flush_request = 1'b0;
            clean_request = 1'b0;
        end
    endtask
    task walk_wait;
        begin
            while (walk_open && !ended) next_cycle;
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
    reg [63:0] model_got;
    task model_case;
        input [3:0]   operation;
        input integer size;
        input [63:0]  old_value;
        input [63:0]  operand;
        input [63:0]  right_value;
        begin
            model_got = amo_result(operation, size, old_value, operand);
            if (model_got !== right_value) begin
                $display("AMO%0s size %0d old %h operand %h: model %h, by hand %h",
                         op_name(operation), size, old_value, operand,
                         model_got, right_value);
                fail(-1, "bench: the reference AMO function is wrong");
            end
        end
    endtask
    task part_model;
        begin
            phase_name = "MODEL";
            model_case(4'd0, 3, 64'h5, 64'h9, 64'h9);
            model_case(4'd1, 3, 64'h0000_0000_FFFF_FFFF, 64'h1,
                       64'h0000_0001_0000_0000);
            model_case(4'd1, 3, 64'hFFFF_FFFF_FFFF_FFFF, 64'h1, 64'h0);
            model_case(4'd2, 3, 64'hF0F0, 64'hFF00, 64'h0FF0);
            model_case(4'd3, 3, 64'hF0F0, 64'hFF00, 64'hF000);
            model_case(4'd4, 3, 64'hF0F0, 64'hFF00, 64'hFFF0);
            model_case(4'd5, 3, 64'hFFFF_FFFF_FFFF_FFFF, 64'h1,
                       64'hFFFF_FFFF_FFFF_FFFF);
            model_case(4'd6, 3, 64'hFFFF_FFFF_FFFF_FFFF, 64'h1, 64'h1);
            model_case(4'd7, 3, 64'hFFFF_FFFF_FFFF_FFFF, 64'h1, 64'h1);
            model_case(4'd8, 3, 64'hFFFF_FFFF_FFFF_FFFF, 64'h1,
                       64'hFFFF_FFFF_FFFF_FFFF);
            model_case(4'd5, 3, 64'h7FFF_FFFF_FFFF_FFFF,
                       64'h8000_0000_0000_0000, 64'h8000_0000_0000_0000);
            model_case(4'd8, 3, 64'h7FFF_FFFF_FFFF_FFFF,
                       64'h8000_0000_0000_0000, 64'h8000_0000_0000_0000);
            model_case(4'd0, 2, 64'h5, 64'hDEAD_BEEF_0000_0009, 64'h9);
            model_case(4'd1, 2, 64'hFFFF_FFFF, 64'hDEAD_BEEF_0000_0001,
                       64'h0);
            model_case(4'd5, 2, 64'hFFFF_FFFF, 64'hDEAD_BEEF_0000_0001,
                       64'hFFFF_FFFF);
            model_case(4'd6, 2, 64'hFFFF_FFFF, 64'hDEAD_BEEF_0000_0001,
                       64'h1);
            model_case(4'd7, 2, 64'hFFFF_FFFF, 64'hDEAD_BEEF_0000_0001,
                       64'h1);
            model_case(4'd8, 2, 64'hFFFF_FFFF, 64'hDEAD_BEEF_0000_0001,
                       64'hFFFF_FFFF);
            model_case(4'd6, 2, 64'h8000_0000, 64'h0000_0000_7FFF_FFFF,
                       64'h7FFF_FFFF);
            model_case(4'd7, 2, 64'h8000_0000, 64'h0000_0000_7FFF_FFFF,
                       64'h7FFF_FFFF);
        end
    endtask
    integer co_op, co_form, co_old, co_operand, co_line, co_word, co_turn;
    integer co_size, co_offset;
    reg [63:0] co_old_value, co_value, co_other, co_double;
    task part_corner;
        begin
            phase_name = "CORNERS";
            knobs_calm;
            pick_hot;
            phase_line;
            co_turn = 0;
            for (co_op = 0; co_op < 9 && !ended; co_op = co_op + 1)
            for (co_form = 0; co_form < 3; co_form = co_form + 1)
            for (co_old = 0; co_old < 6; co_old = co_old + 1)
            for (co_operand = 0; co_operand < 7 && !ended;
                 co_operand = co_operand + 1) begin
                co_line      = hot_line[co_turn % 8];
                co_turn      = co_turn + 1;
                co_word      = draw(8);
                co_size      = (co_form == 0) ? 3 : 2;
                co_offset    = co_word * 8 + ((co_form == 2) ? 4 : 0);
                co_old_value = corner_value(co_old, co_size);
                co_value     = (co_operand == 6) ? co_old_value
                                   : corner_value(co_operand, co_size);
                co_other     = corner_value(5, 3);
                if (co_form == 0)
                    co_double = co_old_value;
                else if (co_form == 1)
                    co_double = {co_other[31:0], co_old_value[31:0]};
                else
                    co_double = {co_old_value[31:0], co_other[31:0]};
                send_store(co_line, co_word * 8, 3, co_double);
                send_amo(co_line, co_offset, co_size, co_op, co_value);
                send_load(co_line, co_word * 8, 3);
                goal(G_CORNER);
            end
            drain;
        end
    endtask
    integer at_place, at_pair, at_line, at_tag, at_try, at_other, at_time;
    integer at_offset, at_size, at_set_line, at_first;
    task push_cycle;
        begin
            next_cycle;
            at_time = at_time + 1;
            if (at_place == P_WB && l2_writes[at_line] != 0)
                ack_freeze = 1'b1;
        end
    endtask
    task bring_line;
        begin
            pick_absent(at_pair % BANKS);
            at_line     = pick_line;
            at_set_line = at_line % SET_LINES;
            at_first    = at_line / SET_LINES;
            case (at_place)
                P_MISS: ;
                P_EXCL, P_SHARED: begin
                    force_grant = (at_place == P_SHARED) ? GR_SHARED
                                                         : GR_EXCL;
                    send_load(at_line, 0, 3);
                    wait_line(at_line);
                    force_grant = GR_RANDOM;
                end
                P_DIRTY: begin
                    send_store(at_line, draw(8) * 8, 3, draw_word(3));
                    wait_line(at_line);
                end
                P_VICTIM, P_WB: begin
                    if (at_place == P_WB || draw(4) == 0)
                        send_store(at_line, draw(8) * 8, 3, draw_word(3));
                    else
                        send_load(at_line, 0, 3);
                    wait_line(at_line);
                    force_grant = GR_EXCL;
                    if (at_place == P_WB) k_ack_lat = 100;
                    for (at_tag = 1; at_tag < TAGS && !ended &&
                         open_total < 5 &&
                         line_place(at_line) != at_place;
                         at_tag = at_tag + 1) begin
                        at_other = ((at_first + at_tag) % TAGS) * SET_LINES +
                                   at_set_line;
                        send_load(at_other, 0, 3);
                        at_time = 0;
                        while (at_time < 150 && !ended && !ack_freeze &&
                               (open_reqs[at_other] != 0 ||
                                l2_reads[at_other] != 0)) push_cycle;
                        at_time = 0;
                        while (at_time < 14 && !ended && !ack_freeze)
                            push_cycle;
                    end
                    force_grant = GR_RANDOM;
                    k_ack_lat   = 4;
                end
                default: begin
                    read_freeze = 1'b1;
                    send_load(at_line, 0, 3);
                    at_time = 0;
                    while (at_time < 200 && !ended &&
                           l2_reads[at_line] == 0) begin
                        next_cycle;
                        at_time = at_time + 1;
                    end
                end
            endcase
        end
    endtask
    task part_places;
        begin
            phase_name = "PLACES";
            knobs_calm;
            settle;
            phase_line;
            for (at_place = 0; at_place < PLACES && !ended;
                 at_place = at_place + 1)
                if (!(at_place == P_SHARED && cfg_shared == 0) &&
                    !(at_place == P_VICTIM && PROBES == 0))
                    for (at_pair = 0; at_pair < 18 && !ended;
                         at_pair = at_pair + 1) begin
                        at_size   = 2 + (at_pair % 2);
                        at_offset = draw(64 >> at_size) << at_size;
                        bring_line;
                        for (at_try = 0; at_try < 2 && !ended &&
                             line_place(at_line) != at_place;
                             at_try = at_try + 1) begin
                            read_freeze = 1'b0;
                            ack_freeze  = 1'b0;
                            drain;
                            repeat (60) next_cycle;
                            bring_line;
                        end
                        send_amo(at_line, at_offset, at_size, at_pair / 2,
                                 draw_word(at_size));
                        repeat (12) next_cycle;
                        ack_freeze  = 1'b0;
                        read_freeze = 1'b0;
                        send_load(at_line, (at_offset / 8) * 8, 3);
                        drain;
                        if (at_place == P_WB) repeat (60) next_cycle;
                    end
        end
    endtask
    integer gp_gap, gp_kind, gp_same, gp_first, gp_second, gp_target;
    integer gp_offset;
    task part_gap;
        begin
            phase_name = "GAPS";
            knobs_calm;
            settle;
            phase_line;
            for (gp_gap = 1; gp_gap <= 8 && !ended; gp_gap = gp_gap + 1)
            for (gp_kind = 0; gp_kind < 6; gp_kind = gp_kind + 1)
            for (gp_same = 0; gp_same < 2 && !ended; gp_same = gp_same + 1)
            begin
                gp_first  = draw(TAGS) * SET_LINES + draw(SETS) * BANKS +
                            ((gp_gap + gp_kind) % BANKS);
                gp_second = ((gp_first / SET_LINES + 1) % TAGS) * SET_LINES +
                            (gp_first % SET_LINES);
                gp_target = (gp_same == 1) ? gp_first : gp_second;
                gp_offset = draw(8) * 8;
                send_store(gp_first, gp_offset, 3, draw_word(3));
                send_store(gp_second, gp_offset, 3, draw_word(3));
                wait_line(gp_first);
                wait_line(gp_second);
                send_amo(gp_first, gp_offset, 3, draw(9), draw_word(3));
                goal_bit(G_GAP, (gp_gap-1)*12 + gp_kind*2 + gp_same);
                if (gp_gap > 1) repeat (gp_gap - 1) next_cycle;
                case (gp_kind)
                    0: send_load(gp_target, gp_offset, 3);
                    1: send_amo(gp_target, gp_offset, 3, draw(9),
                                draw_word(3));
                    2: send_store(gp_target, gp_offset + draw(8), 0,
                                  draw_word(3));
                    3: send_one(draw(2), K_LR, gp_target, gp_offset, 3,
                                512'd0, 4'd0, SC_ANY);
                    4: send_one(3, K_VLD, gp_target, 0, 3, 512'd0, 4'd0,
                                SC_ANY);
                    default: send_one(3, K_VST, gp_target, 0, 3,
                                      draw_line(0), 4'd0, SC_ANY);
                endcase
                repeat (1) next_cycle;
                send_one(3, K_VLD, gp_first, 0, 3, 512'd0, 4'd0, SC_ANY);
                send_one(3, K_VLD, gp_second, 0, 3, 512'd0, 4'd0, SC_ANY);
                drain;
            end
        end
    endtask
    integer ch_kind, ch_idx, ch_line, ch_word, ch_bank, ch_round;
    task part_chains;
        begin
            for (ch_kind = 0; ch_kind < 8 && !ended; ch_kind = ch_kind + 1)
            begin
                phase_name = "CHAIN";
                knobs_calm;
                settle;
                phase_line;
                if (ch_kind == 7) begin
                    k_read_lat = 150;
                    k_take     = 30;
                end
                ch_bank = draw(BANKS);
                pick_absent(ch_bank);
                ch_line = pick_line;
                ch_word = draw(8) * 8;
                if (cfg_verbose >= 2)
                    $display("chain kind %0d on @%h, %0d atomics", ch_kind,
                             line_address(ch_line) + ch_word, cfg_chain);
                case (ch_kind)
                    1: send_store(ch_line, ch_word, 3,
                                  64'h0000_0000_A5A5_5A5A);
                    2: send_one(3, K_VST, ch_line, 0, 3, 512'd0, 4'd0,
                                SC_ANY);
                    3: for (ch_idx = 0; ch_idx < BANKS; ch_idx = ch_idx + 1)
                           send_store(ch_line - ch_bank + ch_idx, ch_word, 3,
                                      64'd0);
                    default: send_store(ch_line, ch_word, 3, 64'd0);
                endcase
                for (ch_idx = 0; ch_idx < cfg_chain && !ended;
                     ch_idx = ch_idx + 1)
                    case (ch_kind)
                        0, 7: chain_amo(ch_line, ch_word, 3, 4'd1, 64'd1,
                                        ch_idx);
                        1: chain_amo(ch_line, ch_word + 4, 2, 4'd1,
                                     64'hFFFF_FFFF_0000_0001, ch_idx);
                        2: chain_amo(ch_line, (ch_idx % 8) * 8, 3, 4'd1,
                                     64'd1, ch_idx / 8);
                        3: chain_amo(ch_line - ch_bank + (ch_idx % BANKS),
                                     ch_word, 3, 4'd1, 64'd1, ch_idx / BANKS);
                        4: begin
                            ch_round = draw(3);
                            send_amo(ch_line,
                                     ch_word + ((ch_round == 2) ? 4 : 0),
                                     (ch_round == 0) ? 3 : 2, draw(9),
                                     draw_word((ch_round == 0) ? 3 : 2));
                        end
                        5: chain_amo(ch_line, ch_word, 3, 4'd0, ch_idx + 1,
                                     ch_idx);
                        default: begin
                            chain_amo(ch_line, ch_word, 3, 4'd1, 64'd1,
                                      ch_idx);
                            issue_chain = ch_idx + 1;
                            send_load(ch_line, ch_word, 3);
                            if (ch_idx % 4 == 0)
                                send_one(3, K_VLD, ch_line, 0, 3, 512'd0,
                                         4'd0, SC_ANY);
                        end
                    endcase
                case (ch_kind)
                    0, 5, 6, 7: begin
                        issue_chain = cfg_chain;
                        send_load(ch_line, ch_word, 3);
                    end
                    1: begin
                        issue_chain = cfg_chain;
                        send_load(ch_line, ch_word + 4, 2);
                        send_load(ch_line, ch_word, 3);
                    end
                    2: for (ch_idx = 0; ch_idx < 8; ch_idx = ch_idx + 1)
                       begin
                           issue_chain = (cfg_chain + 7 - ch_idx) / 8;
                           send_load(ch_line, ch_idx * 8, 3);
                       end
                    3: for (ch_idx = 0; ch_idx < BANKS; ch_idx = ch_idx + 1)
                       begin
                           issue_chain = (cfg_chain + BANKS - 1 - ch_idx) /
                                         BANKS;
                           send_load(ch_line - ch_bank + ch_idx, ch_word, 3);
                       end
                    default: send_load(ch_line, ch_word, 3);
                endcase
                drain;
                goal_bit(G_CHAIN, ch_kind);
            end
        end
    endtask
    task chain_amo;
        input integer line;
        input integer offset;
        input integer size;
        input [3:0]   operation;
        input [63:0]  operand;
        input integer count;
        begin
            issue_chain = count;
            send_amo(line, offset, size, operation, operand);
        end
    endtask
    integer ct_bank, ct_idx;
    task part_contest;
        begin
            for (ct_bank = 0; ct_bank < BANKS && !ended;
                 ct_bank = ct_bank + 1) begin
                phase_name = "TWO CORES";
                knobs_calm;
                settle;
                phase_line;
                pick_absent(ct_bank);
                contest_line    = pick_line;
                contest_offset  = draw(8) * 8;
                contest_outside = 0;
                send_store(contest_line, contest_offset, 3, 64'd0);
                drain;
                contest_on = 1'b1;
                k_aim      = contest_line;
                k_inv      = 80;
                k_outside  = 100;
                k_snoop    = (cfg_snoops == 0) ? 0 : (2 + draw(20));
                k_read_lat = 40;
                for (ct_idx = 0; ct_idx < cfg_chain && !ended;
                     ct_idx = ct_idx + 1) begin
                    chain_amo(contest_line, contest_offset, 3, 4'd1, 64'd1,
                              ct_idx);
                    if (draw(8) == 0) repeat (draw(30)) next_cycle;
                end
                drain;
                settle;
                contest_on = 1'b0;
                k_aim      = -1;
                send_load(contest_line, contest_offset, 3);
                drain;
                if (last_data !== {contest_outside[31:0], cfg_chain[31:0]})
                begin
                    $display("counter @%h: own adds %0d, foreign adds %0d, expected %h, got %h",
                        line_address(contest_line) + contest_offset,
                        cfg_chain, contest_outside,
                        {contest_outside[31:0], cfg_chain[31:0]}, last_data);
                    fail(contest_line, "TWO-CORE COUNTER: an add was lost");
                end else if (contest_outside != 0) begin
                    goal_bit(G_CONTEST, ct_bank);
                end
                if (cfg_verbose >= 1)
                    $display("[loop %0d/%0d seed %0d] cycle %0d two-core counter, bank %0d: %0d own + %0d foreign adds",
                        loop_no, cfg_loops, loop_seed, cyc, ct_bank,
                        cfg_chain, contest_outside);
            end
        end
    endtask
    localparam SCENARIOS = 15;
    integer lr_kind, lr_bank, lr_line, lr_size, lr_offset, lr_wait, lr_other;
    integer lr_tag;
    reg [1:0] lr_rule;
    task part_lrsc;
        begin
            phase_name = "LR SC RULES";
            knobs_calm;
            settle;
            phase_line;
            for (lr_kind = 0; lr_kind < SCENARIOS && !ended;
                 lr_kind = lr_kind + 1)
            for (lr_bank = 0; lr_bank < BANKS && !ended;
                 lr_bank = lr_bank + 1)
            if (cfg_snoops != 0 ||
                !(lr_kind == 3 || lr_kind == 4 || lr_kind == 8)) begin
                pick_absent(lr_bank);
                lr_line   = pick_line;
                lr_size   = 2 + draw(2);
                lr_offset = draw(64 >> lr_size) << lr_size;
                lr_other  = draw(TAGS) * SET_LINES + draw(SETS) * BANKS +
                            ((lr_bank + 1 + draw(3)) % BANKS);
                lr_rule   = SC_MUST_FAIL;
                send_one(lr_bank % 2, K_LR, lr_line, lr_offset, lr_size,
                         512'd0, 4'd0, SC_ANY);
                wait_line(lr_line);
                case (lr_kind)
                    0: lr_rule = SC_MUST_PASS;
                    1: send_store(lr_line, draw(8) * 8, 3, draw_word(3));
                    2: send_amo(lr_line, draw(8) * 8, 3, draw(9),
                                draw_word(3));
                    3, 4, 8: begin
                        queue_snoop(lr_line, lr_kind != 4,
                                    (lr_kind == 8) ? SM_LOCKED : SM_PLAIN);
                        lr_wait = 0;
                        while (!ls_dead && lr_wait < WAIT_BOUND && !ended)
                        begin
                            next_cycle;
                            lr_wait = lr_wait + 1;
                        end
                        if (!ls_dead)
                            fail(lr_line, "directed snoop not answered");
                    end
                    5: begin
                        for (lr_tag = 1; lr_tag < TAGS && !ended &&
                             l2_dir[lr_line] != D_NONE &&
                             !in_victim(lr_line); lr_tag = lr_tag + 1) begin
                            lr_wait = ((lr_line / SET_LINES + lr_tag) % TAGS)
                                      * SET_LINES + (lr_line % SET_LINES);
                            send_load(lr_wait, 0, 3);
                            wait_line(lr_wait);
                        end
                        if (l2_dir[lr_line] != D_NONE && !in_victim(lr_line))
                            lr_rule = SC_ANY;
                    end
                    6: begin
                        send_one(draw(2), K_LR, lr_other, 0, 3, 512'd0,
                                 4'd0, SC_ANY);
                        wait_line(lr_other);
                    end
                    7: begin
                        lr_other = ((lr_line / SET_LINES + 1) % TAGS) *
                                   SET_LINES + (lr_line % SET_LINES);
                        send_one(draw(2), K_LR, lr_other, 0, 3, 512'd0,
                                 4'd0, SC_ANY);
                        wait_line(lr_other);
                    end
                    9: begin
                        send_one(2, K_SC, lr_other, 0, 3,
                                 {448'd0, draw_word(3)}, 4'd0, SC_MUST_FAIL);
                        drain;
                    end
                    10: begin
                        send_store(lr_other, 0, 3, draw_word(3));
                        wait_line(lr_other);
                        lr_rule = SC_MUST_PASS;
                    end
                    11: begin
                        drain;
                        settle;
                        walk_start(lr_bank[0]);
                        walk_wait;
                        settle;
                    end
                    12: send_one(3, K_VST, lr_line, 0, 3, draw_line(0),
                                 4'd0, SC_ANY);
                    13: begin
                        send_load(lr_line, 0, 3);
                        send_one(3, K_VLD, lr_line, 0, 3, 512'd0, 4'd0,
                                 SC_ANY);
                        lr_rule = SC_MUST_PASS;
                    end
                    default: begin
                        lr_offset = (lr_offset + 8) % 64;
                        lr_rule   = SC_ANY;
                    end
                endcase
                drain;
                send_one(2, K_SC, lr_line, lr_offset, lr_size,
                         {448'd0, draw_word(lr_size)}, 4'd0, lr_rule);
                if (lr_kind != 5 || lr_rule == SC_MUST_FAIL)
                    goal_bit(G_SCENARIO, lr_kind * 4 + lr_bank);
                send_one(3, K_VLD, lr_line, 0, 3, 512'd0, 4'd0, SC_ANY);
                drain;
                if (lr_kind == 0) begin
                    send_one(2, K_SC, lr_line, lr_offset, lr_size,
                             {448'd0, draw_word(lr_size)}, 4'd0,
                             SC_MUST_FAIL);
                    send_one(3, K_VLD, lr_line, 0, 3, 512'd0, 4'd0, SC_ANY);
                    drain;
                end
            end
        end
    endtask
    integer lp_level, lp_bank, lp_done, lp_tries, lp_worst, lp_total;
    integer lp_after;
    task part_loops;
        begin
            for (lp_level = 0; lp_level < 4 && !ended;
                 lp_level = lp_level + 1)
            if (lp_level == 0 || cfg_snoops != 0)
            for (lp_bank = 0; lp_bank < BANKS && !ended;
                 lp_bank = lp_bank + 1) begin
                phase_name = "LR SC LOOP";
                knobs_calm;
                settle;
                phase_line;
                pick_absent(lp_bank);
                contest_line    = pick_line;
                contest_offset  = draw(8) * 8;
                contest_outside = 0;
                send_store(contest_line, contest_offset, 3, 64'd0);
                drain;
                contest_on = 1'b1;
                k_aim      = contest_line;
                k_inv      = 50;
                k_outside  = 60;
                case (lp_level)
                    0:       k_snoop = 0;
                    1:       k_snoop = 1;
                    2:       k_snoop = 5;
                    default: k_snoop = 60;
                endcase
                lp_done  = 0;
                lp_tries = 0;
                lp_worst = 0;
                lp_total = 0;
                lp_after = -1;
                while (lp_done < 4 && !ended) begin
                    send_one(lp_bank % 2, K_LR, contest_line, contest_offset,
                             3, 512'd0, 4'd0, SC_ANY);
                    while (ls_state == LS_LR && !ended) next_cycle;
                    send_one(2, K_SC, contest_line, contest_offset, 3,
                             {448'd0, lr_data + 64'd1}, 4'd0, SC_ANY);
                    while (ls_state == LS_SC && !ended) next_cycle;
                    lp_tries = lp_tries + 1;
                    lp_total = lp_total + 1;
                    if (sc_ok_last) begin
                        if (lp_tries > lp_worst) lp_worst = lp_tries;
                        lp_done  = lp_done + 1;
                        lp_tries = 0;
                    end else if (lp_after >= 0 || lp_level == 0) begin
                        if (lp_tries > ((lp_after >= 0) ? lp_after : 0) + 10)
                        begin
                            fail(contest_line,
                                 "LR/SC loop alone on the line never succeeds");
                            lp_done = 5;
                        end
                    end else if (lp_tries >= cfg_tries) begin
                        findings = findings + 1;
                        lp_after = lp_tries;
                        $display("");
                        $display("FINDING %0d: LR/SC loop without success in %0d attempts (no guarantee in the RTL, RVA23_SUPPORT.md, Ziccrse)",
                                 findings, lp_tries);
                        $display("  loop %0d (loop seed %0d), cycle %0d, line @%h, snoop rate %0d %% of the cycles, %0d foreign writes, %0d successes before",
                            loop_no, loop_seed, cyc,
                            line_address(contest_line), k_snoop,
                            contest_outside, lp_done);
                        if (findings <= 3)
                            print_history(contest_line, contest_offset / 8);
                        k_snoop = 0;
                    end
                    if (!sc_ok_last) repeat (draw(20)) next_cycle;
                end
                drain;
                settle;
                contest_on = 1'b0;
                k_aim      = -1;
                send_load(contest_line, contest_offset, 3);
                drain;
                if (lp_done == 4 &&
                    last_data !== {contest_outside[31:0], 32'd4}) begin
                    $display("counter @%h: 4 LR/SC adds, %0d foreign adds, got %h",
                        line_address(contest_line) + contest_offset,
                        contest_outside, last_data);
                    fail(contest_line, "LR/SC COUNTER: wrong final value");
                end else if (lp_done == 4 && lp_level == 0) begin
                    goal_bit(G_LOOP_QUIET, lp_bank);
                end else if (lp_done == 4 && lp_after < 0) begin
                    goal(G_LOOP_BUSY);
                end
                if (cfg_verbose >= 1)
                    $display("[loop %0d/%0d seed %0d] cycle %0d LR/SC counter, bank %0d, snoop rate %0d %%: %0d successes in %0d attempts, worst %0d, %0d foreign adds",
                        loop_no, cfg_loops, loop_seed, cyc, lp_bank,
                        (lp_level == 0) ? 0 : (lp_level == 1) ? 1 :
                        (lp_level == 2) ? 5 : 60, lp_done, lp_total, lp_worst,
                        contest_outside);
            end
        end
    endtask
    integer rc_round, rc_line;
    task part_sc_race;
        begin
            phase_name = "SC RACE";
            knobs_calm;
            settle;
            phase_line;
            for (rc_round = 0; rc_round < 48 && !ended;
                 rc_round = rc_round + 1) begin
                rc_line = draw(TAGS) * SET_LINES + draw(SETS) * BANKS +
                          (rc_round % BANKS);
                send_one(rc_round % 2, K_LR, rc_line, 8, 3, 512'd0, 4'd0,
                         SC_ANY);
                wait_line(rc_line);
                if (rc_round % 3 == 0) begin
                    queue_snoop(rc_line, 1'b1, SM_RACE);
                    repeat (draw(8)) next_cycle;
                end
                send_one(2, K_SC, rc_line, 8, 3,
                         {448'd0, corner_value(5, 3)}, 4'd0, SC_ANY);
                if (rc_round % 3 != 0) begin
                    repeat (draw(6)) next_cycle;
                    queue_snoop(rc_line, 1'b1, SM_RACE);
                end
                drain;
                wait_line(rc_line);
                send_one(3, K_VLD, rc_line, 0, 3, 512'd0, 4'd0, SC_ANY);
                drain;
            end
        end
    endtask
    integer pf_page, pf_idx;
    task part_prefetch;
        begin
            phase_name = "PREFETCH";
            knobs_calm;
            settle;
            phase_line;
            k_read_lat = 40;
            pf_enable  = 1'b1;
            pf_was_on  = 1'b1;
            for (pf_page = 0; pf_page < 4 && !ended; pf_page = pf_page + 1)
            begin
                at_first = draw(LINES / PAGE_LINES) * PAGE_LINES;
                for (pf_idx = 0; pf_idx < PAGE_LINES && !ended;
                     pf_idx = pf_idx + 1) begin
                    issue_pc = 64'h0000_0000_8000_1000;
                    send_one(0, K_LD, at_first + pf_idx, 0, 3, 512'd0, 4'd0,
                             SC_ANY);
                    if (pf_idx + 4 < PAGE_LINES && draw(2) == 0)
                        send_amo(at_first + pf_idx + 2 + draw(3),
                                 draw(8) * 8, 3, draw(9), draw_word(3));
                    repeat (draw(6)) next_cycle;
                end
            end
            drain;
            pf_enable = 1'b0;
        end
    endtask
    integer fu_bank, fu_time;
    task part_full;
        begin
            for (fu_bank = 0; fu_bank < BANKS && !ended;
                 fu_bank = fu_bank + 1) begin
                phase_name = "FULL BANK";
                knobs_calm;
                k_send[0] = 100; k_send[1] = 100; k_send[3] = 100;
                k_amo = 90;
                k_hot = 0; k_bank = fu_bank; k_late = 1'b1;
                phase_line;
                read_freeze = 1'b1;
                fu_time = 0;
                while (stop !== 4'hF && fu_time < 1500 && !ended) begin
                    next_cycle;
                    drive_ports;
                    fu_time = fu_time + 1;
                end
                repeat (30) begin
                    next_cycle;
                    drive_ports;
                end
                read_freeze = 1'b0;
                drain;
                phase_name = "FULL VICTIM";
                k_sets = 2; k_set_base = draw(SETS);
                phase_line;
                ack_freeze = 1'b1;
                repeat (600) begin
                    next_cycle;
                    drive_ports;
                end
                ack_freeze = 1'b0;
                drain;
            end
        end
    endtask
    integer rf_bank;
    task part_answers;
        begin
            for (rf_bank = 0; rf_bank < BANKS && !ended;
                 rf_bank = rf_bank + 1) begin
                phase_name = "FULL ANSWER";
                knobs_calm;
                k_send[0] = 100; k_send[1] = 100; k_send[3] = 100;
                k_amo = 90; k_hot = 100; k_bank = rf_bank; k_sets = 8;
                pick_hot;
                phase_line;
                repeat (100) begin
                    next_cycle;
                    drive_ports;
                end
                k_take_hold = 1'b1;
                repeat (150) begin
                    next_cycle;
                    drive_ports;
                end
                k_take_hold = 1'b0;
                repeat (100) begin
                    next_cycle;
                    drive_ports;
                end
                drain;
            end
        end
    endtask
    integer sb_bank, sb_idx, sb_time, sb_count;
    reg     sb_ready;
    task part_clean;
        begin
            phase_name = "CLEAN";
            knobs_calm;
            settle;
            phase_line;
            for (sb_idx = 0; sb_idx < 12 * BANKS && !ended;
                 sb_idx = sb_idx + 1)
                send_amo(draw(TAGS) * SET_LINES + sb_idx, draw(8) * 8, 3,
                         4'd1, 64'd1 + draw(1000));
            drain;
            settle;
            ack_freeze = 1'b1;
            walk_start(1'b0);
            sb_time  = 0;
            sb_ready = 1'b0;
            while (!sb_ready && sb_time < 6000 && walk_open && !ended) begin
                next_cycle;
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
                                        draw(2), SM_PLAIN);
                            sb_count = sb_count + 1;
                        end
                end
                repeat (120) next_cycle;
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
            ls_prev = -1; lr_data = 64'd0; sc_ok_last = 1'b0;
            issue_chain = -1; issue_pc = 64'd0;
            contest_line = 0; contest_offset = 0; contest_outside = 0;
            walk_open = 1'b0; walk_flush = 1'b0; pf_was_on = 1'b0;
            last_kind = 0; last_port = 0; last_line = 0; last_offset = 0;
            last_latency = 0; last_miss = 1'b0;
            last_data = 64'd0;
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
                line_race[clr_idx]    = 1'b0;
                open_unsafe[clr_idx]  = 0;
                open_amo[clr_idx]     = 0;
                hot_word[clr_idx]     = 0;
                l2_stale[clr_idx]     = 1'b0;
                l2_dir[clr_idx]       = D_NONE;
                l2_reads[clr_idx]     = 0;
                l2_writes[clr_idx]    = 0;
                l2_snooped[clr_idx]   = 1'b0;
            end
            for (clr_idx = 0; clr_idx < ENTRIES; clr_idx = clr_idx + 1) begin
                o_valid[clr_idx]   = 1'b0;
                o_starved[clr_idx] = 1'b0;
                o_chain[clr_idx]   = -1;
                o_snoops[clr_idx]  = 0;
            end
            for (clr_idx = 0; clr_idx < PORTS; clr_idx = clr_idx + 1) begin
                open_port[clr_idx] = 0;
                stop_age[clr_idx]  = 0;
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
                sid_wait[clr_idx]  = 1'b0;
                sid_evict[clr_idx] = 1'b0;
                sid_kills[clr_idx] = 1'b0;
                sid_ls[clr_idx]    = 0;
                sid_mode[clr_idx]  = SM_PLAIN;
                sid_low[clr_idx]   = 0;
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
                drain_line[clr_idx]  = -1;
                bank_amos[clr_idx]   = 0;
            end
            for (clr_idx = 0; clr_idx < BANKS*8; clr_idx = clr_idx + 1)
                recent_line[clr_idx] = clr_idx / 8;
            repeat (10) @(negedge clk);
            rst     = 1'b0;
            running = 1'b1;
            repeat (30) next_cycle;
        end
    endtask
    integer ph_first, ph_idx;
    task run_loop;
        begin
            errors_at_start = errors;
            phase_name = "RESET";
            loop_begin;
            part_model;
            if (cfg_corners != 0 && !ended) part_corner;
            if (!ended) part_places;
            if (!ended) part_gap;
            if (!ended) part_chains;
            if (!ended) part_flush(1'b0);
            if (!ended) part_lrsc;
            if (!ended && cfg_snoops != 0) part_sc_race;
            if (!ended && cfg_snoops != 0) part_contest;
            if (!ended) part_loops;
            if (!ended && cfg_prefetch != 0) part_prefetch;
            ph_first = draw(9);
            for (ph_idx = 0; ph_idx < 9 && !ended; ph_idx = ph_idx + 1) begin
                run_phase((ph_first + ph_idx) % 9, cfg_ops / 10 + 1);
                if (ph_idx == 2 && !ended) part_full;
                if (ph_idx == 4 && !ended) part_answers;
                if (ph_idx == 5 && !ended) part_flush(1'b0);
                if (ph_idx == 6 && !ended) part_clean;
            end
            if (!ended) run_phase(8, cfg_ops / 10 + 1);
            if (!ended) part_flush(1'b1);
            if (!ended) begin
                if (errors != errors_at_start)
                    loops_failed = loops_failed + 1;
                $display("LOOP %0d of %0d: %0s  seed %0d, %0d requests, %0d cycles, %0d errors, %0d findings so far",
                    loop_no, cfg_loops,
                    (errors == errors_at_start) ? "PASS" : "FAIL",
                    loop_seed, sent_loop, cyc, errors - errors_at_start,
                    findings);
            end
        end
    endtask
    integer rep_idx, rep_bit, goals_missing;
    task print_missing;
        input integer number;
        begin
            goal_word = goal_bits[number];
            for (rep_bit = 0; rep_bit < 18; rep_bit = rep_bit + 1)
                if (!goal_word[rep_bit])
                    $display("COVER               missing: AMO%0s %0d bits, line %0s",
                        op_name(rep_bit / 2), 32 << (rep_bit % 2),
                        place_name(number - G_AT));
        end
    endtask
    task print_report;
        begin
            $display("");
            $display("==== numbers ====");
            $display("cycles %0d, requests sent %0d, answered %0d",
                     cycles_total, sent_total, done_total);
            $display("answers: load %0d, store %0d, LR %0d, SC %0d, AMO %0d, vector load %0d, vector store %0d",
                kind_count[0], kind_count[1], kind_count[2], kind_count[3],
                kind_count[4], kind_count[5], kind_count[6]);
            $display("SC: %0d written, %0d failed (%0d of them with no snoop seen while the SC was open and no known reason)",
                goal_seen[G_SC_OK], goal_seen[G_SC_FAIL], sc_failed_quiet);
            $display("foreign writes %0d, of them between open atomics %0d",
                     goal_seen[G_OUTSIDE], goal_seen[G_RACE]);
            for (rep_idx = 0; rep_idx < PLACES; rep_idx = rep_idx + 1)
                $display("AMOs sent with the line %0s: %0d",
                         place_name(rep_idx), place_count[rep_idx]);
            $display("most open AMOs on one line %0d of %0d; longest AMO %0d cycles",
                     chain_open_max, NIDX, amo_latency_max);
            $display("longest latency per port %0d / %0d / %0d / %0d",
                latency_max[0], latency_max[1], latency_max[2],
                latency_max[3]);
            if (PROBES != 0) begin
                $display("highest fill, bank 0..3: tracker %0d %0d %0d %0d of %0d; MSHR %0d %0d %0d %0d of %0d",
                    max_tracker[0], max_tracker[1], max_tracker[2],
                    max_tracker[3], `L1D_TRK_ENTRIES,
                    max_mshr[0], max_mshr[1], max_mshr[2], max_mshr[3],
                    MSHRS);
                $display("highest fill, bank 0..3: victim cache %0d %0d %0d %0d of %0d; snoop buffer %0d %0d %0d %0d of %0d",
                    max_vc[0], max_vc[1], max_vc[2], max_vc[3], SLOTS,
                    max_snp[0], max_snp[1], max_snp[2], max_snp[3],
                    SNP_DEPTH);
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
                    if (rep_idx >= G_AT && rep_idx < G_AT + PLACES)
                        print_missing(rep_idx);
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
            if (findings != 0)
                $display("FINDINGS: %0d times no progress under snoops, see the lines FINDING above",
                         findings);
            if (errors != 0)
                $display("TEST FAILED: tb_amo_stress, %0d errors, %0d findings, last loop %0d (seed %0d), %0d earlier loops failed",
                         errors, findings, loop_no, loop_seed, loops_failed);
            else if (done_total == 0)
                $display("TEST FAILED: tb_amo_stress, nothing was tested (LOOPS = 0?)");
            else if (goals_missing != 0 && cfg_strict != 0)
                $display("TEST FAILED: tb_amo_stress, no error but %0d goals not covered (STRICT_COVER)",
                         goals_missing);
            else if (findings != 0 && cfg_strict_progress != 0)
                $display("TEST FAILED: tb_amo_stress, no error but %0d findings (STRICT_PROGRESS)",
                         findings);
            else
                $display("TEST PASSED: tb_amo_stress, %0d loops, first seed %0d, %0d requests, %0d AMOs, %0d findings, %0d goals not covered",
                         cfg_loops, cfg_seed, done_total, kind_count[K_AMO],
                         findings, goals_missing);
            $finish;
        end
    endtask
    integer ini_idx;
    initial begin : main_proc
        cfg_loops      = `LOOPS;
        cfg_ops        = `OPS;
        cfg_seed       = `SEED;
        cfg_chain      = `CHAIN;
        cfg_corners    = `CORNERS;
        cfg_tries      = `TRIES;
        cfg_starve     = `STARVE;
        cfg_verbose    = `VERBOSE;
        cfg_progress   = `PROGRESS;
        cfg_max_errors = `MAX_ERRORS;
        cfg_shared     = `SHARED_PCT;
        cfg_ud         = `UD_PCT;
        cfg_snoops     = `SNOOPS;
        cfg_prefetch   = `PREFETCH;
        cfg_strict     = `STRICT_COVER;
        cfg_strict_progress = `STRICT_PROGRESS;
        if ($value$plusargs("LOOPS=%d", cfg_loops)) ;
        if ($value$plusargs("OPS=%d", cfg_ops)) ;
        if ($value$plusargs("SEED=%d", cfg_seed)) ;
        if ($value$plusargs("CHAIN=%d", cfg_chain)) ;
        if ($value$plusargs("CORNERS=%d", cfg_corners)) ;
        if ($value$plusargs("TRIES=%d", cfg_tries)) ;
        if ($value$plusargs("STARVE=%d", cfg_starve)) ;
        if ($value$plusargs("VERBOSE=%d", cfg_verbose)) ;
        if ($value$plusargs("PROGRESS=%d", cfg_progress)) ;
        if ($value$plusargs("MAX_ERRORS=%d", cfg_max_errors)) ;
        if ($value$plusargs("SHARED_PCT=%d", cfg_shared)) ;
        if ($value$plusargs("UD_PCT=%d", cfg_ud)) ;
        if ($value$plusargs("SNOOPS=%d", cfg_snoops)) ;
        if ($value$plusargs("PREFETCH=%d", cfg_prefetch)) ;
        if ($value$plusargs("STRICT_COVER=%d", cfg_strict)) ;
        if ($value$plusargs("STRICT_PROGRESS=%d", cfg_strict_progress)) ;
        if (cfg_chain < 1)  cfg_chain  = 1;
        if (cfg_tries < 1)  cfg_tries  = 1;
        if (cfg_starve < 1) cfg_starve = 1;
        ended = 1'b0; running = 1'b0; errors = 0; loops_failed = 0;
        findings = 0; sc_failed_quiet = 0; chain_open_max = 0;
        amo_latency_max = 0;
        cyc = 0; cycles_total = 0; sent_total = 0; done_total = 0;
        goals_missing = 0; loop_no = 0;
        loop_seed = cfg_seed;
        stop_prev = 4'd0; ready_draw = 4'd0;
        for (ini_idx = 0; ini_idx < 7; ini_idx = ini_idx + 1) begin
            kind_count[ini_idx]  = 0;
            place_count[ini_idx] = 0;
        end
        for (ini_idx = 0; ini_idx < 4; ini_idx = ini_idx + 1) begin
            latency_max[ini_idx] = 0;
            max_tracker[ini_idx] = 0;
            max_mshr[ini_idx]    = 0;
            max_vc[ini_idx]      = 0;
            max_snp[ini_idx]     = 0;
        end
        goals_setup;
        $display("tb_amo_stress: %0d loops, %0d random requests per loop, first seed %0d, %0d sets, chain %0d, tries %0d, starve %0d, shared %0d %%, UD %0d %%, snoops %0d, prefetch %0d, verbose %0d",
            cfg_loops, cfg_ops, cfg_seed, SETS, cfg_chain, cfg_tries,
            cfg_starve, cfg_shared, cfg_ud, cfg_snoops, cfg_prefetch,
            cfg_verbose);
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
