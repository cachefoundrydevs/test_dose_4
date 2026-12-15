// ============================================================================
// tb_coremark_trace.v - replays a CoreMark data-access trace (from an ISA simulator) into the D-cache SoC wrapper
// ============================================================================
// IN SIMPLE WORDS
//   CoreMark was run on the Spike ISA simulator; every load and store it made (address, size, data, PC) is in trace.txt
//   (tools/spike2trace.pl). This bench plays the part of the core's load/store unit: it sends those accesses, in
//   program order, to dcache_v7_v14_compat (the cache + four dummy L2 banks + AXI merge, L2 line model on) and checks
//   EVERY answer:
//     - it must carry the idx of a request that is waiting (an answer for an idx with nothing waiting = EXTRA ANSWER)
//     - load answer for a load, store acknowledge for a store
//     - a load's data must equal the value the ISA simulator loaded (low bytes of the access; the cache zero-extends)
//   Up to MAX_INFLIGHT requests are in flight (one idx each, an idx is reused only after its answer), and the bench
//   obeys stop. If no answer comes for HANG_CYCLES cycles while requests wait, it prints them and fails.
//   The hit monitor (l1d_hit_monitor) runs beside it: per-request hit / victim-cache hit / merged / miss counts.
//   The ROM image (rom_image.hex) is loaded by the dummy L2 line memory; the SRAM starts at zero, as on the hardware.
//
// DEFINES: MAX_INFLIGHT (8), L2LAT (7), PF (1 = prefetcher built), HANG_CYCLES (20000), MAX_CYCLES (50000000)
// RESULT: "TEST PASSED" or "TEST FAILED" with the error count; the monitor report in v8_hit_miss_report.txt
// ============================================================================
`timescale 1ns/1ps
module tb_coremark_trace;
`ifdef MAX_INFLIGHT
    localparam INFLIGHT_LIMIT = `MAX_INFLIGHT;
`else
    localparam INFLIGHT_LIMIT = 8;
`endif
`ifdef L2LAT
    localparam L2_LAT = `L2LAT;
`else
    localparam L2_LAT = 7;
`endif
`ifdef PF
    localparam PF_ON = `PF;
`else
    localparam PF_ON = 1;
`endif
`ifdef HANG_CYCLES
    localparam HANG_LIMIT = `HANG_CYCLES;
`else
    localparam HANG_LIMIT = 20000;
`endif
`ifdef MAX_CYCLES
    localparam CYCLE_LIMIT = `MAX_CYCLES;
`else
    localparam CYCLE_LIMIT = 50000000;
