`ifndef NCF_SOC_SINGLE_L2_V
`define NCF_SOC_SINGLE_L2_V
`default_nettype none
`include "l1d_defines.vh"
module ncf_soc_single_l2 #(
    parameter D_CACHE_SIZE                    = 64 * 1024,
    parameter D_NUM_OF_WAYS                   = 4,
    parameter D_CACHE_LINE                    = 64,
    parameter D_SET_INDEX                     = D_CACHE_SIZE / (D_NUM_OF_WAYS * D_CACHE_LINE),
    parameter D_ADDR_WIDTH                    = 64,
    parameter D_CACHE_LINE_BITS               = D_CACHE_LINE * 8,
    parameter D_WRITE_DATA_WIDTH              = 64,
    parameter D_PC_WIDTH                      = 64,
    parameter D_VICTIM_DEPTH                  = 8,
    parameter D_VICTIM_BITS                   = $clog2(D_VICTIM_DEPTH),
    parameter D_VC_DEPTH_FIFO                 = 8,
    parameter D_VC_DEPTH_FIFO_BITS            = $clog2(D_VC_DEPTH_FIFO),
    parameter D_MSHR_DEPTH                    = 16,
    parameter D_MSHR_BITS                     = $clog2(D_MSHR_DEPTH),
    parameter D_NON_CACHABLE_DEPTH            = 8,
    parameter D_NON_CACHABLE_BITS             = $clog2(D_NON_CACHABLE_DEPTH),
    parameter D_MSHR_DEPTH_FIFO               = 16,
    parameter D_AXI_BYTE                      = 16,
    parameter D_MM_BUS_SIZE_BITS              = D_AXI_BYTE * 8,
    parameter D_SHEDULAR_DEPTH                = 16,
    parameter D_SHEDULAR_BITS                 = $clog2(D_SHEDULAR_DEPTH),
    parameter D_NUM_OF_MASTER_ID              = 4,
    parameter D_NUM_OF_IDX                    = 8,
    parameter D_MASTER_ID_BITS                = $clog2(D_NUM_OF_MASTER_ID),
    parameter D_IDX_BITS                      = $clog2(D_NUM_OF_IDX),
    parameter D_MEM_SIZE_TYPE                 = 4,
    parameter D_MEM_SIZE_BITS                 = $clog2(D_MEM_SIZE_TYPE),
    parameter D_MSHR_TO_MM_DW_FIFO_DEPTH      = 16,
    parameter D_DATA_MSHR_TO_MM_DW_FIFO_DEPTH = 16,
    parameter D_OFFSET_BITS                   = $clog2(D_CACHE_LINE),
    parameter D_SET_BITS                      = $clog2(D_SET_INDEX),
    parameter D_WAY_BITS                      = $clog2(D_NUM_OF_WAYS),
    parameter D_TAG_BITS                      = D_ADDR_WIDTH - (D_SET_BITS + D_OFFSET_BITS),
    parameter D_CLEAN_WB_DEPTH                = 16,
    parameter D_CLEAN_WB_BITS                 = $clog2(D_CLEAN_WB_DEPTH),
    parameter D_NO_OF_TRANSTION               = D_CACHE_LINE_BITS / D_MM_BUS_SIZE_BITS,
    parameter D_TRANSTION_BITS                = $clog2(D_NO_OF_TRANSTION),
    parameter D_STROBE_BITS                   = D_AXI_BYTE,
    parameter D_FULL_STROBE_BITS              = D_NO_OF_TRANSTION * D_STROBE_BITS,
    parameter D_FINAL_WR_POINTER_AXI          = (D_MSHR_BITS + 1) + D_WAY_BITS + 1 + 1,
    parameter D_ARLEN                         = D_NO_OF_TRANSTION - 1,
    parameter D_ARSIZE                        = D_ARLEN,
    parameter D_ARBURST                       = 2,
    parameter D_AXI_READ_ADDR_BITS            = D_MSHR_BITS + 2,
    parameter D_AXI_WRITE_ADDR_BITS           = D_FINAL_WR_POINTER_AXI,
    parameter L2_MODEL                        = 0,
    parameter L2_MODEL_INIT_FILE              = "rom_image.hex",
    parameter L2_LATENCY                      = 7,
    parameter PERF_PRINT_PERIOD               = 100000,
    parameter PERF_STOP_AFTER_LOADS           = 0,
    parameter ENABLE_PF                       = 1
) (
    input  wire                              clk,
    input  wire                              rst,
    input  wire                              flush,
    input  wire                              clean,
    input  wire                              valid_cpu,
    input  wire                              cachable,
    input  wire                              rd_wr_cpu,
    input  wire [D_MEM_SIZE_BITS-1:0]        mem_size_cpu,
    input  wire [D_MASTER_ID_BITS-1:0]       master_id_from_cpu,
    input  wire [D_IDX_BITS-1:0]             idx_from_cpu,
    input  wire [D_ADDR_WIDTH-1:0]           PC_from_cpu,
    input  wire [D_PC_WIDTH-1:0]             inst_pc_from_cpu,
    input  wire [D_WRITE_DATA_WIDTH-1:0]     data_from_cpu,
    output wire                              axi_arvalid,
    output wire [D_ADDR_WIDTH-1:0]           axi_araddr,
    output wire [D_AXI_READ_ADDR_BITS-1:0]   axi_arid,
    output wire [D_ARLEN-1:0]                axi_arlen,
    output wire [2:0]                        axi_arsize,
    output wire [1:0]                        axi_arburst,
    output wire                              axi_arlock,
    output wire [3:0]                        axi_arcache,
    output wire [2:0]                        axi_arprot,
    output wire [3:0]                        axi_arqos,
    input  wire                              axi_arready,
    input  wire                              axi_rvalid,
    input  wire [D_MM_BUS_SIZE_BITS-1:0]     axi_rdata,
    input  wire [D_AXI_READ_ADDR_BITS-1:0]   axi_rid,
    input  wire [1:0]                        axi_rres,
    input  wire                              axi_rlast,
    output wire                              axi_rready,
    output wire                              axi_wr_arvalid,
    output wire [D_ADDR_WIDTH-1:0]           axi_wr_araddr,
    output wire [D_AXI_WRITE_ADDR_BITS-1:0]  axi_wr_arid,
    output wire [D_ARLEN-1:0]                axi_wr_arlen,
    output wire [2:0]                        axi_wr_arsize,
    output wire [1:0]                        axi_wr_arburst,
    output wire                              axi_wr_arlock,
    output wire [3:0]                        axi_wr_arcache,
    output wire [2:0]                        axi_wr_arprot,
    output wire [3:0]                        axi_wr_arqos,
    input  wire                              axi_wr_arready,
    output wire                              axi_wr_d_valid,
    output wire                              axi_wr_d_last,
    output wire [D_MM_BUS_SIZE_BITS-1:0]     axi_wr_d_data,
    output wire [D_AXI_WRITE_ADDR_BITS-1:0]  axi_wr_d_id,
    output wire [D_STROBE_BITS-1:0]          axi_wr_strobe,
    input  wire                              axi_wr_d_ready,
    input  wire                              axi_wr_res_valid,
    input  wire [1:0]                        axi_wr_res_error_info,
    input  wire [D_AXI_WRITE_ADDR_BITS-1:0]  axi_wr_res_addr_id,
    output wire                              axi_wr_res_ready,
    output wire                              stop,
    input  wire                              read_enable_from_lsu,
    output wire                              clean_complete,
    output wire                              flush_complete,
    output wire                              mem_err,
    output wire                              final_r_cache_hit_from_sheduler,
    output wire                              final_r_hit_rd_wr_from_sheduler,
    output wire [D_MEM_SIZE_BITS-1:0]        final_r_mem_size_from_sheduler,
    output wire [D_MASTER_ID_BITS-1:0]       final_r_master_id_from_sheduler,
    output wire [D_IDX_BITS-1:0]             final_r_idx_from_sheduler,
    output wire [D_WRITE_DATA_WIDTH-1:0]     final_r_data_from_sheduler
);
    localparam NUM_BANKS            = `L1D_NUM_BANKS;
    localparam SETS                 = D_SET_INDEX / NUM_BANKS;
    localparam L2_ADDR_WIDTH        = 56;
    localparam L2_PACKET_ADDR_WIDTH = 64;
    localparam L2_MASTER_ID_WIDTH   = 2;
    localparam L2_ID_WIDTH          = 6;
    localparam L2_MASTER_ID         = 1;
    localparam L2_SNP_ADDR_WIDTH    = 60;
    localparam L2_SNP_ID_WIDTH      = 3;
    localparam L2_SNP_ACTION_WIDTH  = 2;
    localparam REQ_PACKET_WIDTH     = L2_PACKET_ADDR_WIDTH + 1 + L2_MASTER_ID_WIDTH + L2_ID_WIDTH
                                      + D_CACHE_LINE*8 + 3;
    localparam RSP_PACKET_WIDTH     = L2_MASTER_ID_WIDTH + L2_ID_WIDTH + D_CACHE_LINE*8 + 2;
    localparam SNP_PACKET_WIDTH     = L2_SNP_ADDR_WIDTH + L2_SNP_ID_WIDTH + L2_SNP_ACTION_WIDTH;
    localparam ANS_PACKET_WIDTH     = D_CACHE_LINE*8 + 1 + L2_SNP_ID_WIDTH;
    localparam BRIDGE_SLOTS         = 16;
    localparam AXI_LEN_WIDTH        = 8;
    localparam STROBE_WIDTH         = D_MM_BUS_SIZE_BITS / 8;
    localparam PERF_HIT_MAX_LATENCY = 8;
    localparam PERF_CYC_WIDTH       = 32;
    localparam PERF_COUNT_WIDTH     = 32;
    wire [NUM_BANKS-1:0]                    l2_request_valid;
    wire [NUM_BANKS-1:0]                    l2_request_ready;
    wire [NUM_BANKS*REQ_PACKET_WIDTH-1:0]   l2_request_packet;
    wire [NUM_BANKS-1:0]                    l2_request_nc;
    wire [NUM_BANKS*D_CACHE_LINE-1:0]       l2_request_mask;
    wire [NUM_BANKS-1:0]                    l2_response_valid;
    wire [NUM_BANKS-1:0]                    l2_response_ready;
    wire [NUM_BANKS*RSP_PACKET_WIDTH-1:0]   l2_response_packet;
    wire [NUM_BANKS-1:0]                    l2_response_error;
    wire                                    snoop_valid_off;
    wire [SNP_PACKET_WIDTH-1:0]             snoop_packet_off;
    wire [NUM_BANKS-1:0]                    snoop_ready_nc;
    wire [NUM_BANKS-1:0]                    snoop_answer_valid_nc;
    wire [NUM_BANKS*ANS_PACKET_WIDTH-1:0]   snoop_answer_packet_nc;
    wire                                    snoop_answer_ready_on;
    wire                                    atomic_off;
    wire [3:0]                              amo_operation_off;
    wire                                    prefetch_on;
    wire                                    amo_lock_timeout_nc;
    wire                                    ecc_correctable_nc;
    wire                                    ecc_uncorrectable_nc;
    wire [L2_ID_WIDTH-1:0]                  bank_axi_rid;
    wire [D_MM_BUS_SIZE_BITS-1:0]           bank_axi_rdata;
    wire [1:0]                              bank_axi_rresp;
    wire                                    bank_axi_rlast;
    wire [L2_ID_WIDTH-1:0]                  bank_axi_bid;
    wire [1:0]                              bank_axi_bresp;
    wire [AXI_LEN_WIDTH-1:0]                axi_read_len;
    wire [AXI_LEN_WIDTH-1:0]                axi_write_len;
    wire [NUM_BANKS-1:0]                    pf_train_probe;
    wire [NUM_BANKS-1:0]                    pf_hint_probe;
    wire [PERF_CYC_WIDTH-1:0]               perf_run_cycles;
    wire [PERF_COUNT_WIDTH-1:0]             perf_loads_sent;
    wire [PERF_COUNT_WIDTH-1:0]             perf_stores_sent;
    wire [PERF_COUNT_WIDTH-1:0]             perf_loads_done;
    wire [PERF_COUNT_WIDTH-1:0]             perf_stores_done;
    wire [PERF_COUNT_WIDTH-1:0]             perf_loads_fast;
    wire [PERF_COUNT_WIDTH-1:0]             perf_loads_slow;
    wire [PERF_CYC_WIDTH-1:0]               perf_load_latency_sum;
    wire [PERF_CYC_WIDTH-1:0]               perf_load_latency_max;
    wire [PERF_COUNT_WIDTH-1:0]             perf_l2_reads;
    wire [PERF_COUNT_WIDTH-1:0]             perf_l2_writes;
    wire [PERF_COUNT_WIDTH-1:0]             perf_l2_nc_reads;
    wire [PERF_COUNT_WIDTH-1:0]             perf_l2_lat_count;
    wire [PERF_CYC_WIDTH-1:0]               perf_l2_lat_min;
    wire [PERF_CYC_WIDTH-1:0]               perf_l2_lat_max;
    wire [PERF_CYC_WIDTH-1:0]               perf_l2_lat_sum;
    wire [PERF_COUNT_WIDTH-1:0]             perf_pf_train_records;
    wire [PERF_COUNT_WIDTH-1:0]             perf_pf_hints_taken;
    wire                                    perf_frozen;
    assign snoop_valid_off       = 1'b0;
    assign snoop_packet_off      = {SNP_PACKET_WIDTH{1'b0}};
    assign snoop_answer_ready_on = 1'b1;
    assign atomic_off            = 1'b0;
    assign amo_operation_off     = 4'd0;
    assign prefetch_on           = 1'b1;
    localparam NC_QUEUE_DEPTH = D_NUM_OF_IDX;
    localparam NC_AXI_ID      = 0;
    wire                              cache_request_valid;
    wire                              bypass_request_valid;
    wire                              cache_stop;
    wire                              bypass_queue_full;
    wire                              cache_answer_ready;
    wire                              cache_answer_valid;
    wire                              cache_answer_is_write_ack;
    wire [D_MEM_SIZE_BITS-1:0]        cache_answer_size;
    wire [D_MASTER_ID_BITS-1:0]       cache_answer_master_id;
    wire [D_IDX_BITS-1:0]             cache_answer_idx;
    wire [D_WRITE_DATA_WIDTH-1:0]     cache_answer_data;
    wire                              bypass_answer_valid;
    wire                              bypass_answer_is_write_ack;
    wire [D_MEM_SIZE_BITS-1:0]        bypass_answer_size;
    wire [D_MASTER_ID_BITS-1:0]       bypass_answer_master_id;
    wire [D_IDX_BITS-1:0]             bypass_answer_idx;
    wire [D_WRITE_DATA_WIDTH-1:0]     bypass_answer_data;
    assign cache_request_valid = valid_cpu && cachable;
    assign bypass_request_valid  = valid_cpu && !cachable;
    assign stop                = cache_stop || bypass_queue_full;
    assign cache_answer_ready  = read_enable_from_lsu && !bypass_answer_valid;
    assign final_r_cache_hit_from_sheduler = bypass_answer_valid || cache_answer_valid;
    assign final_r_hit_rd_wr_from_sheduler = bypass_answer_valid ? bypass_answer_is_write_ack : cache_answer_is_write_ack;
    assign final_r_mem_size_from_sheduler  = bypass_answer_valid ? bypass_answer_size         : cache_answer_size;
    assign final_r_master_id_from_sheduler = bypass_answer_valid ? bypass_answer_master_id    : cache_answer_master_id;
    assign final_r_idx_from_sheduler       = bypass_answer_valid ? bypass_answer_idx          : cache_answer_idx;
    assign final_r_data_from_sheduler      = bypass_answer_valid ? bypass_answer_data         : cache_answer_data;
    assign l2_request_nc   = {NUM_BANKS{1'b0}};
    assign l2_request_mask = {(NUM_BANKS*D_CACHE_LINE){1'b1}};
`ifdef NCF_REF
    wire                              cacheable_one;
    wire [NUM_BANKS-1:0]              ref_request_nc;
    wire [NUM_BANKS*D_CACHE_LINE-1:0] ref_request_mask;
    integer                           ref_side_bank;
    assign cacheable_one = 1'b1;
    always @(posedge clk) begin
        if (!rst)
            for (ref_side_bank = 0; ref_side_bank < NUM_BANKS; ref_side_bank = ref_side_bank + 1)
                if (l2_request_valid[ref_side_bank] && (ref_request_nc[ref_side_bank] !== 1'b0 ||
                    ref_request_mask[ref_side_bank*D_CACHE_LINE +: D_CACHE_LINE] !== {D_CACHE_LINE{1'b1}}))
                    $display("[%0t] ERROR ncf_soc_single_l2: reference cache port b%0d request with nc = %b mask = %h", $time, ref_side_bank,
                             ref_request_nc[ref_side_bank], ref_request_mask[ref_side_bank*D_CACHE_LINE +: D_CACHE_LINE]);
    end
`endif
    wire [L2_ID_WIDTH-1:0]        bypass_axi_arid;
    wire [D_ADDR_WIDTH-1:0]       bypass_axi_araddr;
    wire [AXI_LEN_WIDTH-1:0]      bypass_axi_arlen;
    wire [2:0]                    bypass_axi_arsize;
    wire [1:0]                    bypass_axi_arburst;
    wire [3:0]                    bypass_axi_arcache;
    wire [2:0]                    bypass_axi_arprot;
    wire                          bypass_axi_arvalid;
    wire                          bypass_axi_arready;
    wire                          bypass_axi_rvalid;
    wire                          bypass_axi_rready;
    wire [L2_ID_WIDTH-1:0]        bypass_axi_awid;
    wire [D_ADDR_WIDTH-1:0]       bypass_axi_awaddr;
    wire [AXI_LEN_WIDTH-1:0]      bypass_axi_awlen;
    wire [2:0]                    bypass_axi_awsize;
    wire [1:0]                    bypass_axi_awburst;
    wire [3:0]                    bypass_axi_awcache;
    wire [2:0]                    bypass_axi_awprot;
    wire                          bypass_axi_awvalid;
    wire                          bypass_axi_awready;
    wire [D_MM_BUS_SIZE_BITS-1:0] bypass_axi_wdata;
    wire [STROBE_WIDTH-1:0]       bypass_axi_wstrb;
    wire                          bypass_axi_wlast;
    wire                          bypass_axi_wvalid;
    wire                          bypass_axi_wready;
    wire                          bypass_axi_bvalid;
    wire                          bypass_axi_bready;
    ncf_nc_axi_bypass #(
        .ADDR_WIDTH      (D_ADDR_WIDTH),
        .DATA_WIDTH      (D_WRITE_DATA_WIDTH),
        .SIZE_WIDTH      (D_MEM_SIZE_BITS),
        .MASTER_ID_WIDTH (D_MASTER_ID_BITS),
        .IDX_WIDTH       (D_IDX_BITS),
        .DEPTH           (NC_QUEUE_DEPTH),
        .AXI_DATA_WIDTH  (D_MM_BUS_SIZE_BITS),
        .AXI_ID_WIDTH    (L2_ID_WIDTH),
        .AXI_ID          (NC_AXI_ID)
    ) u_nc_bypass (
        .clk                    (clk),
        .rst                    (rst),
        .request_valid          (bypass_request_valid),
        .request_is_write       (rd_wr_cpu),
        .request_size           (mem_size_cpu),
        .request_master_id      (master_id_from_cpu),
        .request_idx            (idx_from_cpu),
        .request_addr           (PC_from_cpu),
        .request_data           (data_from_cpu),
        .cacheable_sent         (cache_request_valid),
        .cacheable_sent_idx     (idx_from_cpu),
        .cacheable_answered     (cache_answer_valid && cache_answer_ready),
        .cacheable_answered_idx (cache_answer_idx),
        .answer_valid           (bypass_answer_valid),
        .answer_ready           (read_enable_from_lsu),
        .answer_is_write_ack    (bypass_answer_is_write_ack),
        .answer_size            (bypass_answer_size),
        .answer_master_id       (bypass_answer_master_id),
        .answer_idx             (bypass_answer_idx),
        .answer_data            (bypass_answer_data),
        .queue_full             (bypass_queue_full),
        .m_axi_arid             (bypass_axi_arid),
        .m_axi_araddr           (bypass_axi_araddr),
        .m_axi_arlen            (bypass_axi_arlen),
        .m_axi_arsize           (bypass_axi_arsize),
        .m_axi_arburst          (bypass_axi_arburst),
        .m_axi_arcache          (bypass_axi_arcache),
        .m_axi_arprot           (bypass_axi_arprot),
        .m_axi_arvalid          (bypass_axi_arvalid),
        .m_axi_arready          (bypass_axi_arready),
        .m_axi_rid              (bank_axi_rid),
        .m_axi_rdata            (bank_axi_rdata),
        .m_axi_rresp            (bank_axi_rresp),
        .m_axi_rlast            (bank_axi_rlast),
        .m_axi_rvalid           (bypass_axi_rvalid),
        .m_axi_rready           (bypass_axi_rready),
        .m_axi_awid             (bypass_axi_awid),
        .m_axi_awaddr           (bypass_axi_awaddr),
        .m_axi_awlen            (bypass_axi_awlen),
        .m_axi_awsize           (bypass_axi_awsize),
        .m_axi_awburst          (bypass_axi_awburst),
        .m_axi_awcache          (bypass_axi_awcache),
        .m_axi_awprot           (bypass_axi_awprot),
        .m_axi_awvalid          (bypass_axi_awvalid),
        .m_axi_awready          (bypass_axi_awready),
        .m_axi_wdata            (bypass_axi_wdata),
        .m_axi_wstrb            (bypass_axi_wstrb),
        .m_axi_wlast            (bypass_axi_wlast),
        .m_axi_wvalid           (bypass_axi_wvalid),
        .m_axi_wready           (bypass_axi_wready),
        .m_axi_bid              (bank_axi_bid),
        .m_axi_bresp            (bank_axi_bresp),
        .m_axi_bvalid           (bypass_axi_bvalid),
        .m_axi_bready           (bypass_axi_bready)
    );
    l1d_top_single_port #(
        .ADDR_WIDTH           (D_ADDR_WIDTH),
        .LINE_BYTES           (D_CACHE_LINE),
        .NUM_BANKS            (NUM_BANKS),
        .SETS                 (SETS),
        .WAYS                 (D_NUM_OF_WAYS),
        .WRITE_DATA_WIDTH     (D_WRITE_DATA_WIDTH),
        .ACCESS_SIZE_WIDTH    (D_MEM_SIZE_BITS),
        .MASTER_ID_WIDTH      (D_MASTER_ID_BITS),
        .ROB_IDX_WIDTH        (D_IDX_BITS),
        .AXI_DATA_WIDTH       (D_MM_BUS_SIZE_BITS),
        .AXI_ADDR_WIDTH       (D_ADDR_WIDTH),
        .L2_ADDR_WIDTH        (L2_ADDR_WIDTH),
        .L2_PACKET_ADDR_WIDTH (L2_PACKET_ADDR_WIDTH),
        .L2_MASTER_ID_WIDTH   (L2_MASTER_ID_WIDTH),
        .L2_ID_WIDTH          (L2_ID_WIDTH),
        .L2_MASTER_ID         (L2_MASTER_ID),
        .L2_SNP_ADDR_WIDTH    (L2_SNP_ADDR_WIDTH),
        .L2_SNP_ID_WIDTH      (L2_SNP_ID_WIDTH),
        .L2_SNP_ACTION_WIDTH  (L2_SNP_ACTION_WIDTH),
        .PC_WIDTH             (D_PC_WIDTH),
        .HAS_PF               (ENABLE_PF)
    ) u_cache (
        .clk                       (clk),
        .rst                       (rst),
        .flush_request             (flush),
        .clean_request             (clean),
        .flush_complete            (flush_complete),
        .clean_complete            (clean_complete),
        .cpu_request_valid         (cache_request_valid),
`ifdef NCF_REF
        .cpu_request_cacheable     (cacheable_one),
`endif
        .cpu_request_is_write      (rd_wr_cpu),
        .cpu_request_size          (mem_size_cpu),
        .cpu_request_master_id     (master_id_from_cpu),
        .cpu_request_rob_index     (idx_from_cpu),
        .cpu_request_addr          (PC_from_cpu),
        .cpu_request_pc            (inst_pc_from_cpu),
        .cpu_request_store_data    (data_from_cpu),
        .cpu_request_is_atomic     (atomic_off),
        .cpu_request_atomic_is_amo (atomic_off),
        .cpu_request_amo_operation (amo_operation_off),
        .input_queue_full          (cache_stop),
        .pf_enable                 (prefetch_on),
        .lsu_response_read_enable  (cache_answer_ready),
        .lsu_response_valid        (cache_answer_valid),
        .lsu_response_is_write_ack (cache_answer_is_write_ack),
        .lsu_response_size         (cache_answer_size),
        .lsu_response_master_id    (cache_answer_master_id),
        .lsu_response_rob_index    (cache_answer_idx),
        .lsu_response_data         (cache_answer_data),
        .l2_error_sticky           (mem_err),
        .amo_lock_timeout_sticky   (amo_lock_timeout_nc),
        .ecc_correctable_pulse     (ecc_correctable_nc),
        .ecc_uncorrectable_sticky  (ecc_uncorrectable_nc),
        .l1_dcache_req_valid_b0       (l2_request_valid[0]),
        .l1_dcache_req_b0             (l2_request_packet[0*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .l1_dcache_req_nc_b0          (ref_request_nc[0]),
        .l1_dcache_req_mask_b0        (ref_request_mask[0*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .s0_dcache_req_ready_b0       (l2_request_ready[0]),
        .l1d_rsp_valid_b0             (l2_response_valid[0]),
        .l1d_rsp_data_b0              (l2_response_packet[0*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b0               (l2_response_error[0]),
        .l1d_rsp_ready_b0             (l2_response_ready[0]),
        .l1d_snp_valid_b0             (snoop_valid_off),
        .l1d_snp_data_b0              (snoop_packet_off),
        .l1d_snp_ready_b0             (snoop_ready_nc[0]),
        .l1d_ans_valid_b0             (snoop_answer_valid_nc[0]),
        .l1d_ans_data_b0              (snoop_answer_packet_nc[0*ANS_PACKET_WIDTH +: ANS_PACKET_WIDTH]),
        .l1d_ans_ready_b0             (snoop_answer_ready_on),
        .l1_dcache_req_valid_b1       (l2_request_valid[1]),
        .l1_dcache_req_b1             (l2_request_packet[1*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .l1_dcache_req_nc_b1          (ref_request_nc[1]),
        .l1_dcache_req_mask_b1        (ref_request_mask[1*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .s0_dcache_req_ready_b1       (l2_request_ready[1]),
        .l1d_rsp_valid_b1             (l2_response_valid[1]),
        .l1d_rsp_data_b1              (l2_response_packet[1*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b1               (l2_response_error[1]),
        .l1d_rsp_ready_b1             (l2_response_ready[1]),
        .l1d_snp_valid_b1             (snoop_valid_off),
        .l1d_snp_data_b1              (snoop_packet_off),
        .l1d_snp_ready_b1             (snoop_ready_nc[1]),
        .l1d_ans_valid_b1             (snoop_answer_valid_nc[1]),
        .l1d_ans_data_b1              (snoop_answer_packet_nc[1*ANS_PACKET_WIDTH +: ANS_PACKET_WIDTH]),
        .l1d_ans_ready_b1             (snoop_answer_ready_on),
        .l1_dcache_req_valid_b2       (l2_request_valid[2]),
        .l1_dcache_req_b2             (l2_request_packet[2*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .l1_dcache_req_nc_b2          (ref_request_nc[2]),
        .l1_dcache_req_mask_b2        (ref_request_mask[2*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .s0_dcache_req_ready_b2       (l2_request_ready[2]),
        .l1d_rsp_valid_b2             (l2_response_valid[2]),
        .l1d_rsp_data_b2              (l2_response_packet[2*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b2               (l2_response_error[2]),
        .l1d_rsp_ready_b2             (l2_response_ready[2]),
        .l1d_snp_valid_b2             (snoop_valid_off),
        .l1d_snp_data_b2              (snoop_packet_off),
        .l1d_snp_ready_b2             (snoop_ready_nc[2]),
        .l1d_ans_valid_b2             (snoop_answer_valid_nc[2]),
        .l1d_ans_data_b2              (snoop_answer_packet_nc[2*ANS_PACKET_WIDTH +: ANS_PACKET_WIDTH]),
        .l1d_ans_ready_b2             (snoop_answer_ready_on),
        .l1_dcache_req_valid_b3       (l2_request_valid[3]),
        .l1_dcache_req_b3             (l2_request_packet[3*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .l1_dcache_req_nc_b3          (ref_request_nc[3]),
        .l1_dcache_req_mask_b3        (ref_request_mask[3*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .s0_dcache_req_ready_b3       (l2_request_ready[3]),
        .l1d_rsp_valid_b3             (l2_response_valid[3]),
        .l1d_rsp_data_b3              (l2_response_packet[3*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .l1d_rsp_err_b3               (l2_response_error[3]),
        .l1d_rsp_ready_b3             (l2_response_ready[3]),
        .l1d_snp_valid_b3             (snoop_valid_off),
        .l1d_snp_data_b3              (snoop_packet_off),
        .l1d_snp_ready_b3             (snoop_ready_nc[3]),
        .l1d_ans_valid_b3             (snoop_answer_valid_nc[3]),
        .l1d_ans_data_b3              (snoop_answer_packet_nc[3*ANS_PACKET_WIDTH +: ANS_PACKET_WIDTH]),
        .l1d_ans_ready_b3             (snoop_answer_ready_on)
    );
    localparam L2_SIDE_ID_WIDTH = 6;
    localparam BANK_SELECT_LSB  = $clog2(D_CACHE_LINE);
    wire                           single_req_valid;
    wire [REQ_PACKET_WIDTH-1:0]    single_req_packet;
    wire                           single_req_nc;
    wire [D_CACHE_LINE-1:0]        single_req_mask;
    wire                           single_req_ready;
    wire                           single_rsp_valid;
    wire [RSP_PACKET_WIDTH-1:0]    single_rsp_packet;
    wire                           single_rsp_error;
    wire                           single_rsp_ready;
    wire [NUM_BANKS-1:0]                  arb_snoop_valid_nc;
    wire [NUM_BANKS*SNP_PACKET_WIDTH-1:0] arb_snoop_packet_nc;
    wire [NUM_BANKS-1:0]                  arb_answer_ready_nc;
    wire                                  l2_snoop_ready_nc;
    wire                                  l2_answer_valid_nc;
    wire [ANS_PACKET_WIDTH-1:0]           l2_answer_packet_nc;
    wire [ANS_PACKET_WIDTH-1:0]           answer_packet_off;
    wire                                  snoop_ready_on;
    wire [L2_ID_WIDTH-1:0]        single_axi_arid;
    wire [D_ADDR_WIDTH-1:0]       single_axi_araddr;
    wire [AXI_LEN_WIDTH-1:0]      single_axi_arlen;
    wire [2:0]                    single_axi_arsize;
    wire [1:0]                    single_axi_arburst;
    wire [3:0]                    single_axi_arcache;
    wire [2:0]                    single_axi_arprot;
    wire                          single_axi_arvalid;
    wire                          single_axi_arready;
    wire                          single_axi_rvalid;
    wire                          single_axi_rready;
    wire [L2_ID_WIDTH-1:0]        single_axi_awid;
    wire [D_ADDR_WIDTH-1:0]       single_axi_awaddr;
    wire [AXI_LEN_WIDTH-1:0]      single_axi_awlen;
    wire [2:0]                    single_axi_awsize;
    wire [1:0]                    single_axi_awburst;
    wire [3:0]                    single_axi_awcache;
    wire [2:0]                    single_axi_awprot;
    wire                          single_axi_awvalid;
    wire                          single_axi_awready;
    wire [D_MM_BUS_SIZE_BITS-1:0] single_axi_wdata;
    wire [STROBE_WIDTH-1:0]       single_axi_wstrb;
    wire                          single_axi_wlast;
    wire                          single_axi_wvalid;
    wire                          single_axi_wready;
    wire                          single_axi_bvalid;
    wire                          single_axi_bready;
    assign answer_packet_off = {ANS_PACKET_WIDTH{1'b0}};
    assign snoop_ready_on    = 1'b1;
    l2_port_arbiter #(
        .PACKET_ADDR_WIDTH (L2_PACKET_ADDR_WIDTH),
        .MASTER_ID_WIDTH   (L2_MASTER_ID_WIDTH),
        .ID_WIDTH          (L2_ID_WIDTH),
        .LINE_BYTES        (D_CACHE_LINE),
        .SNP_ADDR_WIDTH    (L2_SNP_ADDR_WIDTH),
        .SNP_ID_WIDTH      (L2_SNP_ID_WIDTH),
        .SNP_ACTION_WIDTH  (L2_SNP_ACTION_WIDTH),
        .L2_SIDE_ID_WIDTH  (L2_SIDE_ID_WIDTH),
        .BANK_SELECT_LSB   (BANK_SELECT_LSB),
        .NUM_PORTS         (NUM_BANKS)
    ) u_l2_port_arbiter (
        .clk                (clk),
        .rst                (rst),
        .cache_req_valid_b0  (l2_request_valid[0]),
        .cache_req_b0        (l2_request_packet[0*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .cache_req_nc_b0     (ref_request_nc[0]),
        .cache_req_mask_b0   (ref_request_mask[0*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .cache_req_ready_b0  (l2_request_ready[0]),
        .cache_rsp_valid_b0  (l2_response_valid[0]),
        .cache_rsp_data_b0   (l2_response_packet[0*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .cache_rsp_err_b0    (l2_response_error[0]),
        .cache_rsp_ready_b0  (l2_response_ready[0]),
        .cache_snp_valid_b0  (arb_snoop_valid_nc[0]),
        .cache_snp_data_b0   (arb_snoop_packet_nc[0*SNP_PACKET_WIDTH +: SNP_PACKET_WIDTH]),
        .cache_snp_ready_b0  (snoop_ready_on),
        .cache_ans_valid_b0  (snoop_valid_off),
        .cache_ans_data_b0   (answer_packet_off),
        .cache_ans_ready_b0  (arb_answer_ready_nc[0]),
        .cache_req_valid_b1  (l2_request_valid[1]),
        .cache_req_b1        (l2_request_packet[1*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .cache_req_nc_b1     (ref_request_nc[1]),
        .cache_req_mask_b1   (ref_request_mask[1*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .cache_req_ready_b1  (l2_request_ready[1]),
        .cache_rsp_valid_b1  (l2_response_valid[1]),
        .cache_rsp_data_b1   (l2_response_packet[1*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .cache_rsp_err_b1    (l2_response_error[1]),
        .cache_rsp_ready_b1  (l2_response_ready[1]),
        .cache_snp_valid_b1  (arb_snoop_valid_nc[1]),
        .cache_snp_data_b1   (arb_snoop_packet_nc[1*SNP_PACKET_WIDTH +: SNP_PACKET_WIDTH]),
        .cache_snp_ready_b1  (snoop_ready_on),
        .cache_ans_valid_b1  (snoop_valid_off),
        .cache_ans_data_b1   (answer_packet_off),
        .cache_ans_ready_b1  (arb_answer_ready_nc[1]),
        .cache_req_valid_b2  (l2_request_valid[2]),
        .cache_req_b2        (l2_request_packet[2*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .cache_req_nc_b2     (ref_request_nc[2]),
        .cache_req_mask_b2   (ref_request_mask[2*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .cache_req_ready_b2  (l2_request_ready[2]),
        .cache_rsp_valid_b2  (l2_response_valid[2]),
        .cache_rsp_data_b2   (l2_response_packet[2*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .cache_rsp_err_b2    (l2_response_error[2]),
        .cache_rsp_ready_b2  (l2_response_ready[2]),
        .cache_snp_valid_b2  (arb_snoop_valid_nc[2]),
        .cache_snp_data_b2   (arb_snoop_packet_nc[2*SNP_PACKET_WIDTH +: SNP_PACKET_WIDTH]),
        .cache_snp_ready_b2  (snoop_ready_on),
        .cache_ans_valid_b2  (snoop_valid_off),
        .cache_ans_data_b2   (answer_packet_off),
        .cache_ans_ready_b2  (arb_answer_ready_nc[2]),
        .cache_req_valid_b3  (l2_request_valid[3]),
        .cache_req_b3        (l2_request_packet[3*REQ_PACKET_WIDTH +: REQ_PACKET_WIDTH]),
`ifdef NCF_REF
        .cache_req_nc_b3     (ref_request_nc[3]),
        .cache_req_mask_b3   (ref_request_mask[3*D_CACHE_LINE +: D_CACHE_LINE]),
`endif
        .cache_req_ready_b3  (l2_request_ready[3]),
        .cache_rsp_valid_b3  (l2_response_valid[3]),
        .cache_rsp_data_b3   (l2_response_packet[3*RSP_PACKET_WIDTH +: RSP_PACKET_WIDTH]),
        .cache_rsp_err_b3    (l2_response_error[3]),
        .cache_rsp_ready_b3  (l2_response_ready[3]),
        .cache_snp_valid_b3  (arb_snoop_valid_nc[3]),
        .cache_snp_data_b3   (arb_snoop_packet_nc[3*SNP_PACKET_WIDTH +: SNP_PACKET_WIDTH]),
        .cache_snp_ready_b3  (snoop_ready_on),
        .cache_ans_valid_b3  (snoop_valid_off),
        .cache_ans_data_b3   (answer_packet_off),
        .cache_ans_ready_b3  (arb_answer_ready_nc[3]),
        .l2_req_valid        (single_req_valid),
        .l2_req              (single_req_packet),
        .l2_req_nc           (single_req_nc),
        .l2_req_mask         (single_req_mask),
        .l2_req_ready        (single_req_ready),
        .l2_rsp_valid        (single_rsp_valid),
        .l2_rsp_data         (single_rsp_packet),
        .l2_rsp_err          (single_rsp_error),
        .l2_rsp_ready        (single_rsp_ready),
        .l2_snp_valid        (snoop_valid_off),
        .l2_snp_data         (snoop_packet_off),
        .l2_snp_ready        (l2_snoop_ready_nc),
        .l2_ans_valid        (l2_answer_valid_nc),
        .l2_ans_data         (l2_answer_packet_nc),
        .l2_ans_ready        (snoop_ready_on)
    );
    l2_doc_bank #(
        .L2_MODEL           (L2_MODEL),
        .L2_MODEL_INIT_FILE (L2_MODEL_INIT_FILE),
        .L2_LATENCY         (L2_LATENCY),
        .LINE_BYTES         (D_CACHE_LINE),
        .PACKET_ADDR_WIDTH  (L2_PACKET_ADDR_WIDTH),
        .MASTER_ID_WIDTH    (L2_MASTER_ID_WIDTH),
        .ID_WIDTH           (L2_ID_WIDTH),
        .AXI_ADDR_WIDTH     (D_ADDR_WIDTH),
        .AXI_DATA_WIDTH     (D_MM_BUS_SIZE_BITS),
        .SLOTS              (BRIDGE_SLOTS)
    ) u_l2_single_bank (
        .clk                 (clk),
        .rst                 (rst),
        .l1_dcache_req_valid (single_req_valid),
        .l1_dcache_req       (single_req_packet),
        .l1_dcache_req_nc    (single_req_nc),
        .l1_dcache_req_mask  (single_req_mask),
        .s0_dcache_req_ready (single_req_ready),
        .l1d_rsp_ready       (single_rsp_ready),
        .l1d_rsp_valid       (single_rsp_valid),
        .l1d_rsp_data        (single_rsp_packet),
        .l1d_rsp_err         (single_rsp_error),
        .m_axi_arready       (single_axi_arready),
        .m_axi_arid          (single_axi_arid),
        .m_axi_araddr        (single_axi_araddr),
        .m_axi_arlen         (single_axi_arlen),
        .m_axi_arsize        (single_axi_arsize),
        .m_axi_arburst       (single_axi_arburst),
        .m_axi_arcache       (single_axi_arcache),
        .m_axi_arprot        (single_axi_arprot),
        .m_axi_arvalid       (single_axi_arvalid),
        .m_axi_rid           (bank_axi_rid),
        .m_axi_rdata         (bank_axi_rdata),
        .m_axi_rresp         (bank_axi_rresp),
        .m_axi_rlast         (bank_axi_rlast),
        .m_axi_rvalid        (single_axi_rvalid),
        .m_axi_rready        (single_axi_rready),
        .m_axi_awready       (single_axi_awready),
        .m_axi_awid          (single_axi_awid),
        .m_axi_awaddr        (single_axi_awaddr),
        .m_axi_awlen         (single_axi_awlen),
        .m_axi_awsize        (single_axi_awsize),
        .m_axi_awburst       (single_axi_awburst),
        .m_axi_awcache       (single_axi_awcache),
        .m_axi_awprot        (single_axi_awprot),
        .m_axi_awvalid       (single_axi_awvalid),
        .m_axi_wready        (single_axi_wready),
        .m_axi_wdata         (single_axi_wdata),
        .m_axi_wstrb         (single_axi_wstrb),
        .m_axi_wlast         (single_axi_wlast),
        .m_axi_wvalid        (single_axi_wvalid),
        .m_axi_bid           (bank_axi_bid),
        .m_axi_bresp         (bank_axi_bresp),
        .m_axi_bvalid        (single_axi_bvalid),
        .m_axi_bready        (single_axi_bready)
    );
    localparam MERGE_PORTS  = 2;
    wire [MERGE_PORTS*L2_ID_WIDTH-1:0]        merge_arid;
    wire [MERGE_PORTS*D_ADDR_WIDTH-1:0]       merge_araddr;
    wire [MERGE_PORTS*AXI_LEN_WIDTH-1:0]      merge_arlen;
    wire [MERGE_PORTS*3-1:0]                  merge_arsize;
    wire [MERGE_PORTS*2-1:0]                  merge_arburst;
    wire [MERGE_PORTS*4-1:0]                  merge_arcache;
    wire [MERGE_PORTS*3-1:0]                  merge_arprot;
    wire [MERGE_PORTS-1:0]                    merge_arvalid;
    wire [MERGE_PORTS-1:0]                    merge_arready;
    wire [MERGE_PORTS-1:0]                    merge_rvalid;
    wire [MERGE_PORTS-1:0]                    merge_rready;
    wire [MERGE_PORTS*L2_ID_WIDTH-1:0]        merge_awid;
    wire [MERGE_PORTS*D_ADDR_WIDTH-1:0]       merge_awaddr;
    wire [MERGE_PORTS*AXI_LEN_WIDTH-1:0]      merge_awlen;
    wire [MERGE_PORTS*3-1:0]                  merge_awsize;
    wire [MERGE_PORTS*2-1:0]                  merge_awburst;
    wire [MERGE_PORTS*4-1:0]                  merge_awcache;
    wire [MERGE_PORTS*3-1:0]                  merge_awprot;
    wire [MERGE_PORTS-1:0]                    merge_awvalid;
    wire [MERGE_PORTS-1:0]                    merge_awready;
    wire [MERGE_PORTS*D_MM_BUS_SIZE_BITS-1:0] merge_wdata;
    wire [MERGE_PORTS*STROBE_WIDTH-1:0]       merge_wstrb;
    wire [MERGE_PORTS-1:0]                    merge_wlast;
    wire [MERGE_PORTS-1:0]                    merge_wvalid;
    wire [MERGE_PORTS-1:0]                    merge_wready;
    wire [MERGE_PORTS-1:0]                    merge_bvalid;
    wire [MERGE_PORTS-1:0]                    merge_bready;
    assign merge_arid    = {bypass_axi_arid,    single_axi_arid};
    assign merge_araddr  = {bypass_axi_araddr,  single_axi_araddr};
    assign merge_arlen   = {bypass_axi_arlen,   single_axi_arlen};
    assign merge_arsize  = {bypass_axi_arsize,  single_axi_arsize};
    assign merge_arburst = {bypass_axi_arburst, single_axi_arburst};
    assign merge_arcache = {bypass_axi_arcache, single_axi_arcache};
    assign merge_arprot  = {bypass_axi_arprot,  single_axi_arprot};
    assign merge_arvalid = {bypass_axi_arvalid, single_axi_arvalid};
    assign merge_rready  = {bypass_axi_rready,  single_axi_rready};
    assign merge_awid    = {bypass_axi_awid,    single_axi_awid};
    assign merge_awaddr  = {bypass_axi_awaddr,  single_axi_awaddr};
    assign merge_awlen   = {bypass_axi_awlen,   single_axi_awlen};
    assign merge_awsize  = {bypass_axi_awsize,  single_axi_awsize};
    assign merge_awburst = {bypass_axi_awburst, single_axi_awburst};
    assign merge_awcache = {bypass_axi_awcache, single_axi_awcache};
    assign merge_awprot  = {bypass_axi_awprot,  single_axi_awprot};
    assign merge_awvalid = {bypass_axi_awvalid, single_axi_awvalid};
    assign merge_wdata   = {bypass_axi_wdata,   single_axi_wdata};
    assign merge_wstrb   = {bypass_axi_wstrb,   single_axi_wstrb};
    assign merge_wlast   = {bypass_axi_wlast,   single_axi_wlast};
    assign merge_wvalid  = {bypass_axi_wvalid,  single_axi_wvalid};
    assign merge_bready  = {bypass_axi_bready,  single_axi_bready};
    assign single_axi_arready = merge_arready[0];
    assign single_axi_rvalid  = merge_rvalid[0];
    assign single_axi_awready = merge_awready[0];
    assign single_axi_wready  = merge_wready[0];
    assign single_axi_bvalid  = merge_bvalid[0];
    assign bypass_axi_arready = merge_arready[1];
    assign bypass_axi_rvalid  = merge_rvalid[1];
    assign bypass_axi_awready = merge_awready[1];
    assign bypass_axi_wready  = merge_wready[1];
    assign bypass_axi_bvalid  = merge_bvalid[1];
    l2_bank_axi_merge #(
        .BANKS              (MERGE_PORTS),
        .ID_WIDTH           (L2_ID_WIDTH),
        .ADDR_WIDTH         (D_ADDR_WIDTH),
        .DATA_WIDTH         (D_MM_BUS_SIZE_BITS),
        .READ_OUT_ID_WIDTH  (D_AXI_READ_ADDR_BITS),
        .WRITE_OUT_ID_WIDTH (D_AXI_WRITE_ADDR_BITS)
    ) u_axi_merge (
        .clk           (clk),
        .rst           (rst),
        .bank_arid     (merge_arid),
        .bank_araddr   (merge_araddr),
        .bank_arlen    (merge_arlen),
        .bank_arsize   (merge_arsize),
        .bank_arburst  (merge_arburst),
        .bank_arcache  (merge_arcache),
        .bank_arprot   (merge_arprot),
        .bank_arvalid  (merge_arvalid),
        .bank_arready  (merge_arready),
        .bank_rid      (bank_axi_rid),
        .bank_rdata    (bank_axi_rdata),
        .bank_rresp    (bank_axi_rresp),
        .bank_rlast    (bank_axi_rlast),
        .bank_rvalid   (merge_rvalid),
        .bank_rready   (merge_rready),
        .bank_awid     (merge_awid),
        .bank_awaddr   (merge_awaddr),
        .bank_awlen    (merge_awlen),
        .bank_awsize   (merge_awsize),
        .bank_awburst  (merge_awburst),
        .bank_awcache  (merge_awcache),
        .bank_awprot   (merge_awprot),
        .bank_awvalid  (merge_awvalid),
        .bank_awready  (merge_awready),
        .bank_wdata    (merge_wdata),
        .bank_wstrb    (merge_wstrb),
        .bank_wlast    (merge_wlast),
        .bank_wvalid   (merge_wvalid),
        .bank_wready   (merge_wready),
        .bank_bid      (bank_axi_bid),
        .bank_bresp    (bank_axi_bresp),
        .bank_bvalid   (merge_bvalid),
        .bank_bready   (merge_bready),
        .m_axi_arready (axi_arready),
        .m_axi_arid    (axi_arid),
        .m_axi_araddr  (axi_araddr),
        .m_axi_arlen   (axi_read_len),
        .m_axi_arsize  (axi_arsize),
        .m_axi_arburst (axi_arburst),
        .m_axi_arcache (axi_arcache),
        .m_axi_arprot  (axi_arprot),
        .m_axi_arvalid (axi_arvalid),
        .m_axi_rid     (axi_rid),
        .m_axi_rdata   (axi_rdata),
        .m_axi_rresp   (axi_rres),
        .m_axi_rlast   (axi_rlast),
        .m_axi_rvalid  (axi_rvalid),
        .m_axi_rready  (axi_rready),
        .m_axi_awready (axi_wr_arready),
        .m_axi_awid    (axi_wr_arid),
        .m_axi_awaddr  (axi_wr_araddr),
        .m_axi_awlen   (axi_write_len),
        .m_axi_awsize  (axi_wr_arsize),
        .m_axi_awburst (axi_wr_arburst),
        .m_axi_awcache (axi_wr_arcache),
        .m_axi_awprot  (axi_wr_arprot),
        .m_axi_awvalid (axi_wr_arvalid),
        .m_axi_wready  (axi_wr_d_ready),
        .m_axi_wid     (axi_wr_d_id),
        .m_axi_wdata   (axi_wr_d_data),
        .m_axi_wstrb   (axi_wr_strobe),
        .m_axi_wlast   (axi_wr_d_last),
        .m_axi_wvalid  (axi_wr_d_valid),
        .m_axi_bid     (axi_wr_res_addr_id),
        .m_axi_bresp   (axi_wr_res_error_info),
        .m_axi_bvalid  (axi_wr_res_valid),
        .m_axi_bready  (axi_wr_res_ready)
    );
    assign axi_arlen     = axi_read_len[D_ARLEN-1:0];
    assign axi_wr_arlen  = axi_write_len[D_ARLEN-1:0];
    assign axi_arlock    = 1'b0;
    assign axi_arqos     = 4'd0;
    assign axi_wr_arlock = 1'b0;
    assign axi_wr_arqos  = 4'd0;
`ifndef SYNTHESIS
    assign pf_train_probe = u_cache.u_dcache.bank_train_valid;
    assign pf_hint_probe  = u_cache.u_dcache.pf_hint_valid & u_cache.u_dcache.pf_hint_ready;
`else
    assign pf_train_probe = {NUM_BANKS{1'b0}};
    assign pf_hint_probe  = {NUM_BANKS{1'b0}};
`endif
    l2_doc_perf_counters #(
        .HIT_MAX_LATENCY   (PERF_HIT_MAX_LATENCY),
        .STOP_AFTER_LOADS  (PERF_STOP_AFTER_LOADS),
        .IDX_BITS          (D_IDX_BITS),
        .NUM_BANKS         (NUM_BANKS),
        .PORTS             (NUM_BANKS),
        .CYC_WIDTH         (PERF_CYC_WIDTH),
        .COUNT_WIDTH       (PERF_COUNT_WIDTH),
        .LINE_BYTES        (D_CACHE_LINE),
        .PACKET_ADDR_WIDTH (L2_PACKET_ADDR_WIDTH),
        .MASTER_ID_WIDTH   (L2_MASTER_ID_WIDTH),
        .ID_WIDTH          (L2_ID_WIDTH)
    ) u_perf (
        .clk                 (clk),
        .rst                 (rst),
        .valid_cpu           (valid_cpu),
        .rd_wr_cpu           (rd_wr_cpu),
        .idx_from_cpu        (idx_from_cpu),
        .answer_valid        (final_r_cache_hit_from_sheduler),
        .answer_is_write_ack (final_r_hit_rd_wr_from_sheduler),
        .answer_idx          (final_r_idx_from_sheduler),
        .request_valid       (l2_request_valid),
        .request_ready       (l2_request_ready),
        .request_packet      (l2_request_packet),
        .request_nc          (l2_request_nc),
        .response_valid      (l2_response_valid),
        .response_ready      (l2_response_ready),
        .response_data       (l2_response_packet),
        .pf_train_valid      (pf_train_probe),
        .pf_hint_taken       (pf_hint_probe),
        .run_cycles          (perf_run_cycles),
        .loads_sent          (perf_loads_sent),
        .stores_sent         (perf_stores_sent),
        .loads_done          (perf_loads_done),
        .stores_done         (perf_stores_done),
        .loads_fast          (perf_loads_fast),
        .loads_slow          (perf_loads_slow),
        .load_latency_sum    (perf_load_latency_sum),
        .load_latency_max    (perf_load_latency_max),
        .l2_reads            (perf_l2_reads),
        .l2_writes           (perf_l2_writes),
        .l2_nc_reads         (perf_l2_nc_reads),
        .l2_lat_count        (perf_l2_lat_count),
        .l2_lat_min          (perf_l2_lat_min),
        .l2_lat_max          (perf_l2_lat_max),
        .l2_lat_sum          (perf_l2_lat_sum),
        .pf_train_records    (perf_pf_train_records),
        .pf_hints_taken      (perf_pf_hints_taken),
        .frozen              (perf_frozen)
    );
`ifndef SYNTHESIS
    l2_doc_perf_print #(
        .PRINT_PERIOD (PERF_PRINT_PERIOD),
        .CYC_WIDTH    (PERF_CYC_WIDTH),
        .COUNT_WIDTH  (PERF_COUNT_WIDTH)
    ) u_perf_print (
        .clk              (clk),
        .rst              (rst),
        .run_cycles       (perf_run_cycles),
        .loads_sent       (perf_loads_sent),
        .stores_sent      (perf_stores_sent),
        .loads_done       (perf_loads_done),
        .stores_done      (perf_stores_done),
        .loads_fast       (perf_loads_fast),
        .loads_slow       (perf_loads_slow),
        .load_latency_sum (perf_load_latency_sum),
        .load_latency_max (perf_load_latency_max),
        .l2_reads         (perf_l2_reads),
        .l2_writes        (perf_l2_writes),
        .l2_nc_reads      (perf_l2_nc_reads),
        .l2_lat_count     (perf_l2_lat_count),
        .l2_lat_min       (perf_l2_lat_min),
        .l2_lat_max       (perf_l2_lat_max),
        .l2_lat_sum       (perf_l2_lat_sum),
        .pf_train_records (perf_pf_train_records),
        .pf_hints_taken   (perf_pf_hints_taken),
        .frozen           (perf_frozen)
    );
`ifdef NCF_UART_PRINT
    l2_doc_uart_print #(
        .UART_ADDR (64'h10001000),
        .PF_ON     (ENABLE_PF)
    ) u_uart_print (
        .clk       (clk),
        .rst       (rst),
        .valid     (valid_cpu),
        .cacheable (cachable),
        .is_write  (rd_wr_cpu),
        .addr      (PC_from_cpu),
        .data      (data_from_cpu)
    );
`endif
`endif
endmodule
`default_nettype wire
`endif
