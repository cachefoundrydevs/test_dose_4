// ============================================================================
// tb_trace_axi.v - generic trace testbench of the D-cache: ACCESS file in, AXI memory from a MEM file
// ============================================================================
// IN SIMPLE WORDS
//   Any program (benchmark) can be tested with the SAME testbench; only two
//   text files change:
//     ACCESS file (+ACCESS_FILE=, default access.txt): the program's loads and
//       stores in program order, one per line:
//         <L|S> <addr hex> <size 0..3> <data hex> <pc hex> <cacheable 0/1> <check 0/1>
//       data = store data, or the value the load must return. '#' = comment.
//     MEM file (+MEM_FILE=, default mem.txt): what memory holds at the start,
//       one 64-byte line per text line: <line address hex> <128 hex digits>.
//   The testbench plays the CPU's load/store unit: it sends the accesses in
//   order to the cache (up to MAX_INFLIGHT at once, one idx each, obeying
//   stop) and checks EVERY answer:
//     - it must carry the idx of a waiting request (else EXTRA ANSWER)
//     - load answer for a load, store acknowledge for a store
//     - a load (check = 1) must return the value of the ACCESS file
//   Behind the cache, axi_mem_slave_file plays the main memory: every line
//   read, write-back and NC access of the cache goes over the cache's ONE AXI
//   port and is answered from (and written into) the MEM file contents.
//   If no answer comes for HANG_CYCLES cycles while requests wait, it prints
//   them and fails. l1d_hit_monitor counts hit / victim-cache hit / merged /
//   miss per request and writes v8_hit_miss_report.txt at the END marker (a
//   store of data 3 to MON_MARK); if the ACCESS file has none, the testbench
//   sends one itself after the last answer (a non-cacheable store, so
//   it makes no line read; counted as "marker added").
//
// DEVICE UNDER TEST
//   dcache_v7_v14_compat with L2_MODEL = 0 (cache_v8/wrapper): l1d_top + four
//   dummy L2 banks (l2_doc_bank = AXI bridge + latency block, L2_LATENCY) +
//   l2_bank_axi_merge -> one AXI4 master (data 128, read id 6, write id 9,
//   AxLEN pins 3 bits). Line read = AR len 3 size 4; write-back = AW len 3 +
//   4 W beats; NC = len 0, one beat at the byte lanes of the address.
//   LATENCY OF A LINE READ (miss): about max(L2LAT, bridge + merge + AXI
//   memory read latency) cycles; the AXI latency adds to the bridge path.
//
// COMPILE-TIME SETTINGS (define, or override the parameter: -P / -G)
//   PF            1       1 = prefetch unit built and on, 0 = not built
//   L2LAT         7       L2_LATENCY of the dummy L2 banks (cycles)
//   MEM_LINES     65536   memory table slots (64-byte lines, 4 MiB)
//   MON_MARK_ADDR 64'h3FFC0  hit monitor marker address (parameter MON_MARK)
//   HITMON_NO_STOP must be defined (else the monitor calls $stop at the END
//                 marker and the summary below is never printed)
// RUN-TIME SETTINGS (plusargs)
//   +ACCESS_FILE=access.txt  +MEM_FILE=mem.txt  +MAX_INFLIGHT=8 (1..8)
//   +HANG_CYCLES=20000  +MAX_CYCLES=200000000  +PROGRESS_EVERY=20000
//   +STRICT_MEM (reads of unknown lines fail the test)
//   +MEM_READ_LATENCY=1  +MEM_WRITE_LATENCY=1  +UART_ADDR=10001000
//   +UART_FILE=uart_out.txt  +MEM_WARN_LIMIT=10   (axi_mem_slave_file)
// RESULT: "TEST PASSED" or "TEST FAILED: <reason>" as the last line; the
//   summary above it; v8_hit_miss_report.txt; uart_out.txt.
//
// WORKED EXAMPLE: access.txt line "L 80001010 2 000000000000002a 80000104 1 1"
//   -> valid_cpu with PC_from_cpu = 0x80001010, mem_size 2 (4 bytes), idx 0;
//   the cache misses, its bank bridge sends AR 0x80001000 len 3; the AXI
//   memory answers the line from mem.txt after MEM_READ_LATENCY cycles; the
//   cache answers idx 0 with data 0x2a in the low 4 bytes -> checked.
//
// ASSUMPTIONS: the ACCESS file is in program order and each access stays in
//   one line; the MEM file plus the earlier stores give the load values (check
//   the pair with tools/check_files.pl before a long run).
// CODING NOTE: a testbench (V-10.3 plain Verilog, no SV classes, no
//   associative arrays: runs in Icarus, Verilator --timing, Vivado xsim).
//   The CPU driver keeps its bookkeeping with blocking assignments in one
//   clocked block (only that block uses it); DUT inputs are written with
//   non-blocking assignments.
// ============================================================================
`timescale 1ns/1ps
`default_nettype none