`endif
    localparam ADDR_WIDTH    = 64;                       // byte address, 64 bits
    localparam WDW           = 64;                       // CPU data, 64 bits
    localparam LINE          = 64;                       // cache line, 64 bytes
    localparam AXI_DW        = 128;                      // AXI data, 128 bits
    localparam BEAT_B        = AXI_DW / 8;               // 16 bytes per beat
    localparam ARLEN_W       = LINE / BEAT_B - 1;        // 3 bits of AxLEN on the old SoC pins
    localparam RID_W         = 6;                        // AXI read id, 6 bits
    localparam WID_W         = 9;                        // AXI write id, 9 bits
    localparam IDX_W         = 3;                        // LSU index, 3 bits
    localparam NIDX          = (1 << IDX_W);             // 8 request numbers
    localparam MEM_BITS      = 20;                       // AXI model memory (non-cacheable accesses only), 1 MB

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg                   valid_cpu = 0, cachable = 1, rd_wr_cpu = 0;
    reg  [1:0]            mem_size_cpu = 0;
    reg  [IDX_W-1:0]      idx_from_cpu = 0;
    reg  [ADDR_WIDTH-1:0] PC_from_cpu = 0;
    reg  [63:0]           inst_pc = 0;
    reg  [WDW-1:0]        data_from_cpu = 0;
    wire                  stop, clean_complete, flush_complete, mem_err;
    wire                  r_valid, r_rdwr;
    wire [1:0]            r_size, r_mid;
    wire [IDX_W-1:0]      r_idx;
    wire [WDW-1:0]        r_data;
    wire                  axi_arvalid, axi_arready, axi_arlock, axi_rvalid, axi_rlast, axi_rready;
    wire [ADDR_WIDTH-1:0] axi_araddr;
    wire [RID_W-1:0]      axi_arid, axi_rid;
    wire [ARLEN_W-1:0]    axi_arlen, axi_wr_arlen;
    wire [2:0]            axi_arsize, axi_arprot, axi_wr_arsize, axi_wr_arprot;
    wire [1:0]            axi_arburst, axi_wr_arburst, axi_rres, axi_wr_res_error_info;
    wire [3:0]            axi_arcache, axi_arqos, axi_wr_arcache, axi_wr_arqos;
    wire [AXI_DW-1:0]     axi_rdata, axi_wr_d_data;
    wire                  axi_wr_arvalid, axi_wr_arready, axi_wr_arlock, axi_wr_d_valid, axi_wr_d_last, axi_wr_d_ready;
    wire                  axi_wr_res_valid, axi_wr_res_ready;
    wire [ADDR_WIDTH-1:0] axi_wr_araddr;
    wire [WID_W-1:0]      axi_wr_arid, axi_wr_d_id, axi_wr_res_addr_id;
    wire [BEAT_B-1:0]     axi_wr_strobe;

    dcache_v7_v14_compat #(.L2_MODEL(1), .L2_LATENCY(L2_LAT), .ENABLE_PF(PF_ON), .PERF_PRINT_PERIOD(0)) dut (
        .clk(clk), .rst(rst), .flush(1'b0), .clean(1'b0),
        .valid_cpu(valid_cpu), .cachable(cachable), .rd_wr_cpu(rd_wr_cpu), .mem_size_cpu(mem_size_cpu),
        .master_id_from_cpu(2'd0), .idx_from_cpu(idx_from_cpu), .PC_from_cpu(PC_from_cpu),
        .inst_pc_from_cpu(inst_pc), .data_from_cpu(data_from_cpu),
        .axi_arvalid(axi_arvalid), .axi_araddr(axi_araddr), .axi_arid(axi_arid), .axi_arlen(axi_arlen),
        .axi_arsize(axi_arsize), .axi_arburst(axi_arburst), .axi_arlock(axi_arlock), .axi_arcache(axi_arcache),
        .axi_arprot(axi_arprot), .axi_arqos(axi_arqos), .axi_arready(axi_arready),
        .axi_rvalid(axi_rvalid), .axi_rdata(axi_rdata), .axi_rid(axi_rid), .axi_rres(axi_rres), .axi_rlast(axi_rlast),
        .axi_rready(axi_rready),
        .axi_wr_arvalid(axi_wr_arvalid), .axi_wr_araddr(axi_wr_araddr), .axi_wr_arid(axi_wr_arid), .axi_wr_arlen(axi_wr_arlen),
        .axi_wr_arsize(axi_wr_arsize), .axi_wr_arburst(axi_wr_arburst), .axi_wr_arlock(axi_wr_arlock),
        .axi_wr_arcache(axi_wr_arcache), .axi_wr_arprot(axi_wr_arprot), .axi_wr_arqos(axi_wr_arqos),
        .axi_wr_arready(axi_wr_arready),
        .axi_wr_d_valid(axi_wr_d_valid), .axi_wr_d_last(axi_wr_d_last), .axi_wr_d_data(axi_wr_d_data),
        .axi_wr_d_id(axi_wr_d_id), .axi_wr_strobe(axi_wr_strobe), .axi_wr_d_ready(axi_wr_d_ready),
        .axi_wr_res_valid(axi_wr_res_valid), .axi_wr_res_error_info(axi_wr_res_error_info),
        .axi_wr_res_addr_id(axi_wr_res_addr_id), .axi_wr_res_ready(axi_wr_res_ready),
        .stop(stop), .read_enable_from_lsu(1'b1), .clean_complete(clean_complete),
        .flush_complete(flush_complete), .mem_err(mem_err),
        .final_r_cache_hit_from_sheduler(r_valid), .final_r_hit_rd_wr_from_sheduler(r_rdwr),
        .final_r_mem_size_from_sheduler(r_size), .final_r_master_id_from_sheduler(r_mid),
        .final_r_idx_from_sheduler(r_idx), .final_r_data_from_sheduler(r_data)
    );

    // non-cacheable accesses (the UART stores) end at an AXI memory model
    wire [WID_W-1:0] mem_rid;
    assign axi_rid = mem_rid[RID_W-1:0];
    axi_mem_model #(.ID_W(WID_W), .ADDR_WIDTH(ADDR_WIDTH), .DATA_W(AXI_DW), .MEM_BITS(MEM_BITS), .LAT(8), .READY_PCT(100),
                    .SEED(7), .SHARED_PCT(0), .LINE_BYTES(LINE), .HOLD_N(1)) u_mem (
        .clk(clk), .rst(rst),
        .awid(axi_wr_arid), .awaddr(axi_wr_araddr), .awlen({{(8-ARLEN_W){1'b0}}, axi_wr_arlen}), .awsize(axi_wr_arsize),
        .awvalid(axi_wr_arvalid), .awready(axi_wr_arready),
        .wdata(axi_wr_d_data), .wstrb(axi_wr_strobe), .wlast(axi_wr_d_last), .wvalid(axi_wr_d_valid), .wready(axi_wr_d_ready),
        .bid(axi_wr_res_addr_id), .bresp(axi_wr_res_error_info), .bvalid(axi_wr_res_valid), .bready(axi_wr_res_ready),
        .arid({{(WID_W-RID_W){1'b0}}, axi_arid}), .araddr(axi_araddr), .arlen({{(8-ARLEN_W){1'b0}}, axi_arlen}),
        .arsize(axi_arsize), .aruser(1'b0), .sh_mode(2'd1), .arvalid(axi_arvalid), .arready(axi_arready),
        .rid(mem_rid), .rdata(axi_rdata), .rresp(axi_rres), .rlast(axi_rlast), .ruser(), .rvalid(axi_rvalid),
        .rready(axi_rready),
        .hold_v(1'b0), .hold_a({ADDR_WIDTH{1'b0}}), .r_busy(), .r_line(),
        .bd_valid(1'b0), .bd_addr({ADDR_WIDTH{1'b0}}), .bd_data({(LINE*8){1'b0}}),
        .rdone_valid(), .rdone_line(), .rdone_unique()
    );

    // ---- hit monitor: Stage 2 of the four banks (test-only view by hierarchical reference) ----
    localparam MON_BANKS = 4, MON_SEAT_W = 3, MON_ACT_W = 3;
`ifdef MON_MARK_ADDR
    localparam [63:0] MON_MARK = `MON_MARK_ADDR;    // marker word of the hit monitor (other memory map)
`else
    localparam [63:0] MON_MARK = 64'h0000_0000_0003_FFC0;
