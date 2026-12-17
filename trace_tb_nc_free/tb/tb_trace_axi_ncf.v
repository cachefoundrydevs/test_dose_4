`timescale 1ns/1ps
`default_nettype none
`ifdef PF
`define TRACE_TB_PF `PF
`else
`define TRACE_TB_PF 1
`endif
`ifdef L2LAT
`define TRACE_TB_L2LAT `L2LAT
`else
`define TRACE_TB_L2LAT 7
`endif
`ifdef MEM_LINES
`define TRACE_TB_MEM_LINES `MEM_LINES
`else
`define TRACE_TB_MEM_LINES 65536
`endif
`ifdef MON_MARK_ADDR
`define TRACE_TB_MON_MARK `MON_MARK_ADDR
`else
`define TRACE_TB_MON_MARK 64'h0000_0000_0003_FFC0
`endif
module tb_trace_axi_ncf #(
    parameter        PF_ON          = `TRACE_TB_PF,
    parameter        L2_LATENCY_CYCLES = `TRACE_TB_L2LAT,
    parameter        MEM_LINE_SLOTS = `TRACE_TB_MEM_LINES,
    parameter [63:0] MON_MARK       = `TRACE_TB_MON_MARK
);
    localparam ADDR_WIDTH      = 64;
    localparam CPU_DATA_WIDTH  = 64;
    localparam LINE_BYTES      = 64;
    localparam AXI_DATA_WIDTH  = 128;
    localparam BEAT_BYTES      = AXI_DATA_WIDTH / 8;
    localparam ARLEN_WIDTH     = 3;
    localparam AXI_LEN_WIDTH   = 8;
    localparam READ_ID_WIDTH   = 6;
    localparam WRITE_ID_WIDTH  = 9;
    localparam IDX_WIDTH       = 3;
    localparam IDX_COUNT       = (1 << IDX_WIDTH);
    localparam SIZE_WIDTH      = 2;
    localparam MASTER_ID_WIDTH = 2;
    localparam RESET_CYCLES    = 20;
    localparam DRAIN_CYCLES    = 200;
    localparam CHAR_NEWLINE    = 10;
    localparam CHAR_RETURN     = 13;
    localparam CHAR_SPACE      = 32;
    localparam CHAR_TAB        = 9;
    localparam CHAR_HASH       = 35;
    localparam END_OF_FILE     = -1;
    localparam [1:0] SIZE_DOUBLE = 2'd3;
    reg clk;
    reg rst;
    initial begin : clock_proc
        clk = 1'b0;
        forever #5 clk = ~clk;
    end
    reg                        valid_cpu;
    reg                        cachable;
    reg                        rd_wr_cpu;
    reg  [SIZE_WIDTH-1:0]      mem_size_cpu;
    reg  [IDX_WIDTH-1:0]       idx_from_cpu;
    reg  [ADDR_WIDTH-1:0]      PC_from_cpu;
    reg  [ADDR_WIDTH-1:0]      inst_pc;
    reg  [CPU_DATA_WIDTH-1:0]  data_from_cpu;
    wire [MASTER_ID_WIDTH-1:0] master_id_zero;
    wire                       flush_off;
    wire                       clean_off;
    wire                       read_enable_on;
    wire                       stop;
    wire                       clean_complete;
    wire                       flush_complete;
    wire                       mem_err;
    wire                       answer_valid;
    wire                       answer_is_store;
    wire [SIZE_WIDTH-1:0]      answer_size;
    wire [MASTER_ID_WIDTH-1:0] answer_master_id;
    wire [IDX_WIDTH-1:0]       answer_idx;
    wire [CPU_DATA_WIDTH-1:0]  answer_data;
    wire                       axi_arvalid;
    wire                       axi_arready;
    wire [ADDR_WIDTH-1:0]      axi_araddr;
    wire [READ_ID_WIDTH-1:0]   axi_arid;
    wire [ARLEN_WIDTH-1:0]     axi_arlen;
    wire [AXI_LEN_WIDTH-1:0]   axi_arlen_full;
    wire [2:0]                 axi_arsize;
    wire [1:0]                 axi_arburst;
    wire                       axi_arlock;
    wire [3:0]                 axi_arcache;
    wire [2:0]                 axi_arprot;
    wire [3:0]                 axi_arqos;
    wire                       axi_rvalid;
    wire                       axi_rready;
    wire [AXI_DATA_WIDTH-1:0]  axi_rdata;
    wire [READ_ID_WIDTH-1:0]   axi_rid;
    wire [1:0]                 axi_rresp;
    wire                       axi_rlast;
    wire                       axi_awvalid;
    wire                       axi_awready;
    wire [ADDR_WIDTH-1:0]      axi_awaddr;
    wire [WRITE_ID_WIDTH-1:0]  axi_awid;
    wire [ARLEN_WIDTH-1:0]     axi_awlen;
    wire [AXI_LEN_WIDTH-1:0]   axi_awlen_full;
    wire [2:0]                 axi_awsize;
    wire [1:0]                 axi_awburst;
    wire                       axi_awlock;
    wire [3:0]                 axi_awcache;
    wire [2:0]                 axi_awprot;
    wire [3:0]                 axi_awqos;
    wire                       axi_wvalid;
    wire                       axi_wready;
    wire                       axi_wlast;
    wire [AXI_DATA_WIDTH-1:0]  axi_wdata;
    wire [WRITE_ID_WIDTH-1:0]  axi_wid;
    wire [BEAT_BYTES-1:0]      axi_wstrb;
    wire                       axi_bvalid;
    wire                       axi_bready;
    wire [1:0]                 axi_bresp;
    wire [WRITE_ID_WIDTH-1:0]  axi_bid;
    reg                        memory_summary_request;
    wire                       memory_load_done;
    wire [31:0]                memory_unknown_reads;
    wire [31:0]                memory_protocol_errors;
    wire [31:0]                memory_file_errors;
    assign master_id_zero = {MASTER_ID_WIDTH{1'b0}};
    assign flush_off      = 1'b0;
    assign clean_off      = 1'b0;
    assign read_enable_on = 1'b1;
    assign axi_arlen_full = {{(AXI_LEN_WIDTH-ARLEN_WIDTH){1'b0}}, axi_arlen};
    assign axi_awlen_full = {{(AXI_LEN_WIDTH-ARLEN_WIDTH){1'b0}}, axi_awlen};
`ifdef NCF_SINGLE_L2
    ncf_soc_single_l2 #(
`else
    ncf_soc_4bank #(
`endif
        .L2_MODEL          (0),
        .L2_LATENCY        (L2_LATENCY_CYCLES),
        .ENABLE_PF         (PF_ON),
        .PERF_PRINT_PERIOD (0)
    ) dut (
        .clk                             (clk),
        .rst                             (rst),
        .flush                           (flush_off),
        .clean                           (clean_off),
        .valid_cpu                       (valid_cpu),
        .cachable                        (cachable),
        .rd_wr_cpu                       (rd_wr_cpu),
        .mem_size_cpu                    (mem_size_cpu),
        .master_id_from_cpu              (master_id_zero),
        .idx_from_cpu                    (idx_from_cpu),
        .PC_from_cpu                     (PC_from_cpu),
        .inst_pc_from_cpu                (inst_pc),
        .data_from_cpu                   (data_from_cpu),
        .axi_arvalid                     (axi_arvalid),
        .axi_araddr                      (axi_araddr),
        .axi_arid                        (axi_arid),
        .axi_arlen                       (axi_arlen),
        .axi_arsize                      (axi_arsize),
        .axi_arburst                     (axi_arburst),
        .axi_arlock                      (axi_arlock),
        .axi_arcache                     (axi_arcache),
        .axi_arprot                      (axi_arprot),
        .axi_arqos                       (axi_arqos),
        .axi_arready                     (axi_arready),
        .axi_rvalid                      (axi_rvalid),
        .axi_rdata                       (axi_rdata),
        .axi_rid                         (axi_rid),
        .axi_rres                        (axi_rresp),
        .axi_rlast                       (axi_rlast),
        .axi_rready                      (axi_rready),
        .axi_wr_arvalid                  (axi_awvalid),
        .axi_wr_araddr                   (axi_awaddr),
        .axi_wr_arid                     (axi_awid),
        .axi_wr_arlen                    (axi_awlen),
        .axi_wr_arsize                   (axi_awsize),
        .axi_wr_arburst                  (axi_awburst),
        .axi_wr_arlock                   (axi_awlock),
        .axi_wr_arcache                  (axi_awcache),
        .axi_wr_arprot                   (axi_awprot),
        .axi_wr_arqos                    (axi_awqos),
        .axi_wr_arready                  (axi_awready),
        .axi_wr_d_valid                  (axi_wvalid),
        .axi_wr_d_last                   (axi_wlast),
        .axi_wr_d_data                   (axi_wdata),
        .axi_wr_d_id                     (axi_wid),
        .axi_wr_strobe                   (axi_wstrb),
        .axi_wr_d_ready                  (axi_wready),
        .axi_wr_res_valid                (axi_bvalid),
        .axi_wr_res_error_info           (axi_bresp),
        .axi_wr_res_addr_id              (axi_bid),
        .axi_wr_res_ready                (axi_bready),
        .stop                            (stop),
        .read_enable_from_lsu            (read_enable_on),
        .clean_complete                  (clean_complete),
        .flush_complete                  (flush_complete),
        .mem_err                         (mem_err),
        .final_r_cache_hit_from_sheduler (answer_valid),
        .final_r_hit_rd_wr_from_sheduler (answer_is_store),
        .final_r_mem_size_from_sheduler  (answer_size),
        .final_r_master_id_from_sheduler (answer_master_id),
        .final_r_idx_from_sheduler       (answer_idx),
        .final_r_data_from_sheduler      (answer_data)
    );
    axi_mem_slave_file #(
        .ADDR_WIDTH       (ADDR_WIDTH),
        .DATA_WIDTH       (AXI_DATA_WIDTH),
        .READ_ID_WIDTH    (READ_ID_WIDTH),
        .WRITE_ID_WIDTH   (WRITE_ID_WIDTH),
        .LINE_BYTES       (LINE_BYTES),
        .MEM_LINES        (MEM_LINE_SLOTS)
    ) u_axi_memory (
        .clk                  (clk),
        .rst                  (rst),
        .s_axi_arid           (axi_arid),
        .s_axi_araddr         (axi_araddr),
        .s_axi_arlen          (axi_arlen_full),
        .s_axi_arsize         (axi_arsize),
        .s_axi_arburst        (axi_arburst),
        .s_axi_arvalid        (axi_arvalid),
        .s_axi_arready        (axi_arready),
        .s_axi_rid            (axi_rid),
        .s_axi_rdata          (axi_rdata),
        .s_axi_rresp          (axi_rresp),
        .s_axi_rlast          (axi_rlast),
        .s_axi_rvalid         (axi_rvalid),
        .s_axi_rready         (axi_rready),
        .s_axi_awid           (axi_awid),
        .s_axi_awaddr         (axi_awaddr),
        .s_axi_awlen          (axi_awlen_full),
        .s_axi_awsize         (axi_awsize),
        .s_axi_awburst        (axi_awburst),
        .s_axi_awvalid        (axi_awvalid),
        .s_axi_awready        (axi_awready),
        .s_axi_wdata          (axi_wdata),
        .s_axi_wstrb          (axi_wstrb),
        .s_axi_wlast          (axi_wlast),
        .s_axi_wvalid         (axi_wvalid),
        .s_axi_wready         (axi_wready),
        .s_axi_bid            (axi_bid),
        .s_axi_bresp          (axi_bresp),
        .s_axi_bvalid         (axi_bvalid),
        .s_axi_bready         (axi_bready),
        .summary_request      (memory_summary_request),
        .load_done            (memory_load_done),
        .unknown_read_count   (memory_unknown_reads),
        .protocol_error_count (memory_protocol_errors),
        .file_error_count     (memory_file_errors)
    );
    localparam MON_BANKS  = 4;
    localparam MON_SEAT_W = 3;
    localparam MON_ACT_W  = 3;
    wire [MON_BANKS-1:0]            mon_live;
    wire [MON_BANKS-1:0]            mon_cacheable;
    wire [MON_BANKS-1:0]            mon_store;
    wire [MON_BANKS-1:0]            mon_hit;
    wire [MON_BANKS-1:0]            mon_mshr_hit;
    wire [MON_BANKS-1:0]            mon_vc_hit;
    wire [MON_BANKS-1:0]            mon_rsp_valid;
    wire [MON_BANKS-1:0]            mon_action_valid;
    wire [MON_BANKS-1:0]            mon_lsu_pf;
    wire [MON_BANKS-1:0]            mon_mshr_allocate;
    wire [MON_BANKS*MON_ACT_W-1:0]  mon_action_code;
    wire [MON_BANKS*MON_SEAT_W-1:0] mon_seat;
    genvar mon_bank_idx;
    generate
        for (mon_bank_idx = 0; mon_bank_idx < MON_BANKS; mon_bank_idx = mon_bank_idx + 1) begin : g_mon
            assign mon_live[mon_bank_idx]          = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_live;
            assign mon_cacheable[mon_bank_idx]     = 1'b1;
            assign mon_store[mon_bank_idx]         = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_store;
            assign mon_hit[mon_bank_idx]           = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_hit;
            assign mon_mshr_hit[mon_bank_idx]      = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.mshr_hit;
            assign mon_vc_hit[mon_bank_idx]        = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.vc_hit;
            assign mon_rsp_valid[mon_bank_idx]     = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_rsp_valid;
            assign mon_action_valid[mon_bank_idx]  = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_action_valid;
            assign mon_action_code[mon_bank_idx*MON_ACT_W +: MON_ACT_W] =
                dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_action_code;
            assign mon_seat[mon_bank_idx*MON_SEAT_W +: MON_SEAT_W] =
                dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_seat;
            assign mon_lsu_pf[mon_bank_idx]        = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_lsu_pf;
            assign mon_mshr_allocate[mon_bank_idx] = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.mshr_allocate;
        end
    endgenerate
    l1d_hit_monitor #(
        .BANKS       (MON_BANKS),
        .SEAT_W      (MON_SEAT_W),
        .ACTION_W    (MON_ACT_W),
        .IDX_W       (IDX_WIDTH),
        .TRACE_LIMIT (0),
        .MARK_ADDR   (MON_MARK)
    ) u_hit_monitor (
        .clk             (clk),
        .rst             (rst),
        .cpu_valid       (valid_cpu),
        .cpu_is_store    (rd_wr_cpu),
        .cpu_cacheable   (cachable),
        .cpu_addr        (PC_from_cpu),
        .cpu_data        (data_from_cpu),
        .cpu_idx         (idx_from_cpu),
        .cpu_pc          (inst_pc),
        .rsp_valid       (answer_valid),
        .rsp_idx         (answer_idx),
        .rsp_is_write    (answer_is_store),
        .rsp_data        (answer_data),
        .cpu_size        (mem_size_cpu),
        .s2_live         (mon_live),
        .s2_cacheable    (mon_cacheable),
        .s2_store        (mon_store),
        .s2_hit          (mon_hit),
        .mshr_hit        (mon_mshr_hit),
        .vc_hit          (mon_vc_hit),
        .s2_rsp_valid    (mon_rsp_valid),
        .s2_action_valid (mon_action_valid),
        .s2_action_code  (mon_action_code),
        .s2_seat         (mon_seat),
        .s2_lsu_pf       (mon_lsu_pf),
        .mshr_allocate   (mon_mshr_allocate)
    );
    reg  [8*256-1:0] access_file_name;
    integer          inflight_limit;
    integer          hang_limit;
    integer          cycle_limit;
    integer          progress_every;
    reg              strict_memory;
    integer          access_fd;
    integer          access_char;
    integer          access_scan_count;
    integer          access_line;
    integer          access_format_errors;
    reg  [7:0]       op_kind;
    reg  [63:0]      op_addr;
    reg  [63:0]      op_data;
    reg  [63:0]      op_pc;
    integer          op_size;
    integer          op_cacheable;
    integer          op_check;
    reg              op_ready;
    reg              op_search_done;
    reg              trace_done;
    reg              end_marker_seen;
    reg              marker_added;
    task skip_access_line;
        begin
            access_char = $fgetc(access_fd);
            while (access_char != CHAR_NEWLINE && access_char != END_OF_FILE) begin
                access_char = $fgetc(access_fd);
            end
            access_line = access_line + 1;
        end
    endtask
    task read_next_op;
        begin
            op_ready       = 1'b0;
            op_search_done = trace_done;
            while (!op_search_done) begin
                access_char = $fgetc(access_fd);
                if (access_char == END_OF_FILE) begin
                    trace_done     = 1'b1;
                    op_search_done = 1'b1;
                end else if (access_char == CHAR_NEWLINE) begin
                    access_line = access_line + 1;
                end else if (access_char == CHAR_SPACE || access_char == CHAR_TAB || access_char == CHAR_RETURN) begin
                end else if (access_char == CHAR_HASH) begin
                    skip_access_line;
                end else if (access_char == "L" || access_char == "l" || access_char == "S" || access_char == "s") begin
                    op_kind = (access_char == "S" || access_char == "s") ? "S" : "L";
                    access_scan_count = $fscanf(access_fd, "%h %d %h %h %d %d",
                                                op_addr, op_size, op_data, op_pc, op_cacheable, op_check);
                    if (access_scan_count != 6 || op_size < 0 || op_size > 3) begin
                        access_format_errors = access_format_errors + 1;
                        $display("ERROR ACCESS FILE: line %0d is not '<L|S> <addr> <size 0..3> <data> <pc> <cacheable> <check>' (%0d fields read): reading stopped",
                                 access_line + 1, access_scan_count + 1);
                        trace_done     = 1'b1;
                        op_search_done = 1'b1;
                    end else begin
                        op_ready       = 1'b1;
                        op_search_done = 1'b1;
                        if (op_kind == "S" && op_addr == MON_MARK && op_data[1:0] == 2'd3)
                            end_marker_seen = 1'b1;
                    end
                    skip_access_line;
                end else begin
                    access_format_errors = access_format_errors + 1;
                    $display("ERROR ACCESS FILE: line %0d starts with character %0d, not L, S or #: line skipped",
                             access_line + 1, access_char);
                    skip_access_line;
                end
            end
        end
    endtask
    reg              out_valid  [0:IDX_COUNT-1];
    reg              out_store  [0:IDX_COUNT-1];
    reg  [1:0]       out_size   [0:IDX_COUNT-1];
    reg  [63:0]      out_addr   [0:IDX_COUNT-1];
    reg  [63:0]      out_pc     [0:IDX_COUNT-1];
    reg  [63:0]      out_expect [0:IDX_COUNT-1];
    reg              out_check  [0:IDX_COUNT-1];
    integer          out_number [0:IDX_COUNT-1];
    integer          in_flight;
    integer          sent;
    integer          sent_loads;
    integer          sent_stores;
    integer          sent_noncacheable;
    integer          answered;
    integer          loads_checked;
    integer          data_mismatches;
    integer          other_errors;
    integer          cycle;
    integer          first_send_cycle;
    integer          last_answer_cycle;
    integer          slot_idx;
    integer          next_idx;
    reg              free_found;
    reg  [IDX_WIDTH-1:0] free_idx;
    integer          end_phase;
    reg              test_failed;
    reg  [63:0]      value_mask;
    function [63:0] size_mask;
        input [1:0] size_code;
        begin
            size_mask = (size_code == SIZE_DOUBLE) ? 64'hFFFF_FFFF_FFFF_FFFF
                                                   : ((64'd1 << (8 << size_code)) - 64'd1);
        end
    endfunction
    initial begin : start_proc
        rst <= 1'b1;
        valid_cpu <= 1'b0; cachable <= 1'b1;
        rd_wr_cpu <= 1'b0; mem_size_cpu <= 2'd0;
        idx_from_cpu <= {IDX_WIDTH{1'b0}}; PC_from_cpu <= 64'd0;
        inst_pc <= 64'd0; data_from_cpu <= 64'd0;
        memory_summary_request <= 1'b0;
        if (!$value$plusargs("ACCESS_FILE=%s", access_file_name)) access_file_name = "access.txt";
        if (!$value$plusargs("MAX_INFLIGHT=%d", inflight_limit)) inflight_limit = IDX_COUNT;
        if (!$value$plusargs("HANG_CYCLES=%d", hang_limit)) hang_limit = 20000;
        if (!$value$plusargs("MAX_CYCLES=%d", cycle_limit)) cycle_limit = 200000000;
        if (!$value$plusargs("PROGRESS_EVERY=%d", progress_every)) progress_every = 20000;
        strict_memory = $test$plusargs("STRICT_MEM") ? 1'b1 : 1'b0;
        if (inflight_limit < 1) inflight_limit = 1;
        if (inflight_limit > IDX_COUNT) inflight_limit = IDX_COUNT;
        for (slot_idx = 0; slot_idx < IDX_COUNT; slot_idx = slot_idx + 1) out_valid[slot_idx] = 1'b0;
        in_flight = 0; sent = 0; sent_loads = 0; sent_stores = 0; sent_noncacheable = 0; answered = 0;
        loads_checked = 0; data_mismatches = 0; other_errors = 0; cycle = 0; first_send_cycle = -1;
        last_answer_cycle = 0; next_idx = 0; end_phase = 0;
        trace_done = 1'b0; op_ready = 1'b0; end_marker_seen = 1'b0; marker_added = 1'b0;
        access_line = 0; access_format_errors = 0;
`ifndef HITMON_NO_STOP
        $display("WARNING: compile with HITMON_NO_STOP defined, else the hit monitor stops the run before the summary");
`endif
        $display("tb_trace_axi: ACCESS file %0s, PF %0d, L2LAT %0d, max in flight %0d, MEM_LINES %0d, marker 0x%0h",
                 access_file_name, PF_ON, L2_LATENCY_CYCLES, inflight_limit, MEM_LINE_SLOTS, MON_MARK);
        access_fd = $fopen(access_file_name, "r");
        if (access_fd == 0) begin
            $display("TEST FAILED: ACCESS file '%0s' not found (+ACCESS_FILE=<name>)", access_file_name);
            $finish;
        end
        read_next_op;
        repeat (RESET_CYCLES) @(posedge clk);
        if (memory_file_errors != 32'd0) begin
            $display("TEST FAILED: the MEM file could not be read (%0d errors, see above)", memory_file_errors);
            $finish;
        end
        rst <= 1'b0;
    end
    always @(posedge clk) begin : cpu_proc
        if (!rst) begin
            cycle = cycle + 1;
            if (answer_valid) begin
                answered          = answered + 1;
                last_answer_cycle = cycle;
                if (!out_valid[answer_idx]) begin
                    other_errors = other_errors + 1;
                    $display("ERROR EXTRA ANSWER: cycle %0d idx %0d (%s, data 0x%h): no request with this idx is waiting",
                             cycle, answer_idx, answer_is_store ? "store-ack" : "load", answer_data);
                end else begin
                    if (answer_is_store != out_store[answer_idx]) begin
                        other_errors = other_errors + 1;
                        $display("ERROR KIND: cycle %0d idx %0d answered as %s, access #%0d was a %s at 0x%0h pc 0x%0h",
                                 cycle, answer_idx, answer_is_store ? "store-ack" : "load", out_number[answer_idx],
                                 out_store[answer_idx] ? "STORE" : "LOAD", out_addr[answer_idx], out_pc[answer_idx]);
                    end else if (!out_store[answer_idx] && out_check[answer_idx]) begin
                        loads_checked = loads_checked + 1;
                        value_mask    = size_mask(out_size[answer_idx]);
                        if ((answer_data & value_mask) != (out_expect[answer_idx] & value_mask)) begin
                            data_mismatches = data_mismatches + 1;
                            $display("ERROR DATA: cycle %0d access #%0d LOAD 0x%0h size %0d pc 0x%0h: got 0x%h expected 0x%h",
                                     cycle, out_number[answer_idx], out_addr[answer_idx], out_size[answer_idx],
                                     out_pc[answer_idx], answer_data & value_mask, out_expect[answer_idx] & value_mask);
                        end
                    end
                    out_valid[answer_idx] = 1'b0;
                    in_flight = in_flight - 1;
                end
            end
            if (trace_done && !op_ready && in_flight == 0 && !end_marker_seen && !marker_added) begin
                op_kind      = "S";
                op_addr      = MON_MARK;
                op_size      = 3;
                op_data      = 64'd3;
                op_pc        = 64'd0;
                op_cacheable = 0;
                op_check     = 0;
                op_ready     = 1'b1;
                marker_added = 1'b1;
            end
            valid_cpu <= 1'b0;
            free_found = 1'b0;
            free_idx   = {IDX_WIDTH{1'b0}};
            for (slot_idx = 0; slot_idx < IDX_COUNT; slot_idx = slot_idx + 1) begin
                if (!free_found && !out_valid[(next_idx + slot_idx) % IDX_COUNT]) begin
                    free_found = 1'b1;
                    free_idx   = (next_idx + slot_idx) % IDX_COUNT;
                end
            end
            if (op_ready && !stop && free_found && in_flight < inflight_limit) begin
                valid_cpu     <= 1'b1;
                rd_wr_cpu     <= (op_kind == "S");
                cachable      <= (op_cacheable != 0);
                mem_size_cpu  <= op_size[1:0];
                idx_from_cpu  <= free_idx;
                PC_from_cpu   <= op_addr;
                inst_pc       <= op_pc;
                data_from_cpu <= op_data;
                out_valid[free_idx]  = 1'b1;
                out_store[free_idx]  = (op_kind == "S");
                out_size[free_idx]   = op_size[1:0];
                out_addr[free_idx]   = op_addr;
                out_pc[free_idx]     = op_pc;
                out_expect[free_idx] = op_data;
                out_check[free_idx]  = (op_check != 0);
                out_number[free_idx] = sent;
                in_flight = in_flight + 1;
                sent      = sent + 1;
                if (op_kind == "S") sent_stores = sent_stores + 1;
                else sent_loads = sent_loads + 1;
                if (op_cacheable == 0) sent_noncacheable = sent_noncacheable + 1;
                if (first_send_cycle < 0) first_send_cycle = cycle;
                next_idx = (free_idx + 1) % IDX_COUNT;
                if (progress_every > 0 && sent % progress_every == 0)
                    $display("progress: %0d accesses sent at cycle %0d", sent, cycle);
                if (marker_added) op_ready = 1'b0;
                else read_next_op;
            end
            if (end_phase == 0 && trace_done && !op_ready && in_flight == 0 && (end_marker_seen || marker_added)
                && cycle > last_answer_cycle + DRAIN_CYCLES) begin
                memory_summary_request <= 1'b1;
                end_phase = 1;
            end else if (end_phase == 1) begin
                memory_summary_request <= 1'b0;
                end_phase = 2;
            end else if (end_phase == 2) begin
                test_failed = (data_mismatches != 0) || (other_errors != 0) || (access_format_errors != 0)
                              || (answered != sent) || (sent - (marker_added ? 1 : 0) == 0) || (memory_protocol_errors != 32'd0)
                              || (memory_file_errors != 32'd0) || mem_err
                              || (strict_memory && memory_unknown_reads != 32'd0);
                $display("summary: ACCESS file %0s: %0d accesses sent (%0d loads, %0d stores, %0d non-cacheable)%0s",
                         access_file_name, sent, sent_loads, sent_stores, sent_noncacheable,
                         marker_added ? ", incl. 1 END marker store added by the testbench" : "");
                $display("summary: %0d answers; %0d loads checked, %0d data mismatches, %0d other answer errors, %0d ACCESS format errors",
                         answered, loads_checked, data_mismatches, other_errors, access_format_errors);
                $display("summary: %0d cycles after reset, %0d from the first request to the last answer",
                         cycle, last_answer_cycle - first_send_cycle);
                $display("summary: AXI memory: %0d unknown-line read bursts%0s, %0d protocol errors, %0d MEM file errors, mem_err %0d",
                         memory_unknown_reads, strict_memory ? " (STRICT_MEM: errors)" : " (warning: zeros returned, as Spike memory)",
                         memory_protocol_errors, memory_file_errors, mem_err);
                if (sent - (marker_added ? 1 : 0) == 0)
                    $display("ERROR ACCESS FILE: no access in %0s", access_file_name);
                if (!test_failed) begin
                    $display("TEST PASSED");
                end else begin
                    $display("TEST FAILED: %0d data mismatches, %0d answer errors, %0d format errors, %0d sent / %0d answered, AXI %0d protocol / %0d file errors%0s%0s",
                             data_mismatches, other_errors, access_format_errors, sent, answered,
                             memory_protocol_errors, memory_file_errors, mem_err ? ", mem_err" : "",
                             (strict_memory && memory_unknown_reads != 32'd0) ? ", unknown-line reads (STRICT_MEM)" : "");
                end
                $finish;
            end
            if (in_flight > 0 && cycle > last_answer_cycle + hang_limit) begin
                $display("ERROR HANG: no answer for %0d cycles at cycle %0d; %0d requests waiting:", hang_limit, cycle, in_flight);
                for (slot_idx = 0; slot_idx < IDX_COUNT; slot_idx = slot_idx + 1) begin
                    if (out_valid[slot_idx])
                        $display("  idx %0d access #%0d %s addr 0x%0h size %0d pc 0x%0h", slot_idx, out_number[slot_idx],
                                 out_store[slot_idx] ? "STORE" : "LOAD", out_addr[slot_idx], out_size[slot_idx], out_pc[slot_idx]);
                end
                $display("summary: %0d accesses sent, %0d answers, %0d loads checked, %0d data mismatches",
                         sent, answered, loads_checked, data_mismatches);
                $display("TEST FAILED: hang (%0d errors before it)", data_mismatches + other_errors);
                $finish;
            end
            if (cycle >= cycle_limit) begin
                $display("TEST FAILED: cycle limit %0d reached (%0d sent, %0d answered)", cycle_limit, sent, answered);
                $finish;
            end
        end
    end
endmodule
`default_nettype wire