// ---- compile-time defaults (define on the command line to change) ----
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

module tb_trace_axi #(
    // ---- parameters first, each with its default value (V-7.10) ----
    parameter        PF_ON          = `TRACE_TB_PF,       // default 1: prefetch unit on
    parameter        L2_LATENCY_CYCLES = `TRACE_TB_L2LAT, // default 7: dummy L2 latency
    parameter        MEM_LINE_SLOTS = `TRACE_TB_MEM_LINES, // default 65536: AXI memory lines
    parameter [63:0] MON_MARK       = `TRACE_TB_MON_MARK  // default 0x3FFC0: END marker address
);                                                       // no ports: the top of the simulation
    // ---- local constants (value at the default) ----
    localparam ADDR_WIDTH      = 64;                      // 64 bits: byte address
    localparam CPU_DATA_WIDTH  = 64;                      // 64 bits: load / store data
    localparam LINE_BYTES      = 64;                      // 64 bytes: cache line
    localparam AXI_DATA_WIDTH  = 128;                     // 128 bits: AXI data
    localparam BEAT_BYTES      = AXI_DATA_WIDTH / 8;      // 16 bytes per beat
    localparam ARLEN_WIDTH     = 3;                       // 3 bits: AxLEN pins of the wrapper
    localparam AXI_LEN_WIDTH   = 8;                       // 8 bits: AXI4 AxLEN of the memory
    localparam READ_ID_WIDTH   = 6;                       // 6 bits: AXI read id
    localparam WRITE_ID_WIDTH  = 9;                       // 9 bits: AXI write id
    localparam IDX_WIDTH       = 3;                       // 3 bits: LSU request number
    localparam IDX_COUNT       = (1 << IDX_WIDTH);        // 8 request numbers
    localparam SIZE_WIDTH      = 2;                       // 2 bits: access size code
    localparam MASTER_ID_WIDTH = 2;                       // 2 bits: master id
    localparam RESET_CYCLES    = 20;                      // cycles of reset at the start
    localparam DRAIN_CYCLES    = 200;                     // quiet cycles before the end
    localparam CHAR_NEWLINE    = 10;                      // '\n'
    localparam CHAR_RETURN     = 13;                      // '\r'
    localparam CHAR_SPACE      = 32;                      // ' '
    localparam CHAR_TAB        = 9;                       // '\t'
    localparam CHAR_HASH       = 35;                      // '#'
    localparam END_OF_FILE     = -1;                      // $fgetc at the end
    localparam [1:0] SIZE_DOUBLE = 2'd3;                  // size code of 8 bytes

    // ======================================================================
    // clock and reset
    // ======================================================================
    reg clk;                                              // clock, 10 ns period
    reg rst;                                              // synchronous reset, high
    initial begin : clock_proc
        clk = 1'b0;
        forever #5 clk = ~clk;
    end // initial clock_proc

    // ======================================================================
    // DUT pins
    // ======================================================================
    // ---- requests from the CPU side (driven by this bench) ----
    reg                        valid_cpu;                 // high: a request this cycle
    reg                        cachable;                  // high: cacheable access
    reg                        rd_wr_cpu;                 // high: store
    reg  [SIZE_WIDTH-1:0]      mem_size_cpu;              // 2 bits: 0 = 1 byte .. 3 = 8 bytes
    reg  [IDX_WIDTH-1:0]       idx_from_cpu;              // 3 bits: request number
    reg  [ADDR_WIDTH-1:0]      PC_from_cpu;               // 64 bits: byte ADDRESS (old name)
    reg  [ADDR_WIDTH-1:0]      inst_pc;                   // 64 bits: instruction PC
    reg  [CPU_DATA_WIDTH-1:0]  data_from_cpu;             // 64 bits: store data
    wire [MASTER_ID_WIDTH-1:0] master_id_zero;            // constant 0: master id
    wire                       flush_off;                 // constant 0: no flush
    wire                       clean_off;                 // constant 0: no clean
    wire                       read_enable_on;            // constant 1: answers taken
    // ---- answers and status from the DUT ----
    wire                       stop;                      // high: input queue full
    wire                       clean_complete;            // not used
    wire                       flush_complete;            // not used
    wire                       mem_err;                   // sticky: AXI error seen
    wire                       answer_valid;              // high: an answer this cycle
    wire                       answer_is_store;           // high: store acknowledge
    wire [SIZE_WIDTH-1:0]      answer_size;               // 2 bits: size of the answer
    wire [MASTER_ID_WIDTH-1:0] answer_master_id;          // 2 bits: not used
    wire [IDX_WIDTH-1:0]       answer_idx;                // 3 bits: request number
    wire [CPU_DATA_WIDTH-1:0]  answer_data;               // 64 bits: load data
    // ---- AXI read (DUT master -> memory) ----
    wire                       axi_arvalid;               // AR offered
    wire                       axi_arready;               // AR taken
    wire [ADDR_WIDTH-1:0]      axi_araddr;                // 64 bits
    wire [READ_ID_WIDTH-1:0]   axi_arid;                  // 6 bits
    wire [ARLEN_WIDTH-1:0]     axi_arlen;                 // 3 bits on the wrapper pins
    wire [AXI_LEN_WIDTH-1:0]   axi_arlen_full;            // 8 bits for the memory
    wire [2:0]                 axi_arsize;                // AxSIZE
    wire [1:0]                 axi_arburst;               // AxBURST
    wire                       axi_arlock;                // not used (0)
    wire [3:0]                 axi_arcache;               // not used
    wire [2:0]                 axi_arprot;                // not used
    wire [3:0]                 axi_arqos;                 // not used (0)
    wire                       axi_rvalid;                // R beat shown
    wire                       axi_rready;                // R beat taken
    wire [AXI_DATA_WIDTH-1:0]  axi_rdata;                 // 128 bits
    wire [READ_ID_WIDTH-1:0]   axi_rid;                   // 6 bits
    wire [1:0]                 axi_rresp;                 // RRESP
    wire                       axi_rlast;                 // last beat
    // ---- AXI write (DUT master -> memory) ----
    wire                       axi_awvalid;               // AW offered
    wire                       axi_awready;               // AW taken
    wire [ADDR_WIDTH-1:0]      axi_awaddr;                // 64 bits
    wire [WRITE_ID_WIDTH-1:0]  axi_awid;                  // 9 bits
    wire [ARLEN_WIDTH-1:0]     axi_awlen;                 // 3 bits on the wrapper pins
    wire [AXI_LEN_WIDTH-1:0]   axi_awlen_full;            // 8 bits for the memory
    wire [2:0]                 axi_awsize;                // AxSIZE
    wire [1:0]                 axi_awburst;               // AxBURST
    wire                       axi_awlock;                // not used (0)
    wire [3:0]                 axi_awcache;               // not used
    wire [2:0]                 axi_awprot;                // not used
    wire [3:0]                 axi_awqos;                 // not used (0)
    wire                       axi_wvalid;                // W beat offered
    wire                       axi_wready;                // W beat taken
    wire                       axi_wlast;                 // last W beat
    wire [AXI_DATA_WIDTH-1:0]  axi_wdata;                 // 128 bits
    wire [WRITE_ID_WIDTH-1:0]  axi_wid;                   // 9 bits, old pin (not used)
    wire [BEAT_BYTES-1:0]      axi_wstrb;                 // 16 bits
    wire                       axi_bvalid;                // B shown
    wire                       axi_bready;                // B taken
    wire [1:0]                 axi_bresp;                 // BRESP
    wire [WRITE_ID_WIDTH-1:0]  axi_bid;                   // 9 bits
    // ---- AXI memory status ----
    reg                        memory_summary_request;    // high: memory prints its summary
    wire                       memory_load_done;          // MEM file read
    wire [31:0]                memory_unknown_reads;      // unknown-line read bursts
    wire [31:0]                memory_protocol_errors;    // AXI watch-dog hits
    wire [31:0]                memory_file_errors;        // MEM file problems

    assign master_id_zero = {MASTER_ID_WIDTH{1'b0}};
    assign flush_off      = 1'b0;
    assign clean_off      = 1'b0;
    assign read_enable_on = 1'b1;
    assign axi_arlen_full = {{(AXI_LEN_WIDTH-ARLEN_WIDTH){1'b0}}, axi_arlen};
    assign axi_awlen_full = {{(AXI_LEN_WIDTH-ARLEN_WIDTH){1'b0}}, axi_awlen};

    // ======================================================================
    // the device under test: cache + 4 dummy L2 banks (AXI bridges) + merge
    // ======================================================================
    dcache_v7_v14_compat #(
        .L2_MODEL          (0),                           // every line read through AXI
        .L2_LATENCY        (L2_LATENCY_CYCLES),
        .ENABLE_PF         (PF_ON),
        .PERF_PRINT_PERIOD (0)                            // no periodic print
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

    // ======================================================================
    // the main memory: AXI4 slave loaded from the MEM file
    // ======================================================================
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

    // ======================================================================
    // hit monitor: Stage 2 of the four banks (test-only hierarchical view)
    // ======================================================================
    localparam MON_BANKS  = 4;                            // 4 banks
    localparam MON_SEAT_W = 3;                            // 3 bits: S2 seat
    localparam MON_ACT_W  = 3;                            // 3 bits: S2 action code
    wire [MON_BANKS-1:0]            mon_live;             // 4 bits: S2 holds a request
    wire [MON_BANKS-1:0]            mon_cacheable;        // 4 bits
    wire [MON_BANKS-1:0]            mon_store;            // 4 bits
    wire [MON_BANKS-1:0]            mon_hit;              // 4 bits
    wire [MON_BANKS-1:0]            mon_mshr_hit;         // 4 bits
    wire [MON_BANKS-1:0]            mon_vc_hit;           // 4 bits
    wire [MON_BANKS-1:0]            mon_rsp_valid;        // 4 bits
    wire [MON_BANKS-1:0]            mon_action_valid;     // 4 bits
    wire [MON_BANKS-1:0]            mon_lsu_pf;           // 4 bits
    wire [MON_BANKS-1:0]            mon_mshr_allocate;    // 4 bits
    wire [MON_BANKS*MON_ACT_W-1:0]  mon_action_code;      // 4 x 3 bits
    wire [MON_BANKS*MON_SEAT_W-1:0] mon_seat;             // 4 x 3 bits
    genvar mon_bank_idx;                                  // generate: bank
    generate
        for (mon_bank_idx = 0; mon_bank_idx < MON_BANKS; mon_bank_idx = mon_bank_idx + 1) begin : g_mon
            assign mon_live[mon_bank_idx]          = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_live;
            assign mon_cacheable[mon_bank_idx]     = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_cacheable;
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
        end // for (mon_bank_idx)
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

    // ======================================================================
    // run-time settings (plusargs)
    // ======================================================================
    reg  [8*256-1:0] access_file_name;                    // +ACCESS_FILE (256 characters)
    integer          inflight_limit;                      // +MAX_INFLIGHT, 1..8
    integer          hang_limit;                          // +HANG_CYCLES
    integer          cycle_limit;                         // +MAX_CYCLES
    integer          progress_every;                      // +PROGRESS_EVERY (0 = never)
    reg              strict_memory;                       // +STRICT_MEM

    // ======================================================================
    // the ACCESS file reader: the next access waits in op_*
    // ======================================================================
    integer          access_fd;                           // ACCESS file handle
    integer          access_char;                         // character from $fgetc
    integer          access_scan_count;                   // fields read by $fscanf
    integer          access_line;                         // text line of the ACCESS file
    integer          access_format_errors;                // malformed lines
    reg  [7:0]       op_kind;                             // "L" or "S"
    reg  [63:0]      op_addr;                             // byte address
    reg  [63:0]      op_data;                             // store data / load value
    reg  [63:0]      op_pc;                               // instruction PC
    integer          op_size;                             // 0..3
    integer          op_cacheable;                        // 0 / 1
    integer          op_check;                            // 0 / 1
    reg              op_ready;                            // an access waits to be sent
    reg              op_search_done;                      // reader found an access or the end
    reg              trace_done;                          // end of the ACCESS file
    reg              end_marker_seen;                     // the file had an END marker store
    reg              marker_added;                        // the bench sent its own marker

    task skip_access_line;                                // rest of the text line
        begin
            access_char = $fgetc(access_fd);
            while (access_char != CHAR_NEWLINE && access_char != END_OF_FILE) begin
                access_char = $fgetc(access_fd);
            end // while
            access_line = access_line + 1;
        end
    endtask

    task read_next_op;                                    // fills op_* or sets trace_done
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
                    // white space: nothing to do
                end else if (access_char == CHAR_HASH) begin
                    skip_access_line;                     // comment line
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
                    skip_access_line;                     // trailing comment, CR, LF
                end else begin
                    access_format_errors = access_format_errors + 1;
                    $display("ERROR ACCESS FILE: line %0d starts with character %0d, not L, S or #: line skipped",
                             access_line + 1, access_char);
                    skip_access_line;
                end
            end // while (!op_search_done)
        end
    endtask

    // ======================================================================
    // requests in flight, one per idx
    // ======================================================================
    reg              out_valid  [0:IDX_COUNT-1];          // 8 x 1: idx is waiting
    reg              out_store  [0:IDX_COUNT-1];          // 8 x 1: it is a store
    reg  [1:0]       out_size   [0:IDX_COUNT-1];          // 8 x 2 bits: size code
    reg  [63:0]      out_addr   [0:IDX_COUNT-1];          // 8 x 64 bits: address
    reg  [63:0]      out_pc     [0:IDX_COUNT-1];          // 8 x 64 bits: PC
    reg  [63:0]      out_expect [0:IDX_COUNT-1];          // 8 x 64 bits: expected load value
    reg              out_check  [0:IDX_COUNT-1];          // 8 x 1: check the load value
    integer          out_number [0:IDX_COUNT-1];          // 8: access number in the file
    integer          in_flight;                           // requests waiting
    integer          sent;                                // requests sent
    integer          sent_loads;                          // loads sent
    integer          sent_stores;                         // stores sent
    integer          sent_noncacheable;                   // NC requests sent
    integer          answered;                            // answers taken
    integer          loads_checked;                       // load values compared
    integer          data_mismatches;                     // load values wrong
    integer          other_errors;                        // extra / wrong-kind answers
    integer          cycle;                               // cycles after reset
    integer          first_send_cycle;                    // cycle of the first request
    integer          last_answer_cycle;                   // cycle of the last answer
    integer          slot_idx;                            // loop: idx slot
    integer          next_idx;                            // round-robin start of the idx search
    reg              free_found;                          // a free idx exists
    reg  [IDX_WIDTH-1:0] free_idx;                        // 3 bits: the free idx
    integer          end_phase;                           // 0 run, 1 summary asked, 2+ print
    reg              test_failed;                         // final verdict
    reg  [63:0]      value_mask;                          // bytes of the answer compared

    function [63:0] size_mask;                            // low bytes of an access size
        input [1:0] size_code;                            // 0..3
        begin
            size_mask = (size_code == SIZE_DOUBLE) ? 64'hFFFF_FFFF_FFFF_FFFF
                                                   : ((64'd1 << (8 << size_code)) - 64'd1);
        end
    endfunction

    // ======================================================================
    // start: settings, files, reset
    // ======================================================================
    initial begin : start_proc
        rst <= 1'b1;                                    // non-blocking: the clocked
        valid_cpu <= 1'b0; cachable <= 1'b1;             // blocks write these with <= too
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
        end // if (access_fd == 0)
        read_next_op;
        repeat (RESET_CYCLES) @(posedge clk);
        if (memory_file_errors != 32'd0) begin
            $display("TEST FAILED: the MEM file could not be read (%0d errors, see above)", memory_file_errors);
            $finish;
        end // if (memory_file_errors)
        rst <= 1'b0;
    end // initial start_proc

    // ======================================================================
    // the CPU side: answers, next request, end / hang / limit
    // ======================================================================
    always @(posedge clk) begin : cpu_proc
        if (!rst) begin
            cycle = cycle + 1;

            // ---- answers: check each one against the request of its idx ----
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
                        end // if (mismatch)
                    end // else if (checked load)
                    out_valid[answer_idx] = 1'b0;
                    in_flight = in_flight - 1;
                end
            end // if (answer_valid)

            // ---- the END marker of the hit monitor, after the last answer ----
            if (trace_done && !op_ready && in_flight == 0 && !end_marker_seen && !marker_added) begin
                op_kind      = "S";
                op_addr      = MON_MARK;
                op_size      = 3;
                op_data      = 64'd3;
                op_pc        = 64'd0;
                op_cacheable = 0;                    // NC: no line read of an unknown
                op_check     = 0;                    // line (STRICT_MEM stays clean);
                op_ready     = 1'b1;                 // the monitor does not look at
                marker_added = 1'b1;                 // cacheable for the marker
            end // if (marker needed)

            // ---- send the next access (program order) ----
            valid_cpu <= 1'b0;
            free_found = 1'b0;
            free_idx   = {IDX_WIDTH{1'b0}};
            for (slot_idx = 0; slot_idx < IDX_COUNT; slot_idx = slot_idx + 1) begin
                if (!free_found && !out_valid[(next_idx + slot_idx) % IDX_COUNT]) begin
                    free_found = 1'b1;
                    free_idx   = (next_idx + slot_idx) % IDX_COUNT;
                end // if (free)
            end // for (slot_idx)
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
                if (marker_added) op_ready = 1'b0;        // the marker was the last one
                else read_next_op;
            end // if (send)

            // ---- end: everything answered and quiet -> summaries, verdict ----
            if (end_phase == 0 && trace_done && !op_ready && in_flight == 0 && (end_marker_seen || marker_added)
                && cycle > last_answer_cycle + DRAIN_CYCLES) begin
                memory_summary_request <= 1'b1;           // the AXI memory prints next edge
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
            end // else if (end_phase == 2)

            // ---- hang and cycle limit ----
            if (in_flight > 0 && cycle > last_answer_cycle + hang_limit) begin
                $display("ERROR HANG: no answer for %0d cycles at cycle %0d; %0d requests waiting:", hang_limit, cycle, in_flight);
                for (slot_idx = 0; slot_idx < IDX_COUNT; slot_idx = slot_idx + 1) begin
                    if (out_valid[slot_idx])
                        $display("  idx %0d access #%0d %s addr 0x%0h size %0d pc 0x%0h", slot_idx, out_number[slot_idx],
                                 out_store[slot_idx] ? "STORE" : "LOAD", out_addr[slot_idx], out_size[slot_idx], out_pc[slot_idx]);
                end // for (slot_idx)
                $display("summary: %0d accesses sent, %0d answers, %0d loads checked, %0d data mismatches",
                         sent, answered, loads_checked, data_mismatches);
                $display("TEST FAILED: hang (%0d errors before it)", data_mismatches + other_errors);
                $finish;
            end // if (hang)
            if (cycle >= cycle_limit) begin
                $display("TEST FAILED: cycle limit %0d reached (%0d sent, %0d answered)", cycle_limit, sent, answered);
                $finish;
            end // if (cycle limit)
        end // if (!rst)
    end // always cpu_proc

endmodule // tb_trace_axi

`default_nettype wire