`endif
    wire [MON_BANKS-1:0]            mon_live, mon_cacheable, mon_store, mon_hit, mon_mshr_hit, mon_vc_hit;
    wire [MON_BANKS-1:0]            mon_rsp_valid, mon_action_valid, mon_lsu_pf, mon_mshr_allocate;
    wire [MON_BANKS*MON_ACT_W-1:0]  mon_action_code;
    wire [MON_BANKS*MON_SEAT_W-1:0] mon_seat;
    genvar mon_bank_idx;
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
            assign mon_action_code[mon_bank_idx*MON_ACT_W +: MON_ACT_W] = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_action_code;
            assign mon_seat[mon_bank_idx*MON_SEAT_W +: MON_SEAT_W]      = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_seat;
            assign mon_lsu_pf[mon_bank_idx]        = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.s2_lsu_pf;
            assign mon_mshr_allocate[mon_bank_idx] = dut.u_cache.u_dcache.g_bank[mon_bank_idx].u_bank.u_bank_s2.mshr_allocate;
        end
    endgenerate
    l1d_hit_monitor #(.BANKS(MON_BANKS), .SEAT_W(MON_SEAT_W), .ACTION_W(MON_ACT_W), .IDX_W(IDX_W), .TRACE_LIMIT(0), .MARK_ADDR(MON_MARK)) u_hit_monitor (
        .clk(clk), .rst(rst),
        .cpu_valid(valid_cpu), .cpu_is_store(rd_wr_cpu), .cpu_cacheable(cachable), .cpu_addr(PC_from_cpu), .cpu_data(data_from_cpu),
        .cpu_idx(idx_from_cpu), .cpu_pc(inst_pc), .rsp_valid(r_valid), .rsp_idx(r_idx),
        .rsp_is_write(r_rdwr), .rsp_data(r_data), .cpu_size(mem_size_cpu),
        .s2_live(mon_live), .s2_cacheable(mon_cacheable), .s2_store(mon_store), .s2_hit(mon_hit),
        .mshr_hit(mon_mshr_hit), .vc_hit(mon_vc_hit), .s2_rsp_valid(mon_rsp_valid), .s2_action_valid(mon_action_valid),
        .s2_action_code(mon_action_code), .s2_seat(mon_seat), .s2_lsu_pf(mon_lsu_pf), .mshr_allocate(mon_mshr_allocate)
    );

    // ---- the trace ----
    integer       trace_fd, scan_count;
    reg  [7:0]    op_kind;                               // "L" or "S"
    reg  [63:0]   op_addr, op_data, op_pc;
    integer       op_size, op_cacheable, op_check;
    reg           op_ready;                              // an access is read and waits to be sent
    reg           trace_done;                            // end of the trace file
    task read_next_op;
        begin
            scan_count = $fscanf(trace_fd, "%c %h %d %h %h %d %d\n", op_kind, op_addr, op_size, op_data, op_pc, op_cacheable, op_check);
            if (scan_count != 7) begin op_ready = 1'b0; trace_done = 1'b1; end
            else op_ready = 1'b1;
        end
    endtask

    // ---- requests in flight, one per idx ----
    reg           out_valid [0:NIDX-1];
    reg           out_store [0:NIDX-1];
    reg  [1:0]    out_size  [0:NIDX-1];
    reg  [63:0]   out_addr  [0:NIDX-1];
    reg  [63:0]   out_pc    [0:NIDX-1];
    reg  [63:0]   out_exp   [0:NIDX-1];
    reg           out_check [0:NIDX-1];
    integer       out_number[0:NIDX-1];
    integer       in_flight, sent, answered, loads_checked, errors, cycle, last_answer_cycle, slot, next_idx, found;
    reg  [IDX_W-1:0] free_idx;

    function [63:0] size_mask;
        input [1:0] size;
        begin
            size_mask = (size == 2'd3) ? 64'hFFFF_FFFF_FFFF_FFFF : ((64'd1 << (8 << size)) - 64'd1);
        end
    endfunction

    initial begin
        for (slot = 0; slot < NIDX; slot = slot + 1) out_valid[slot] = 1'b0;
        in_flight = 0; sent = 0; answered = 0; loads_checked = 0; errors = 0; cycle = 0; last_answer_cycle = 0; next_idx = 0;
        trace_done = 1'b0; op_ready = 1'b0;
        trace_fd = $fopen("trace.txt", "r");
        if (trace_fd == 0) begin $display("TEST FAILED: trace.txt not found"); $finish; end
        read_next_op;
        repeat (20) @(posedge clk);
        rst <= 1'b0;
    end

    always @(posedge clk) begin
        if (!rst) begin
            cycle <= cycle + 1;
            // ---- answers ----
            if (r_valid) begin
                answered <= answered + 1;
                last_answer_cycle <= cycle;
                if (!out_valid[r_idx]) begin
                    errors = errors + 1;
                    $display("ERROR EXTRA ANSWER: cycle %0d idx %0d (%s, data 0x%h): no request with this idx is waiting",
                             cycle, r_idx, r_rdwr ? "store-ack" : "load", r_data);
                end else begin
                    if (r_rdwr != out_store[r_idx]) begin
                        errors = errors + 1;
                        $display("ERROR KIND: cycle %0d idx %0d answered as %s, request #%0d was a %s at 0x%0h pc 0x%0h",
                                 cycle, r_idx, r_rdwr ? "store-ack" : "load", out_number[r_idx], out_store[r_idx] ? "STORE" : "LOAD",
                                 out_addr[r_idx], out_pc[r_idx]);
                    end else if (!out_store[r_idx] && out_check[r_idx]) begin
                        loads_checked = loads_checked + 1;
                        if ((r_data & size_mask(out_size[r_idx])) != (out_exp[r_idx] & size_mask(out_size[r_idx]))) begin
                            errors = errors + 1;
                            $display("ERROR DATA: cycle %0d request #%0d LOAD 0x%0h size %0d pc 0x%0h: got 0x%h expected 0x%h",
                                     cycle, out_number[r_idx], out_addr[r_idx], out_size[r_idx], out_pc[r_idx],
                                     r_data & size_mask(out_size[r_idx]), out_exp[r_idx] & size_mask(out_size[r_idx]));
                        end
                    end
                    out_valid[r_idx] = 1'b0;
                    in_flight = in_flight - 1;
                end
            end
            // ---- send the next access (program order) ----
            valid_cpu <= 1'b0;
            found = 0;
            for (slot = 0; slot < NIDX; slot = slot + 1)
                if (!found && !out_valid[(next_idx + slot) % NIDX]) begin found = 1; free_idx = (next_idx + slot) % NIDX; end
            if (op_ready && !stop && found && in_flight < INFLIGHT_LIMIT) begin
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
                out_exp[free_idx]    = op_data;
                out_check[free_idx]  = (op_check != 0);
                out_number[free_idx] = sent;
                in_flight = in_flight + 1;
                sent <= sent + 1;
                next_idx = (free_idx + 1) % NIDX;
                if ((sent + 1) % 20000 == 0) $display("progress: %0d accesses sent at cycle %0d", sent + 1, cycle);
                read_next_op;
            end
            // ---- end / hang / limit ----
            if (trace_done && !op_ready && in_flight == 0 && cycle > last_answer_cycle + 200) begin
                $display("summary: %0d accesses sent, %0d answers, %0d loads checked against the ISA simulator, %0d cycles", sent, answered, loads_checked, cycle);
                if (errors == 0 && answered == sent) $display("TEST PASSED");
                else $display("TEST FAILED: %0d errors, %0d sent, %0d answered", errors, sent, answered);
                $finish;
            end
            if (in_flight > 0 && cycle > last_answer_cycle + HANG_LIMIT) begin
                $display("ERROR HANG: no answer for %0d cycles at cycle %0d; %0d requests waiting:", HANG_LIMIT, cycle, in_flight);
                for (slot = 0; slot < NIDX; slot = slot + 1)
                    if (out_valid[slot])
                        $display("  idx %0d request #%0d %s addr 0x%0h size %0d pc 0x%0h", slot, out_number[slot],
                                 out_store[slot] ? "STORE" : "LOAD", out_addr[slot], out_size[slot], out_pc[slot]);
                $display("summary: %0d accesses sent, %0d answers, %0d loads checked", sent, answered, loads_checked);
                $display("TEST FAILED: hang (%0d errors before it)", errors);
                $finish;
            end
            if (cycle >= CYCLE_LIMIT) begin
                $display("TEST FAILED: cycle limit %0d reached (%0d sent, %0d answered)", CYCLE_LIMIT, sent, answered);
                $finish;
            end
        end
    end
endmodule
