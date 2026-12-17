// ============================================================================
// tb_hpdcache_trace.sv - HPDcache (cv-hpdcache 963b0870) driven by the trace_tb ACCESS + MEM files
// ============================================================================
// IN SIMPLE WORDS
//   The same two text files as our generic testbench (../../../trace_tb/):
//     ACCESS file (+ACCESS_FILE=, default access.txt): loads and stores in
//       program order, <L|S> <addr hex> <size 0..3> <data hex> <pc hex> <cacheable> <check>
//     MEM file (+MEM_FILE=, default mem.txt): <line address hex> <64-byte line hex, byte 63 first>
//   This bench plays the CPU on ONE HPDcache requester port (port 0): it sends
//   the accesses in order, up to MAX_INFLIGHT at once (one tid each), holds
//   valid until HPDcache says ready, and checks every load value. HPDcache's
//   memory side goes through HPDcache's own AXI adapters
//   (hpdcache_mem_to_axi_read / _write, src/rtl/src/utils) to the SAME AXI
//   memory model as our cache (trace_tb/tb/axi_mem_slave_file.v, unchanged).
//   With PF_ON = 1 HPDcache's prefetch engines (hwpf_stride x PF_ENGINES +
//   hwpf_stride_arb, upstream, unchanged; NOT hwpf_stride_wrapper, see the
//   prefetcher section below) sit on port 1. The bench arms them (HPDcache
//   has no automatic training: in CVA6 software writes its CSRs), see
//   "PREFETCHER" below. HPDcache core arbiter (hpdcache_fxarb) gives a NEW
//   grant to port 0 first, but a grant already held by port 1 (ready = 0)
//   is kept until taken, so a prefetch can delay a trace request a little.
//
// REQUEST FIELDS SET (HPDcache core request interface, docs/source/interface.rst)
//   phys_indexed = 1   full address and PMA in the first cycle; so the
//                      second-cycle inputs core_req_abort_i / core_req_tag_i /
//                      core_req_pma_i are ignored by HPDcache (st1_req_abort =
//                      abort & ~phys_indexed) and are tied to 0
//   addr_offset / addr_tag = low / high part of the (size-aligned) address
//   op           = HPDCACHE_REQ_LOAD (0) or HPDCACHE_REQ_STORE (1)
//   size         = log2(bytes), the size code of the ACCESS file (or larger,
//                  see MISALIGNED); HPDcache needs addr aligned to 2**size
//   wdata / be   = store data and byte enables on the byte lanes of the
//                  address inside the 64-bit word (data << 8*addr[2:0])
//   sid          = 0 (port number), tid = slot 0..MAX_INFLIGHT-1
//   need_rsp     = 1 for loads AND stores: the store acknowledge frees the slot
//   pma          = {uncacheable = !cacheable, io = 0, wr_policy_hint = WB}
//   The response has rdata, sid, tid, error, aborted and no ready (the bench
//   takes one every cycle). There is no load / store bit in the response, so
//   the "wrong kind" check of tb_trace_axi is not possible here; error = 1 or
//   aborted = 1 or a wrong sid count as answer errors.
//
// MISALIGNED: an access not aligned to its size is sent with the smallest
//   larger size whose aligned block (<= 8 bytes) holds it; a store enables only
//   its own bytes, a load takes only its own bytes. If no such block exists
//   (it crosses an 8-byte word) the run fails with ERROR UNSUPPORTED.
//
// COUNTS (hpdcache_counts.txt, key=value, read by run.sh)
//   HPDcache events (src/rtl/src/hpdcache_ctrl_pe.sv), counted per cycle:
//     evt_read_req    one per cacheable load (hit, or MSHR allocation), PLUS one
//                     per write-allocate store miss (it also allocates an MSHR)
//     evt_read_miss   one per MSHR allocation that is not a prefetch: load
//                     misses AND store misses (so load misses = read_miss - write_miss)
//     evt_write_miss  one per store miss; evt_write_req one per store
//     evt_prefetch    prefetch requests (hit or miss), evt_on_hold requests put
//                     in the replay table (any reason), evt_uncached, evt_stall
//   Facts seen on the AXI wires (cross-check):
//     axi_line_reads  AR of 64 bytes (len 3, size 4) = lines fetched
//     axi_line_writes AW of 64 bytes = dirty-line write-backs
//     axi_single_*    other AR / AW (non-cacheable accesses)
//
// PREFETCHER (PF_ON = 1): PF_ENGINES hwpf_stride engines. The bench arms them,
//   playing the software of CVA6: on an accepted cacheable access to line L
//   whose line L-1 is among the last 8 lines touched (an ascending stream), if
//   no engine already waits on a line in [L, L+PF_LINES], an engine is armed
//   with base = L+1, nlines = PF_LINES, nblocks = 0, stride = PF_LINES-1,
//   rearm = 1, cycle = 0, throttle 0. It waits until the program touches
//   L+1, then fetches L+2 .. L+1+PF_LINES and moves its base to L+1+PF_LINES
//   (and so on while the stream goes on). With no free engine, the next engine
//   in turn is disarmed first (enable = 0) and armed when it is free again.
//   Snoop match of an engine = port 0 handshake this cycle (valid & ready,
//   phys_indexed) AND the line number of that request == the engine's base
//   line (snoop_nline_o). Prefetch requests: sid = 1, tid = engine number
//   (hwpf_stride_arb sends each answer back to the engine of that tid).
//
// STAGE / CYCLE   : testbench only. Request: valid + payload held until a
//                   posedge sees ready = 1 (ready is combinational on valid).
// SIMULATION ONLY : file I/O, $display. Verilator 5 (--binary --timing).
// ============================================================================
`include "hpdcache_typedef.svh"

// ---- HPDcache configuration: run.sh passes every CONF_HPDCACHE_* of config/hpdcache_trace.conf ----
`ifndef CONF_HPDCACHE_PA_WIDTH
`define CONF_HPDCACHE_PA_WIDTH 56
`endif
`ifndef CONF_HPDCACHE_WORD_WIDTH
`define CONF_HPDCACHE_WORD_WIDTH 64
`endif
`ifndef CONF_HPDCACHE_SETS
`define CONF_HPDCACHE_SETS 256
`endif
`ifndef CONF_HPDCACHE_WAYS
`define CONF_HPDCACHE_WAYS 4
`endif
`ifndef CONF_HPDCACHE_CL_WORDS
`define CONF_HPDCACHE_CL_WORDS 8
`endif
`ifndef CONF_HPDCACHE_REQ_WORDS
`define CONF_HPDCACHE_REQ_WORDS 1
`endif
`ifndef CONF_HPDCACHE_REQ_TRANS_ID_WIDTH
`define CONF_HPDCACHE_REQ_TRANS_ID_WIDTH 6
`endif
`ifndef CONF_HPDCACHE_REQ_SRC_ID_WIDTH
`define CONF_HPDCACHE_REQ_SRC_ID_WIDTH 1
`endif
`ifndef CONF_HPDCACHE_VICTIM_SEL
`define CONF_HPDCACHE_VICTIM_SEL HPDCACHE_VICTIM_PLRU
`endif
`ifndef CONF_HPDCACHE_DATA_WAYS_PER_RAM_WORD
`define CONF_HPDCACHE_DATA_WAYS_PER_RAM_WORD 2
`endif
`ifndef CONF_HPDCACHE_DATA_SETS_PER_RAM
`define CONF_HPDCACHE_DATA_SETS_PER_RAM 256
`endif
`ifndef CONF_HPDCACHE_ACCESS_WORDS
`define CONF_HPDCACHE_ACCESS_WORDS 2
`endif
`ifndef CONF_HPDCACHE_MSHR_SETS
`define CONF_HPDCACHE_MSHR_SETS 1
`endif
`ifndef CONF_HPDCACHE_MSHR_WAYS
`define CONF_HPDCACHE_MSHR_WAYS 8
`endif
`ifndef CONF_HPDCACHE_MSHR_WAYS_PER_RAM_WORD
`define CONF_HPDCACHE_MSHR_WAYS_PER_RAM_WORD 8
`endif
`ifndef CONF_HPDCACHE_MSHR_SETS_PER_RAM
`define CONF_HPDCACHE_MSHR_SETS_PER_RAM 1
`endif
`ifndef CONF_HPDCACHE_MSHR_RAM_WBYTEENABLE
`define CONF_HPDCACHE_MSHR_RAM_WBYTEENABLE 1
`endif
`ifndef CONF_HPDCACHE_MSHR_USE_REGBANK
`define CONF_HPDCACHE_MSHR_USE_REGBANK 1
`endif
`ifndef CONF_HPDCACHE_CBUF_ENTRIES
`define CONF_HPDCACHE_CBUF_ENTRIES 4
`endif
`ifndef CONF_HPDCACHE_REFILL_CORE_RSP_FEEDTHROUGH
`define CONF_HPDCACHE_REFILL_CORE_RSP_FEEDTHROUGH 1
`endif
`ifndef CONF_HPDCACHE_REFILL_FIFO_DEPTH
`define CONF_HPDCACHE_REFILL_FIFO_DEPTH 8
`endif
`ifndef CONF_HPDCACHE_WBUF_DIR_ENTRIES
`define CONF_HPDCACHE_WBUF_DIR_ENTRIES 8
`endif
`ifndef CONF_HPDCACHE_WBUF_DATA_ENTRIES
`define CONF_HPDCACHE_WBUF_DATA_ENTRIES 8
`endif
`ifndef CONF_HPDCACHE_WBUF_WORDS
`define CONF_HPDCACHE_WBUF_WORDS 1
`endif
`ifndef CONF_HPDCACHE_WBUF_TIMECNT_WIDTH
`define CONF_HPDCACHE_WBUF_TIMECNT_WIDTH 3
`endif
`ifndef CONF_HPDCACHE_RTAB_ENTRIES
`define CONF_HPDCACHE_RTAB_ENTRIES 4
`endif
`ifndef CONF_HPDCACHE_FLUSH_ENTRIES
`define CONF_HPDCACHE_FLUSH_ENTRIES 4
`endif
`ifndef CONF_HPDCACHE_FLUSH_FIFO_DEPTH
`define CONF_HPDCACHE_FLUSH_FIFO_DEPTH 2
`endif
`ifndef CONF_HPDCACHE_MEM_ADDR_WIDTH
`define CONF_HPDCACHE_MEM_ADDR_WIDTH 64
`endif
`ifndef CONF_HPDCACHE_MEM_ID_WIDTH
`define CONF_HPDCACHE_MEM_ID_WIDTH 6
`endif
`ifndef CONF_HPDCACHE_MEM_DATA_WIDTH
`define CONF_HPDCACHE_MEM_DATA_WIDTH 128
`endif
`ifndef CONF_HPDCACHE_WT_ENABLE
`define CONF_HPDCACHE_WT_ENABLE 0
`endif
`ifndef CONF_HPDCACHE_WB_ENABLE
`define CONF_HPDCACHE_WB_ENABLE 1
`endif
`ifndef CONF_HPDCACHE_LOW_LATENCY
`define CONF_HPDCACHE_LOW_LATENCY 1
`endif
`ifndef CONF_HPDCACHE_ECC_ENABLE
`define CONF_HPDCACHE_ECC_ENABLE 0
`endif
`ifndef CONF_HPDCACHE_ECC_SCRUBBER_ENABLE
`define CONF_HPDCACHE_ECC_SCRUBBER_ENABLE 0
`endif
// ---- testbench options ----
`ifndef PF_ON
`define PF_ON 0
`endif
`ifndef PF_ENGINES
`define PF_ENGINES 4
`endif
`ifndef PF_LINES
`define PF_LINES 4
`endif
`ifndef MEM_LINES
`define MEM_LINES 65536
`endif

module tb_hpdcache_trace;
    import hpdcache_pkg::*;

    // ======================================================================
    // parameters (value at the default configuration)
    // ======================================================================
    localparam int PF_ON          = `PF_ON;               // 0: no prefetcher, 1: hwpf_stride on port 1
    localparam int PF_ENGINES     = `PF_ENGINES;          // 4 hwpf_stride engines
    localparam int PF_LINES       = `PF_LINES;            // 4 lines per trigger
    localparam int NREQUESTERS    = PF_ON ? 2 : 1;        // 1 port (trace) or 2 (trace + prefetcher)
    localparam int MEM_LINE_SLOTS = `MEM_LINES;           // 65536 AXI memory table slots
    localparam int LINE_BYTES     = 64;                   // 64 bytes: cache line = memory line
    localparam int RESET_CYCLES   = 20;                   // reset length
    localparam int DRAIN_CYCLES   = 200;                  // quiet cycles before the summary
    localparam int RECENT_LINES   = 8;                    // stream detector: last 8 lines touched
    localparam int CHAR_NEWLINE   = 10;
    localparam int CHAR_RETURN    = 13;
    localparam int CHAR_SPACE     = 32;
    localparam int CHAR_TAB       = 9;
    localparam int CHAR_HASH      = 35;
    localparam int END_OF_FILE    = -1;

    // ---- HPDcache user configuration: same construction as src/rtl/tb/hpdcache_wrapper.sv ----
    localparam hpdcache_user_cfg_t UserCfg = '{
        nRequesters: NREQUESTERS,
        paWidth: `CONF_HPDCACHE_PA_WIDTH,
        wordWidth: `CONF_HPDCACHE_WORD_WIDTH,
        sets: `CONF_HPDCACHE_SETS,
        ways: `CONF_HPDCACHE_WAYS,
        clWords: `CONF_HPDCACHE_CL_WORDS,
        reqWords: `CONF_HPDCACHE_REQ_WORDS,
        reqTransIdWidth: `CONF_HPDCACHE_REQ_TRANS_ID_WIDTH,
        reqSrcIdWidth: `CONF_HPDCACHE_REQ_SRC_ID_WIDTH,
        victimSel: `CONF_HPDCACHE_VICTIM_SEL,
        dataWaysPerRamWord: `CONF_HPDCACHE_DATA_WAYS_PER_RAM_WORD,
        dataSetsPerRam: `CONF_HPDCACHE_DATA_SETS_PER_RAM,
        accessWords: `CONF_HPDCACHE_ACCESS_WORDS,
        mshrSets: `CONF_HPDCACHE_MSHR_SETS,
        mshrWays: `CONF_HPDCACHE_MSHR_WAYS,
        mshrWaysPerRamWord: `CONF_HPDCACHE_MSHR_WAYS_PER_RAM_WORD,
        mshrSetsPerRam: `CONF_HPDCACHE_MSHR_SETS_PER_RAM,
        mshrRamByteEnable: `CONF_HPDCACHE_MSHR_RAM_WBYTEENABLE,
        mshrUseRegbank: `CONF_HPDCACHE_MSHR_USE_REGBANK,
        cbufEntries: `CONF_HPDCACHE_CBUF_ENTRIES,
        refillCoreRspFeedthrough: `CONF_HPDCACHE_REFILL_CORE_RSP_FEEDTHROUGH,
        refillFifoDepth: `CONF_HPDCACHE_REFILL_FIFO_DEPTH,
        wbufDirEntries: `CONF_HPDCACHE_WBUF_DIR_ENTRIES,
        wbufDataEntries: `CONF_HPDCACHE_WBUF_DATA_ENTRIES,
        wbufWords: `CONF_HPDCACHE_WBUF_WORDS,
        wbufTimecntWidth: `CONF_HPDCACHE_WBUF_TIMECNT_WIDTH,
        rtabEntries: `CONF_HPDCACHE_RTAB_ENTRIES,
        flushEntries: `CONF_HPDCACHE_FLUSH_ENTRIES,
        flushFifoDepth: `CONF_HPDCACHE_FLUSH_FIFO_DEPTH,
        memAddrWidth: `CONF_HPDCACHE_MEM_ADDR_WIDTH,
        memIdWidth: `CONF_HPDCACHE_MEM_ID_WIDTH,
        memDataWidth: `CONF_HPDCACHE_MEM_DATA_WIDTH,
        wtEn: `CONF_HPDCACHE_WT_ENABLE,
        wbEn: `CONF_HPDCACHE_WB_ENABLE,
        lowLatency: `CONF_HPDCACHE_LOW_LATENCY,
        eccEn: `CONF_HPDCACHE_ECC_ENABLE,
        eccScrubberEn: `CONF_HPDCACHE_ECC_SCRUBBER_ENABLE
    };
    localparam hpdcache_cfg_t Cfg = hpdcacheBuildConfig(UserCfg);

    localparam int PA_WIDTH      = Cfg.u.paWidth;         // 56 bits
    localparam int OFFSET_WIDTH  = Cfg.reqOffsetWidth;    // 14 bits = set (8) + line offset (6)
    localparam int TAG_WIDTH     = Cfg.tagWidth;          // 42 bits
    localparam int TID_WIDTH     = Cfg.u.reqTransIdWidth; // 6 bits
    localparam int SLOT_COUNT    = (1 << TID_WIDTH);      // 64 tids
    localparam int MEM_ID_WIDTH  = Cfg.u.memIdWidth;      // 6 bits
    localparam int MEM_DATA_WIDTH = Cfg.u.memDataWidth;   // 128 bits

    // ---- HPDcache types (macros of src/rtl/include/hpdcache_typedef.svh, as CVA6 uses them) ----
    `HPDCACHE_TYPEDEF_MEM_ATTR_T(hpdcache_mem_addr_t, hpdcache_mem_id_t, hpdcache_mem_data_t, hpdcache_mem_be_t, Cfg);
    `HPDCACHE_TYPEDEF_MEM_REQ_T(hpdcache_mem_req_t, hpdcache_mem_addr_t, hpdcache_mem_id_t);
    `HPDCACHE_TYPEDEF_MEM_RESP_R_T(hpdcache_mem_resp_r_t, hpdcache_mem_id_t, hpdcache_mem_data_t);
    `HPDCACHE_TYPEDEF_MEM_REQ_W_T(hpdcache_mem_req_w_t, hpdcache_mem_data_t, hpdcache_mem_be_t);
    `HPDCACHE_TYPEDEF_MEM_RESP_W_T(hpdcache_mem_resp_w_t, hpdcache_mem_id_t);
    `HPDCACHE_TYPEDEF_REQ_ATTR_T(hpdcache_req_offset_t, hpdcache_data_word_t, hpdcache_data_be_t,
                                 hpdcache_req_data_t, hpdcache_req_be_t, hpdcache_req_sid_t,
                                 hpdcache_req_tid_t, hpdcache_tag_t, Cfg);
    `HPDCACHE_TYPEDEF_REQ_T(hpdcache_req_t, hpdcache_req_offset_t, hpdcache_req_data_t,
                            hpdcache_req_be_t, hpdcache_req_sid_t, hpdcache_req_tid_t, hpdcache_tag_t);
    `HPDCACHE_TYPEDEF_RSP_T(hpdcache_rsp_t, hpdcache_req_data_t, hpdcache_req_sid_t, hpdcache_req_tid_t);
    typedef logic [Cfg.u.wbufTimecntWidth-1:0] wbuf_timecnt_t;   // 3 bits
    typedef logic [Cfg.nlineWidth-1:0]         hpdcache_nline_t; // 50 bits

    // ---- AXI channel structs for HPDcache's AXI adapters (field names as pulp-platform/axi) ----
    typedef struct packed {
        logic [MEM_ID_WIDTH-1:0] id;  logic [63:0] addr;  axi_pkg::len_t len;  axi_pkg::size_t size;
        axi_pkg::burst_t burst;  logic lock;  axi_pkg::cache_t cache;  axi_pkg::prot_t prot;
        axi_pkg::qos_t qos;  axi_pkg::region_t region;  logic [0:0] user;
    } axi_ar_chan_t;
    typedef struct packed {
        logic [MEM_ID_WIDTH-1:0] id;  logic [63:0] addr;  axi_pkg::len_t len;  axi_pkg::size_t size;
        axi_pkg::burst_t burst;  logic lock;  axi_pkg::cache_t cache;  axi_pkg::prot_t prot;
        axi_pkg::qos_t qos;  axi_pkg::region_t region;  axi_pkg::atop_t atop;  logic [0:0] user;
    } axi_aw_chan_t;
    typedef struct packed {
        logic [MEM_DATA_WIDTH-1:0] data;  logic [MEM_DATA_WIDTH/8-1:0] strb;  logic last;  logic [0:0] user;
    } axi_w_chan_t;
    typedef struct packed {
        logic [MEM_ID_WIDTH-1:0] id;  logic [MEM_DATA_WIDTH-1:0] data;  axi_pkg::resp_t resp;  logic last;
        logic [0:0] user;
    } axi_r_chan_t;
    typedef struct packed {
        logic [MEM_ID_WIDTH-1:0] id;  axi_pkg::resp_t resp;  logic [0:0] user;
    } axi_b_chan_t;

    // ======================================================================
    // clock and reset
    // ======================================================================
    logic clk;                                            // 10 time-unit period
    logic rst;                                            // synchronous, high (AXI memory)
    logic rst_n;                                          // HPDcache reset (asynchronous, low)
    assign rst_n = ~rst;
    initial begin : clock_proc
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // ======================================================================
    // HPDcache requester ports
    // ======================================================================
    logic            core_req_valid [NREQUESTERS];        // request offered
    logic            core_req_ready [NREQUESTERS];        // request taken (combinational on valid)
    hpdcache_req_t   core_req       [NREQUESTERS];        // request payload
    logic            core_req_abort [NREQUESTERS];        // 2nd cycle abort (unused: phys_indexed)
    hpdcache_tag_t   core_req_tag   [NREQUESTERS];        // 2nd cycle tag (unused: phys_indexed)
    hpdcache_pma_t   core_req_pma   [NREQUESTERS];        // 2nd cycle PMA (unused: phys_indexed)
    logic            core_rsp_valid [NREQUESTERS];        // answer this cycle (no ready)
    hpdcache_rsp_t   core_rsp       [NREQUESTERS];        // answer payload

    logic            trace_req_valid;                     // port 0 valid, held until ready
    hpdcache_req_t   trace_req;                           // port 0 payload
    assign core_req_valid[0] = trace_req_valid;
    assign core_req[0]       = trace_req;
    assign core_req_abort[0] = 1'b0;
    assign core_req_tag[0]   = '0;
    assign core_req_pma[0]   = '0;

    // ---- memory interface of HPDcache ----
    logic                 mem_req_read_ready, mem_req_read_valid;
    hpdcache_mem_req_t    mem_req_read;
    logic                 mem_resp_read_ready, mem_resp_read_valid;
    hpdcache_mem_resp_r_t mem_resp_read;
    logic                 mem_req_write_ready, mem_req_write_valid;
    hpdcache_mem_req_t    mem_req_write;
    logic                 mem_req_write_data_ready, mem_req_write_data_valid;
    hpdcache_mem_req_w_t  mem_req_write_data;
    logic                 mem_resp_write_ready, mem_resp_write_valid;
    hpdcache_mem_resp_w_t mem_resp_write;

    // ---- events ----
    logic evt_cache_write_miss, evt_cache_read_miss, evt_cache_dir_unc_err, evt_cache_dir_cor_err;
    logic evt_cache_dat_unc_err, evt_cache_dat_cor_err, evt_scrub_complete, evt_uncached_req;
    logic evt_cmo_req, evt_write_req, evt_read_req, evt_prefetch_req, evt_req_on_hold;
    logic evt_rtab_rollback, evt_stall_refill, evt_stall;
    logic wbuf_empty;

    // ======================================================================
    // the DUT: HPDcache top (src/rtl/src/hpdcache.sv), unchanged
    // ======================================================================
    hpdcache #(
        .HPDcacheCfg           (Cfg),
        .wbuf_timecnt_t        (wbuf_timecnt_t),
        .hpdcache_tag_t        (hpdcache_tag_t),
        .hpdcache_data_word_t  (hpdcache_data_word_t),
        .hpdcache_data_be_t    (hpdcache_data_be_t),
        .hpdcache_req_offset_t (hpdcache_req_offset_t),
        .hpdcache_req_data_t   (hpdcache_req_data_t),
        .hpdcache_req_be_t     (hpdcache_req_be_t),
        .hpdcache_req_sid_t    (hpdcache_req_sid_t),
        .hpdcache_req_tid_t    (hpdcache_req_tid_t),
        .hpdcache_req_t        (hpdcache_req_t),
        .hpdcache_rsp_t        (hpdcache_rsp_t),
        .hpdcache_mem_addr_t   (hpdcache_mem_addr_t),
        .hpdcache_mem_id_t     (hpdcache_mem_id_t),
        .hpdcache_mem_data_t   (hpdcache_mem_data_t),
        .hpdcache_mem_be_t     (hpdcache_mem_be_t),
        .hpdcache_mem_req_t    (hpdcache_mem_req_t),
        .hpdcache_mem_req_w_t  (hpdcache_mem_req_w_t),
        .hpdcache_mem_resp_r_t (hpdcache_mem_resp_r_t),
        .hpdcache_mem_resp_w_t (hpdcache_mem_resp_w_t)
    ) u_hpdcache (
        .clk_i                              (clk),
        .rst_ni                             (rst_n),
        .wbuf_flush_i                       (1'b0),
        .core_req_valid_i                   (core_req_valid),
        .core_req_ready_o                   (core_req_ready),
        .core_req_i                         (core_req),
        .core_req_abort_i                   (core_req_abort),
        .core_req_tag_i                     (core_req_tag),
        .core_req_pma_i                     (core_req_pma),
        .core_rsp_valid_o                   (core_rsp_valid),
        .core_rsp_o                         (core_rsp),
        .mem_req_read_ready_i               (mem_req_read_ready),
        .mem_req_read_valid_o               (mem_req_read_valid),
        .mem_req_read_o                     (mem_req_read),
        .mem_resp_read_ready_o              (mem_resp_read_ready),
        .mem_resp_read_valid_i              (mem_resp_read_valid),
        .mem_resp_read_i                    (mem_resp_read),
        .mem_resp_read_inval_i              (1'b0),       // no coherence invalidations
        .mem_resp_read_inval_nline_i        ('0),
        .mem_req_write_ready_i              (mem_req_write_ready),
        .mem_req_write_valid_o              (mem_req_write_valid),
        .mem_req_write_o                    (mem_req_write),
        .mem_req_write_data_ready_i         (mem_req_write_data_ready),
        .mem_req_write_data_valid_o         (mem_req_write_data_valid),
        .mem_req_write_data_o               (mem_req_write_data),
        .mem_resp_write_ready_o             (mem_resp_write_ready),
        .mem_resp_write_valid_i             (mem_resp_write_valid),
        .mem_resp_write_i                   (mem_resp_write),
        .evt_cache_write_miss_o             (evt_cache_write_miss),
        .evt_cache_read_miss_o              (evt_cache_read_miss),
        .evt_cache_dir_unc_err_o            (evt_cache_dir_unc_err),
        .evt_cache_dir_cor_err_o            (evt_cache_dir_cor_err),
        .evt_cache_dat_unc_err_o            (evt_cache_dat_unc_err),
        .evt_cache_dat_cor_err_o            (evt_cache_dat_cor_err),
        .evt_scrub_complete_o               (evt_scrub_complete),
        .evt_uncached_req_o                 (evt_uncached_req),
        .evt_cmo_req_o                      (evt_cmo_req),
        .evt_write_req_o                    (evt_write_req),
        .evt_read_req_o                     (evt_read_req),
        .evt_prefetch_req_o                 (evt_prefetch_req),
        .evt_req_on_hold_o                  (evt_req_on_hold),
        .evt_rtab_rollback_o                (evt_rtab_rollback),
        .evt_stall_refill_o                 (evt_stall_refill),
        .evt_stall_o                        (evt_stall),
        .wbuf_empty_o                       (wbuf_empty),
        .cfg_enable_i                       (1'b1),       // cache on
        .cfg_wbuf_threshold_i               (wbuf_timecnt_t'(1)),  // write buffer not built (WT off)
        .cfg_wbuf_reset_timecnt_on_write_i  (1'b1),
        .cfg_wbuf_sequential_waw_i          (1'b0),
        .cfg_wbuf_inhibit_write_coalescing_i(1'b0),
        .cfg_prefetch_updt_plru_i           (1'b0),       // a prefetch hit does not touch PLRU (upstream tb default)
        .cfg_error_on_cacheable_amo_i       (1'b0),
        .cfg_rtab_single_entry_i            (1'b0),
        .cfg_default_wb_i                   (1'b1),       // write-back by default
        .cfg_scrub_enable_i                 (1'b0),
        .cfg_scrub_period_i                 (6'd0),
        .cfg_scrub_restart_i                (1'b0)
    );

    // ======================================================================
    // HPDcache memory interface -> AXI4 (HPDcache's own adapters, unchanged)
    // ======================================================================
    logic          axi_ar_valid, axi_ar_ready;  axi_ar_chan_t axi_ar;
    logic          axi_r_valid,  axi_r_ready;   axi_r_chan_t  axi_r;
    logic          axi_aw_valid, axi_aw_ready;  axi_aw_chan_t axi_aw;
    logic          axi_w_valid,  axi_w_ready;   axi_w_chan_t  axi_w;
    logic          axi_b_valid,  axi_b_ready;   axi_b_chan_t  axi_b;

    hpdcache_mem_to_axi_read #(
        .hpdcache_mem_req_t    (hpdcache_mem_req_t),
        .hpdcache_mem_resp_r_t (hpdcache_mem_resp_r_t),
        .ar_chan_t             (axi_ar_chan_t),
        .r_chan_t              (axi_r_chan_t)
    ) u_mem_to_axi_read (
        .req_ready_o    (mem_req_read_ready),
        .req_valid_i    (mem_req_read_valid),
        .req_i          (mem_req_read),
        .resp_ready_i   (mem_resp_read_ready),
        .resp_valid_o   (mem_resp_read_valid),
        .resp_o         (mem_resp_read),
        .axi_ar_valid_o (axi_ar_valid),
        .axi_ar_o       (axi_ar),
        .axi_ar_ready_i (axi_ar_ready),
        .axi_r_valid_i  (axi_r_valid),
        .axi_r_i        (axi_r),
        .axi_r_ready_o  (axi_r_ready)
    );

    hpdcache_mem_to_axi_write #(
        .hpdcache_mem_req_t    (hpdcache_mem_req_t),
        .hpdcache_mem_req_w_t  (hpdcache_mem_req_w_t),
        .hpdcache_mem_resp_w_t (hpdcache_mem_resp_w_t),
        .aw_chan_t             (axi_aw_chan_t),
        .w_chan_t              (axi_w_chan_t),
        .b_chan_t              (axi_b_chan_t)
    ) u_mem_to_axi_write (
        .req_ready_o      (mem_req_write_ready),
        .req_valid_i      (mem_req_write_valid),
        .req_i            (mem_req_write),
        .req_data_ready_o (mem_req_write_data_ready),
        .req_data_valid_i (mem_req_write_data_valid),
        .req_data_i       (mem_req_write_data),
        .resp_ready_i     (mem_resp_write_ready),
        .resp_valid_o     (mem_resp_write_valid),
        .resp_o           (mem_resp_write),
        .axi_aw_valid_o   (axi_aw_valid),
        .axi_aw_o         (axi_aw),
        .axi_aw_ready_i   (axi_aw_ready),
        .axi_w_valid_o    (axi_w_valid),
        .axi_w_o          (axi_w),
        .axi_w_ready_i    (axi_w_ready),
        .axi_b_valid_i    (axi_b_valid),
        .axi_b_i          (axi_b),
        .axi_b_ready_o    (axi_b_ready)
    );

    // ======================================================================
    // the AXI memory: trace_tb/tb/axi_mem_slave_file.v (same model as our cache)
    // ======================================================================
    logic [MEM_ID_WIDTH-1:0]   memory_rid, memory_bid;
    logic [MEM_DATA_WIDTH-1:0] memory_rdata;
    logic [1:0]                memory_rresp, memory_bresp;
    logic                      memory_rlast;
    logic                      memory_summary_request;
    logic                      memory_load_done;
    logic [31:0]               memory_unknown_reads, memory_protocol_errors, memory_file_errors;
    assign axi_r = '{id: memory_rid, data: memory_rdata, resp: memory_rresp, last: memory_rlast, user: '0};
    assign axi_b = '{id: memory_bid, resp: memory_bresp, user: '0};

    axi_mem_slave_file #(
        .ADDR_WIDTH            (64),
        .DATA_WIDTH            (MEM_DATA_WIDTH),
        .READ_ID_WIDTH         (MEM_ID_WIDTH),
        .WRITE_ID_WIDTH        (MEM_ID_WIDTH),
        .LINE_BYTES            (LINE_BYTES),
        .MEM_LINES             (MEM_LINE_SLOTS)
    ) u_axi_memory (
        .clk                  (clk),
        .rst                  (rst),
        .s_axi_arid           (axi_ar.id),
        .s_axi_araddr         (axi_ar.addr),
        .s_axi_arlen          (axi_ar.len),
        .s_axi_arsize         (axi_ar.size),
        .s_axi_arburst        (axi_ar.burst),
        .s_axi_arvalid        (axi_ar_valid),
        .s_axi_arready        (axi_ar_ready),
        .s_axi_rid            (memory_rid),
        .s_axi_rdata          (memory_rdata),
        .s_axi_rresp          (memory_rresp),
        .s_axi_rlast          (memory_rlast),
        .s_axi_rvalid         (axi_r_valid),
        .s_axi_rready         (axi_r_ready),
        .s_axi_awid           (axi_aw.id),
        .s_axi_awaddr         (axi_aw.addr),
        .s_axi_awlen          (axi_aw.len),
        .s_axi_awsize         (axi_aw.size),
        .s_axi_awburst        (axi_aw.burst),
        .s_axi_awvalid        (axi_aw_valid),
        .s_axi_awready        (axi_aw_ready),
        .s_axi_wdata          (axi_w.data),
        .s_axi_wstrb          (axi_w.strb),
        .s_axi_wlast          (axi_w.last),
        .s_axi_wvalid         (axi_w_valid),
        .s_axi_wready         (axi_w_ready),
        .s_axi_bid            (memory_bid),
        .s_axi_bresp          (memory_bresp),
        .s_axi_bvalid         (axi_b_valid),
        .s_axi_bready         (axi_b_ready),
        .summary_request      (memory_summary_request),
        .load_done            (memory_load_done),
        .unknown_read_count   (memory_unknown_reads),
        .protocol_error_count (memory_protocol_errors),
        .file_error_count     (memory_file_errors)
    );

    // ======================================================================
    // prefetcher (PF_ON = 1): PF_ENGINES x HPDcache hwpf_stride + hwpf_stride_arb on port 1, both unchanged
    // ======================================================================
    // WHY NOT hwpf_stride_wrapper (upstream, src/rtl/src/hwpf_stride/hwpf_stride_wrapper.sv, at 963b0870):
    //   1. it forces the request's addr_tag and pma to 0 (lines ~245-246) while the engine sends phys_indexed = 1,
    //      so HPDcache would prefetch line {tag 0, set}: addresses 0x0..0x3FC0, not the stream;
    //   2. its snoop compare (line 202) takes {tag, offset} = the BYTE address cut to the line-number width, so a
    //      real access would never match the engine's base line.
    //   The bench therefore does the wrapper's job itself: engines + arbiter (unchanged upstream modules), the
    //   engine's own tag kept, pma = {cacheable, WB}, sid = 1, tid = engine number (the arbiter routes answers by
    //   tid), and snoop match = "the taken port-0 request is on the engine's base line".
    logic                                    [PF_ENGINES-1:0] pf_base_set;      // write base CSR (1 cycle)
    hwpf_stride_pkg::hwpf_stride_base_t      [PF_ENGINES-1:0] pf_base_in;       // base CSR value
    hwpf_stride_pkg::hwpf_stride_base_t      [PF_ENGINES-1:0] pf_base_out;      // base CSR read back
    logic                                    [PF_ENGINES-1:0] pf_param_set;     // write param CSR
    hwpf_stride_pkg::hwpf_stride_param_t     [PF_ENGINES-1:0] pf_param_in;
    logic                                    [PF_ENGINES-1:0] pf_throttle_set;  // write throttle CSR
    hwpf_stride_pkg::hwpf_stride_throttle_t  [PF_ENGINES-1:0] pf_throttle_in;
    logic                                    [PF_ENGINES-1:0] pf_busy;          // engine busy (sending / waiting)
    hpdcache_nline_t                                          taken_line;       // line of the taken port-0 request
    logic                                                     taken_valid;      // port-0 handshake this cycle
    assign taken_line  = hpdcache_nline_t'({trace_req.addr_tag, trace_req.addr_offset} >> Cfg.clOffsetWidth);
    assign taken_valid = trace_req_valid & core_req_ready[0];

    if (PF_ON != 0) begin : gen_prefetcher
        hpdcache_nline_t [PF_ENGINES-1:0] engine_snoop_line;     // base line each engine waits for
        logic            [PF_ENGINES-1:0] engine_snoop_match;    // the taken request is on it
        logic            [PF_ENGINES-1:0] engine_req_valid, engine_req_ready, engine_rsp_valid;
        hpdcache_req_t   [PF_ENGINES-1:0] engine_req, arbiter_in_req;
        hpdcache_rsp_t   [PF_ENGINES-1:0] engine_rsp;
        hwpf_stride_pkg::hwpf_stride_param_t    [PF_ENGINES-1:0] engine_param_out;     // read back, unused
        hwpf_stride_pkg::hwpf_stride_throttle_t [PF_ENGINES-1:0] engine_throttle_out;  // read back, unused

        for (genvar engine = 0; engine < PF_ENGINES; engine++) begin : gen_engine
            assign engine_snoop_match[engine] = taken_valid && (taken_line == engine_snoop_line[engine]);
            hwpf_stride #(
                .HPDcacheCfg      (Cfg),
                .hpdcache_nline_t (hpdcache_nline_t),
                .hpdcache_tag_t   (hpdcache_tag_t),
                .hpdcache_set_t   (logic [Cfg.setWidth-1:0]),
                .hpdcache_req_t   (hpdcache_req_t),
                .hpdcache_rsp_t   (hpdcache_rsp_t)
            ) u_engine (
                .clk_i                (clk),
                .rst_ni               (rst_n),
                .csr_base_set_i       (pf_base_set[engine]),
                .csr_base_i           (pf_base_in[engine]),
                .csr_param_set_i      (pf_param_set[engine]),
                .csr_param_i          (pf_param_in[engine]),
                .csr_throttle_set_i   (pf_throttle_set[engine]),
                .csr_throttle_i       (pf_throttle_in[engine]),
                .csr_base_o           (pf_base_out[engine]),
                .csr_param_o          (engine_param_out[engine]),
                .csr_throttle_o       (engine_throttle_out[engine]),
                .busy_o               (pf_busy[engine]),
                .snoop_nline_o        (engine_snoop_line[engine]),
                .snoop_match_i        (engine_snoop_match[engine]),
                .hpdcache_req_valid_o (engine_req_valid[engine]),
                .hpdcache_req_ready_i (engine_req_ready[engine]),
                .hpdcache_req_o       (engine_req[engine]),
                .hpdcache_rsp_valid_i (engine_rsp_valid[engine]),
                .hpdcache_rsp_i       (engine_rsp[engine])
            );
        end

        // request fields the wrapper would set: ONE always_comb for all engines (one writer of arbiter_in_req)
        always_comb begin : engine_request_fields
            for (int engine = 0; engine < PF_ENGINES; engine++) begin
                arbiter_in_req[engine]                    = engine_req[engine];   // keeps addr_offset AND addr_tag
                arbiter_in_req[engine].sid                = hpdcache_req_sid_t'(NREQUESTERS - 1);  // port 1
                arbiter_in_req[engine].tid                = hpdcache_req_tid_t'(engine);  // answer routing
                arbiter_in_req[engine].pma.uncacheable    = 1'b0;
                arbiter_in_req[engine].pma.io             = 1'b0;
                arbiter_in_req[engine].pma.wr_policy_hint = HPDCACHE_WR_POLICY_WB;
            end
        end

        hwpf_stride_arb #(
            .NUM_HW_PREFETCH (PF_ENGINES),
            .hpdcache_req_t  (hpdcache_req_t),
            .hpdcache_rsp_t  (hpdcache_rsp_t)
        ) u_prefetch_arbiter (
            .clk_i                   (clk),
            .rst_ni                  (rst_n),
            .hwpf_stride_req_valid_i (engine_req_valid),
            .hwpf_stride_req_ready_o (engine_req_ready),
            .hwpf_stride_req_i       (arbiter_in_req),
            .hwpf_stride_rsp_valid_o (engine_rsp_valid),
            .hwpf_stride_rsp_o       (engine_rsp),
            .hpdcache_req_valid_o    (core_req_valid[NREQUESTERS-1]),
            .hpdcache_req_ready_i    (core_req_ready[NREQUESTERS-1]),
            .hpdcache_req_o          (core_req[NREQUESTERS-1]),
            .hpdcache_rsp_valid_i    (core_rsp_valid[NREQUESTERS-1]),
            .hpdcache_rsp_i          (core_rsp[NREQUESTERS-1])
        );
        assign core_req_abort[NREQUESTERS-1] = 1'b0;     // phys_indexed requests: 2nd-cycle inputs unused
        assign core_req_tag[NREQUESTERS-1]   = '0;
        assign core_req_pma[NREQUESTERS-1]   = '0;
    end else begin : gen_no_prefetcher
        assign pf_base_out = '0;
        assign pf_busy     = '0;
    end

    // ======================================================================
    // run-time settings (plusargs)
    // ======================================================================
    reg  [8*256-1:0] access_file_name;                    // +ACCESS_FILE
    reg  [8*256-1:0] counts_file_name;                    // +COUNTS_FILE
    integer          inflight_limit;                      // +MAX_INFLIGHT, 1..64
    integer          hang_limit;                          // +HANG_CYCLES
    integer          cycle_limit;                         // +MAX_CYCLES
    integer          progress_every;                      // +PROGRESS_EVERY
    reg              strict_memory;                       // +STRICT_MEM

    // ======================================================================
    // ACCESS file reader (same format and parser as tb_trace_axi.v)
    // ======================================================================
    integer          access_fd, access_char, access_scan_count, access_line, access_format_errors;
    reg  [7:0]       op_kind;                             // "L" or "S"
    reg  [63:0]      op_addr, op_data, op_pc;
    integer          op_size, op_cacheable, op_check;
    reg              op_ready, op_search_done, trace_done;

    task automatic skip_access_line;
        begin
            access_char = $fgetc(access_fd);
            while (access_char != CHAR_NEWLINE && access_char != END_OF_FILE) access_char = $fgetc(access_fd);
            access_line = access_line + 1;
        end
    endtask

    task automatic read_next_op;
        begin
            op_ready       = 1'b0;
            op_search_done = trace_done;
            while (!op_search_done) begin
                access_char = $fgetc(access_fd);
                if (access_char == END_OF_FILE) begin
                    trace_done = 1'b1; op_search_done = 1'b1;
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
                        trace_done = 1'b1; op_search_done = 1'b1;
                    end else begin
                        op_ready = 1'b1; op_search_done = 1'b1;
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

    // ======================================================================
    // requests in flight, one per tid
    // ======================================================================
    reg              out_valid  [SLOT_COUNT];             // tid is waiting (offered or taken)
    reg              out_store  [SLOT_COUNT];
    reg  [1:0]       out_size   [SLOT_COUNT];             // size code of the ACCESS file
    reg  [63:0]      out_addr   [SLOT_COUNT];
    reg  [63:0]      out_pc     [SLOT_COUNT];
    reg  [63:0]      out_expect [SLOT_COUNT];
    reg              out_check  [SLOT_COUNT];
    integer          out_number [SLOT_COUNT];
    integer          in_flight, sent, sent_loads, sent_stores, sent_nc_loads, sent_nc_stores, answered;
    integer          loads_checked, data_mismatches, other_errors, unsupported_accesses, widened_accesses;
    integer          cycle, first_send_cycle, last_answer_cycle, ready_wait_cycles, first_ready_cycle;
    integer          slot_idx, next_slot, end_phase;
    reg              free_found;
    integer          free_slot;
    reg              test_failed;
    reg  [63:0]      answer_value, value_mask;
    integer          answer_tid;
    integer          send_size, lane;
    reg  [63:0]      aligned_addr;
    hpdcache_req_t   next_req;
    reg  [63:0]      offered_addr;                        // address of the request on port 0
    reg              offered_cacheable;

    // ---- counters ----
    longint unsigned cnt_read_req, cnt_read_miss, cnt_write_req, cnt_write_miss, cnt_uncached, cnt_prefetch;
    longint unsigned cnt_on_hold, cnt_rollback, cnt_stall, cnt_stall_refill, cnt_cmo, cnt_ecc;
    longint unsigned axi_line_reads, axi_line_writes, axi_single_reads, axi_single_writes;
    longint unsigned pf_arms, pf_steals, pf_responses;

    // ---- prefetcher arming state (bench = software) ----
    reg  [63:0]      recent_line [RECENT_LINES];          // last lines touched (line numbers)
    reg              recent_used [RECENT_LINES];
    integer          recent_next;
    reg              pf_pending  [PF_ENGINES];            // engine disarmed, to be armed when free
    reg  [63:0]      pf_pending_base [PF_ENGINES];
    integer          pf_victim;
    integer          engine_idx;
    reg              stream_step, stream_covered, engine_found;
    integer          engine_free;
    reg  [63:0]      line_number, engine_base;
    logic [PF_ENGINES-1:0] base_set_next, param_set_next;
    hwpf_stride_pkg::hwpf_stride_base_t  [PF_ENGINES-1:0] base_value_next;
    hwpf_stride_pkg::hwpf_stride_param_t [PF_ENGINES-1:0] param_value_next;

    function automatic [63:0] size_mask(input integer size_code);
        size_mask = (size_code >= 3) ? 64'hFFFF_FFFF_FFFF_FFFF : ((64'd1 << (8 << size_code)) - 64'd1);
    endfunction

    // smallest size code >= size whose aligned block (<= 8 bytes) holds the access, else -1
    function automatic integer fitting_size(input [63:0] address, input integer size_code);
        integer size_code_try;                             // candidate size code, 3 down to size_code
        fitting_size = -1;
        for (size_code_try = 3; size_code_try >= size_code; size_code_try = size_code_try - 1)
            if ((address >> size_code_try) == ((address + (64'd1 << size_code) - 64'd1) >> size_code_try))
                fitting_size = size_code_try;            // the aligned block of this size holds every byte
    endfunction

    // ======================================================================
    // start
    // ======================================================================
    initial begin : start_proc
        rst <= 1'b1;                                    // the clocked block clears its own outputs in reset
        if (!$value$plusargs("ACCESS_FILE=%s", access_file_name)) access_file_name = "access.txt";
        if (!$value$plusargs("COUNTS_FILE=%s", counts_file_name)) counts_file_name = "hpdcache_counts.txt";
        if (!$value$plusargs("MAX_INFLIGHT=%d", inflight_limit)) inflight_limit = 8;
        if (!$value$plusargs("HANG_CYCLES=%d", hang_limit)) hang_limit = 20000;
        if (!$value$plusargs("MAX_CYCLES=%d", cycle_limit)) cycle_limit = 200000000;
        if (!$value$plusargs("PROGRESS_EVERY=%d", progress_every)) progress_every = 20000;
        strict_memory = $test$plusargs("STRICT_MEM") ? 1'b1 : 1'b0;
        if (inflight_limit < 1) inflight_limit = 1;
        if (inflight_limit > SLOT_COUNT) inflight_limit = SLOT_COUNT;
        for (slot_idx = 0; slot_idx < SLOT_COUNT; slot_idx++) out_valid[slot_idx] = 1'b0;
        for (slot_idx = 0; slot_idx < RECENT_LINES; slot_idx++) begin recent_used[slot_idx] = 1'b0; recent_line[slot_idx] = '0; end
        for (slot_idx = 0; slot_idx < PF_ENGINES; slot_idx++) begin pf_pending[slot_idx] = 1'b0; pf_pending_base[slot_idx] = '0; end
        recent_next = 0; pf_victim = 0;
        in_flight = 0; sent = 0; sent_loads = 0; sent_stores = 0; sent_nc_loads = 0; sent_nc_stores = 0; answered = 0;
        loads_checked = 0; data_mismatches = 0; other_errors = 0; unsupported_accesses = 0; widened_accesses = 0;
        cycle = 0; first_send_cycle = -1; last_answer_cycle = 0; ready_wait_cycles = 0; first_ready_cycle = -1;
        next_slot = 0; end_phase = 0; offered_addr = '0; offered_cacheable = 1'b0;
        cnt_read_req = 0; cnt_read_miss = 0; cnt_write_req = 0; cnt_write_miss = 0; cnt_uncached = 0; cnt_prefetch = 0;
        cnt_on_hold = 0; cnt_rollback = 0; cnt_stall = 0; cnt_stall_refill = 0; cnt_cmo = 0; cnt_ecc = 0;
        axi_line_reads = 0; axi_line_writes = 0; axi_single_reads = 0; axi_single_writes = 0;
        pf_arms = 0; pf_steals = 0; pf_responses = 0;
        trace_done = 1'b0; op_ready = 1'b0; access_line = 0; access_format_errors = 0;
        $display("tb_hpdcache_trace: ACCESS file %0s, %0d sets x %0d ways x %0d B, MSHR %0d x %0d, mem %0d bits, WT %0d WB %0d, PF %0d (%0d engines, %0d lines), max in flight %0d",
                 access_file_name, Cfg.u.sets, Cfg.u.ways, Cfg.clWidth / 8, Cfg.u.mshrSets, Cfg.u.mshrWays,
                 Cfg.u.memDataWidth, Cfg.u.wtEn, Cfg.u.wbEn, PF_ON, PF_ENGINES, PF_LINES, inflight_limit);
        if (Cfg.clWidth / 8 != LINE_BYTES)
            $display("WARNING: cache line is %0d bytes; the MEM file and AXI memory use %0d-byte lines", Cfg.clWidth / 8, LINE_BYTES);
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

    // ======================================================================
    // counters: HPDcache events and AXI handshakes (every cycle after reset)
    // ======================================================================
    always @(posedge clk) begin : count_proc
        if (!rst) begin
            cnt_read_req     += 64'(evt_read_req);
            cnt_read_miss    += 64'(evt_cache_read_miss);
            cnt_write_req    += 64'(evt_write_req);
            cnt_write_miss   += 64'(evt_cache_write_miss);
            cnt_uncached     += 64'(evt_uncached_req);
            cnt_prefetch     += 64'(evt_prefetch_req);
            cnt_on_hold      += 64'(evt_req_on_hold);
            cnt_rollback     += 64'(evt_rtab_rollback);
            cnt_stall        += 64'(evt_stall);
            cnt_stall_refill += 64'(evt_stall_refill);
            cnt_cmo          += 64'(evt_cmo_req);
            cnt_ecc          += 64'(evt_cache_dir_unc_err | evt_cache_dir_cor_err | evt_cache_dat_unc_err | evt_cache_dat_cor_err);
            if (axi_ar_valid && axi_ar_ready) begin
                if (((64'(axi_ar.len) + 64'd1) << axi_ar.size) == 64'(LINE_BYTES)) axi_line_reads++;
                else axi_single_reads++;
            end
            if (axi_aw_valid && axi_aw_ready) begin
                if (((64'(axi_aw.len) + 64'd1) << axi_aw.size) == 64'(LINE_BYTES)) axi_line_writes++;
                else axi_single_writes++;
            end
            if (NREQUESTERS > 1 && core_rsp_valid[NREQUESTERS-1]) pf_responses++;
        end
    end

    // ======================================================================
    // the CPU side: answers, next request, prefetcher arming, end / hang
    // ======================================================================
    always @(posedge clk) begin : cpu_proc
        integer counts_fd;
        if (!rst) begin
            cycle = cycle + 1;
            if (first_ready_cycle < 0 && trace_req_valid && core_req_ready[0]) first_ready_cycle = cycle;

            // ---- 1. answer of port 0 ----
            if (core_rsp_valid[0]) begin
                answered          = answered + 1;
                last_answer_cycle = cycle;
                answer_tid        = int'(core_rsp[0].tid);
                if (!out_valid[answer_tid]) begin
                    other_errors = other_errors + 1;
                    $display("ERROR EXTRA ANSWER: cycle %0d tid %0d: no request with this tid is waiting", cycle, answer_tid);
                end else begin
                    if (core_rsp[0].sid != '0 || core_rsp[0].error || core_rsp[0].aborted) begin
                        other_errors = other_errors + 1;
                        $display("ERROR ANSWER: cycle %0d tid %0d access #%0d %s 0x%0h: sid %0d error %0d aborted %0d",
                                 cycle, answer_tid, out_number[answer_tid], out_store[answer_tid] ? "STORE" : "LOAD",
                                 out_addr[answer_tid], core_rsp[0].sid, core_rsp[0].error, core_rsp[0].aborted);
                    end else if (!out_store[answer_tid] && out_check[answer_tid]) begin
                        loads_checked = loads_checked + 1;
                        value_mask    = size_mask(out_size[answer_tid]);
                        answer_value  = (64'(core_rsp[0].rdata) >> (8 * out_addr[answer_tid][2:0])) & value_mask;
                        if (answer_value != (out_expect[answer_tid] & value_mask)) begin
                            data_mismatches = data_mismatches + 1;
                            $display("ERROR DATA: cycle %0d access #%0d LOAD 0x%0h size %0d pc 0x%0h: got 0x%h expected 0x%h",
                                     cycle, out_number[answer_tid], out_addr[answer_tid], out_size[answer_tid],
                                     out_pc[answer_tid], answer_value, out_expect[answer_tid] & value_mask);
                        end
                    end
                    out_valid[answer_tid] = 1'b0;
                    in_flight = in_flight - 1;
                end
            end

            // ---- 2. prefetcher: engines disarmed earlier are armed when free ----
            base_set_next  = '0;
            param_set_next = '0;
            base_value_next  = pf_base_in;
            param_value_next = pf_param_in;
            if (PF_ON != 0) begin
                for (engine_idx = 0; engine_idx < PF_ENGINES; engine_idx++) begin
                    if (pf_pending[engine_idx] && !pf_base_set[engine_idx] && !pf_base_out[engine_idx].enable && !pf_busy[engine_idx]) begin
                        base_set_next[engine_idx]  = 1'b1;
                        param_set_next[engine_idx] = 1'b1;
                        base_value_next[engine_idx]  = '{base_cline: pf_pending_base[engine_idx][57:0], unused: '0,
                                                         cycle: 1'b0, rearm: 1'b1, enable: 1'b1};
                        param_value_next[engine_idx] = '{nblocks: 16'd0, nlines: 16'(PF_LINES),
                                                         stride: 32'(PF_LINES - 1)};
                        pf_pending[engine_idx] = 1'b0;
                        pf_arms++;
                    end
                end
            end

            // ---- 3. port 0: the offered request was taken? then the next one ----
            if (trace_req_valid && core_req_ready[0]) begin
                ready_wait_cycles = 0;
                // stream detector and arming (bench = software), on the taken request
                if (PF_ON != 0 && offered_cacheable) begin
                    line_number = offered_addr >> 6;
                    stream_step = 1'b0;
                    for (slot_idx = 0; slot_idx < RECENT_LINES; slot_idx++)
                        if (recent_used[slot_idx] && recent_line[slot_idx] + 64'd1 == line_number) stream_step = 1'b1;
                    stream_covered = 1'b0;
                    for (engine_idx = 0; engine_idx < PF_ENGINES; engine_idx++) begin
                        engine_base = 64'(pf_base_out[engine_idx].base_cline);
                        if ((pf_base_out[engine_idx].enable || base_set_next[engine_idx])
                            && engine_base >= line_number && engine_base <= line_number + 64'(PF_LINES))
                            stream_covered = 1'b1;
                        if (pf_pending[engine_idx] && pf_pending_base[engine_idx] >= line_number
                            && pf_pending_base[engine_idx] <= line_number + 64'(PF_LINES))
                            stream_covered = 1'b1;
                        // armed one edge ago: the CSR write is applied at this edge, not yet read back
                        if (pf_base_set[engine_idx] && pf_base_in[engine_idx].enable
                            && 64'(pf_base_in[engine_idx].base_cline) >= line_number
                            && 64'(pf_base_in[engine_idx].base_cline) <= line_number + 64'(PF_LINES))
                            stream_covered = 1'b1;
                        if (base_set_next[engine_idx] && 64'(base_value_next[engine_idx].base_cline) >= line_number
                            && 64'(base_value_next[engine_idx].base_cline) <= line_number + 64'(PF_LINES))
                            stream_covered = 1'b1;
                    end
                    if (stream_step && !stream_covered) begin
                        engine_found = 1'b0; engine_free = 0;
                        for (engine_idx = 0; engine_idx < PF_ENGINES; engine_idx++)
                            if (!engine_found && !pf_pending[engine_idx] && !base_set_next[engine_idx] && !pf_base_set[engine_idx]
                                && !pf_base_out[engine_idx].enable && !pf_busy[engine_idx]) begin
                                engine_found = 1'b1; engine_free = engine_idx;
                            end
                        if (engine_found) begin
                            base_set_next[engine_free]  = 1'b1;
                            param_set_next[engine_free] = 1'b1;
                            base_value_next[engine_free]  = '{base_cline: 58'(line_number + 64'd1), unused: '0,
                                                              cycle: 1'b0, rearm: 1'b1, enable: 1'b1};
                            param_value_next[engine_free] = '{nblocks: 16'd0, nlines: 16'(PF_LINES),
                                                              stride: 32'(PF_LINES - 1)};
                            pf_arms++;
                        end else if (!base_set_next[pf_victim] && !pf_pending[pf_victim]) begin
                            // no free engine: disarm the next one in turn, arm it when it is free
                            base_set_next[pf_victim]   = 1'b1;
                            base_value_next[pf_victim] = '{base_cline: pf_base_out[pf_victim].base_cline, unused: '0,
                                                           cycle: 1'b0, rearm: 1'b0, enable: 1'b0};
                            pf_pending[pf_victim]      = 1'b1;
                            pf_pending_base[pf_victim] = line_number + 64'd1;
                            pf_victim = (pf_victim + 1) % PF_ENGINES;
                            pf_steals++;
                        end
                    end
                    if (recent_line[(recent_next + RECENT_LINES - 1) % RECENT_LINES] != line_number
                        || !recent_used[(recent_next + RECENT_LINES - 1) % RECENT_LINES]) begin
                        recent_line[recent_next] = line_number;
                        recent_used[recent_next] = 1'b1;
                        recent_next = (recent_next + 1) % RECENT_LINES;
                    end
                end
            end else if (trace_req_valid) begin
                ready_wait_cycles = ready_wait_cycles + 1;
            end
            pf_base_set     <= base_set_next;
            pf_param_set    <= param_set_next;
            pf_throttle_set <= param_set_next;                // throttle 0: no wait, no in-flight limit
            pf_base_in      <= base_value_next;
            pf_param_in     <= param_value_next;
            pf_throttle_in  <= '0;

            if (!trace_req_valid || core_req_ready[0]) begin
                trace_req_valid <= 1'b0;
                free_found = 1'b0;
                free_slot  = 0;
                for (slot_idx = 0; slot_idx < inflight_limit; slot_idx++) begin
                    if (!free_found && !out_valid[(next_slot + slot_idx) % inflight_limit]) begin
                        free_found = 1'b1;
                        free_slot  = (next_slot + slot_idx) % inflight_limit;
                    end
                end
                if (op_ready && free_found && in_flight < inflight_limit) begin
                    send_size = fitting_size(op_addr, op_size);
                    if (send_size < 0 || (op_addr >> PA_WIDTH) != 64'd0) begin
                        unsupported_accesses = unsupported_accesses + 1;
                        $display("ERROR UNSUPPORTED: access #%0d %s 0x%0h size %0d: %0s; not sent",
                                 sent, op_kind == "S" ? "STORE" : "LOAD", op_addr, op_size,
                                 send_size < 0 ? "crosses an 8-byte word" : "address above the physical address width");
                        read_next_op;
                    end else begin
                        if (send_size != op_size) widened_accesses = widened_accesses + 1;
                        aligned_addr = op_addr & ~((64'd1 << send_size) - 64'd1);
                        lane         = int'(op_addr[2:0]);
                        next_req              = '0;
                        next_req.addr_offset  = hpdcache_req_offset_t'(aligned_addr);
                        next_req.addr_tag     = hpdcache_tag_t'(aligned_addr >> OFFSET_WIDTH);
                        next_req.op           = (op_kind == "S") ? HPDCACHE_REQ_STORE : HPDCACHE_REQ_LOAD;
                        next_req.wdata        = hpdcache_req_data_t'(op_data << (8 * lane));
                        next_req.be           = hpdcache_req_be_t'(((64'd1 << (64'd1 << op_size)) - 64'd1) << lane);
                        next_req.size         = hpdcache_req_size_t'(send_size);
                        next_req.sid          = '0;
                        next_req.tid          = hpdcache_req_tid_t'(free_slot);
                        next_req.need_rsp     = 1'b1;
                        next_req.phys_indexed = 1'b1;
                        next_req.pma.uncacheable    = (op_cacheable == 0);
                        next_req.pma.io             = 1'b0;
                        next_req.pma.wr_policy_hint = HPDCACHE_WR_POLICY_WB;
                        trace_req_valid <= 1'b1;
                        trace_req       <= next_req;
                        offered_addr       = op_addr;
                        offered_cacheable  = (op_cacheable != 0);
                        out_valid[free_slot]  = 1'b1;
                        out_store[free_slot]  = (op_kind == "S");
                        out_size[free_slot]   = op_size[1:0];
                        out_addr[free_slot]   = op_addr;
                        out_pc[free_slot]     = op_pc;
                        out_expect[free_slot] = op_data;
                        out_check[free_slot]  = (op_check != 0);
                        out_number[free_slot] = sent;
                        in_flight = in_flight + 1;
                        sent      = sent + 1;
                        if (op_kind == "S") begin
                            sent_stores = sent_stores + 1;
                            if (op_cacheable == 0) sent_nc_stores = sent_nc_stores + 1;
                        end else begin
                            sent_loads = sent_loads + 1;
                            if (op_cacheable == 0) sent_nc_loads = sent_nc_loads + 1;
                        end
                        if (first_send_cycle < 0) first_send_cycle = cycle;
                        next_slot = (free_slot + 1) % inflight_limit;
                        if (progress_every > 0 && sent % progress_every == 0)
                            $display("progress: %0d accesses sent at cycle %0d", sent, cycle);
                        read_next_op;
                    end
                end
            end

            // ---- 4. end: all answered and quiet -> summaries, counts file, verdict ----
            if (end_phase == 0 && trace_done && !op_ready && in_flight == 0 && !trace_req_valid
                && cycle > last_answer_cycle + DRAIN_CYCLES) begin
                memory_summary_request <= 1'b1;
                end_phase = 1;
            end else if (end_phase == 1) begin
                memory_summary_request <= 1'b0;
                end_phase = 2;
            end else if (end_phase == 2) begin
                test_failed = (data_mismatches != 0) || (other_errors != 0) || (access_format_errors != 0)
                              || (unsupported_accesses != 0) || (answered != sent) || (sent == 0)
                              || (memory_protocol_errors != 32'd0) || (memory_file_errors != 32'd0)
                              || (strict_memory && memory_unknown_reads != 32'd0);
                $display("summary: ACCESS file %0s: %0d accesses sent (%0d loads, %0d stores; non-cacheable %0d loads, %0d stores), %0d widened (misaligned)",
                         access_file_name, sent, sent_loads, sent_stores, sent_nc_loads, sent_nc_stores, widened_accesses);
                $display("summary: %0d answers; %0d loads checked, %0d data mismatches, %0d answer errors, %0d format errors, %0d unsupported",
                         answered, loads_checked, data_mismatches, other_errors, access_format_errors, unsupported_accesses);
                $display("summary: %0d cycles after reset, %0d from the first request taken to the last answer (first offered at cycle %0d, first taken at cycle %0d: the wait between is the directory init, excluded)",
                         cycle, last_answer_cycle - first_ready_cycle, first_send_cycle, first_ready_cycle);
                $display("summary: HPDcache events: read_req %0d read_miss %0d write_req %0d write_miss %0d uncached %0d prefetch %0d on_hold %0d rollback %0d stall %0d",
                         cnt_read_req, cnt_read_miss, cnt_write_req, cnt_write_miss, cnt_uncached, cnt_prefetch,
                         cnt_on_hold, cnt_rollback, cnt_stall);
                $display("summary: AXI: %0d line reads, %0d line write-backs, %0d single reads, %0d single writes; prefetcher: %0d arms, %0d steals, %0d answers",
                         axi_line_reads, axi_line_writes, axi_single_reads, axi_single_writes, pf_arms, pf_steals, pf_responses);
                if (axi_line_reads < cnt_read_miss)
                    $display("WARNING COUNTS: fewer AXI line reads (%0d) than MSHR allocations (read_miss %0d)", axi_line_reads, cnt_read_miss);
                $display("summary: AXI memory: %0d unknown-line read bursts%0s, %0d protocol errors, %0d MEM file errors",
                         memory_unknown_reads, strict_memory ? " (STRICT_MEM: errors)" : " (warning: zeros returned, as Spike memory)",
                         memory_protocol_errors, memory_file_errors);
                counts_fd = $fopen(counts_file_name, "w");
                if (counts_fd != 0) begin
                    $fdisplay(counts_fd, "sent=%0d\nsent_loads=%0d\nsent_stores=%0d\nnc_loads=%0d\nnc_stores=%0d\nwidened=%0d",
                              sent, sent_loads, sent_stores, sent_nc_loads, sent_nc_stores, widened_accesses);
                    $fdisplay(counts_fd, "answered=%0d\nloads_checked=%0d\nmismatches=%0d\nanswer_errors=%0d\nunsupported=%0d",
                              answered, loads_checked, data_mismatches, other_errors, unsupported_accesses);
                    $fdisplay(counts_fd, "cycles_after_reset=%0d\ncycles_first_to_last=%0d\nfirst_send_cycle=%0d\nfirst_ready_cycle=%0d",
                              cycle, last_answer_cycle - first_ready_cycle, first_send_cycle, first_ready_cycle);
                    $fdisplay(counts_fd, "evt_read_req=%0d\nevt_read_miss=%0d\nevt_write_req=%0d\nevt_write_miss=%0d\nevt_uncached=%0d",
                              cnt_read_req, cnt_read_miss, cnt_write_req, cnt_write_miss, cnt_uncached);
                    $fdisplay(counts_fd, "evt_prefetch=%0d\nevt_on_hold=%0d\nevt_rollback=%0d\nevt_stall=%0d\nevt_stall_refill=%0d\nevt_cmo=%0d\nevt_ecc=%0d",
                              cnt_prefetch, cnt_on_hold, cnt_rollback, cnt_stall, cnt_stall_refill, cnt_cmo, cnt_ecc);
                    $fdisplay(counts_fd, "axi_line_reads=%0d\naxi_line_writes=%0d\naxi_single_reads=%0d\naxi_single_writes=%0d",
                              axi_line_reads, axi_line_writes, axi_single_reads, axi_single_writes);
                    $fdisplay(counts_fd, "pf_on=%0d\npf_arms=%0d\npf_steals=%0d\npf_answers=%0d\nunknown_line_reads=%0d",
                              PF_ON, pf_arms, pf_steals, pf_responses, memory_unknown_reads);
                    $fclose(counts_fd);
                end else begin
                    $display("WARNING: cannot write %0s", counts_file_name);
                end
                if (sent == 0) $display("ERROR ACCESS FILE: no access in %0s", access_file_name);
                if (!test_failed) $display("TEST PASSED");
                else $display("TEST FAILED: %0d data mismatches, %0d answer errors, %0d format errors, %0d unsupported, %0d sent / %0d answered, AXI %0d protocol / %0d file errors%0s",
                              data_mismatches, other_errors, access_format_errors, unsupported_accesses, sent, answered,
                              memory_protocol_errors, memory_file_errors,
                              (strict_memory && memory_unknown_reads != 32'd0) ? ", unknown-line reads (STRICT_MEM)" : "");
                $finish;
            end

            // ---- 5. hang and cycle limit ----
            if ((in_flight > 0 && cycle > last_answer_cycle + hang_limit) || ready_wait_cycles > hang_limit) begin
                $display("ERROR HANG at cycle %0d: %0s; %0d requests waiting:", cycle,
                         ready_wait_cycles > hang_limit ? "request offered but never taken (ready = 0)" : "no answer", in_flight);
                for (slot_idx = 0; slot_idx < SLOT_COUNT; slot_idx++)
                    if (out_valid[slot_idx])
                        $display("  tid %0d access #%0d %s addr 0x%0h size %0d pc 0x%0h", slot_idx, out_number[slot_idx],
                                 out_store[slot_idx] ? "STORE" : "LOAD", out_addr[slot_idx], out_size[slot_idx], out_pc[slot_idx]);
                $display("summary: %0d accesses sent, %0d answers, %0d loads checked, %0d data mismatches",
                         sent, answered, loads_checked, data_mismatches);
                $display("TEST FAILED: hang (%0d errors before it)", data_mismatches + other_errors);
                $finish;
            end
            if (cycle >= cycle_limit) begin
                $display("TEST FAILED: cycle limit %0d reached (%0d sent, %0d answered)", cycle_limit, sent, answered);
                $finish;
            end
        end else begin                                    // reset: outputs of this block
            trace_req_valid        <= 1'b0;
            trace_req              <= '0;
            memory_summary_request <= 1'b0;
            pf_base_set <= '0; pf_param_set <= '0; pf_throttle_set <= '0;
            pf_base_in  <= '0; pf_param_in  <= '0; pf_throttle_in  <= '0;
        end
    end

endmodule // tb_hpdcache_trace
