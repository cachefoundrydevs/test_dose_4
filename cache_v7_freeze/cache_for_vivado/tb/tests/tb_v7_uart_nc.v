`timescale 1ns/1ps
// ============================================================================
// tb_v7_uart_nc.v  (test bench, test side only)  -  a 16550-style UART at 0x1000_1000, reached with NON-CACHEABLE
//                                                    loads and stores through the whole SoC wrapper
// ============================================================================
// IN SIMPLE WORDS
//   The CPU talks to the UART with cachable = 0 loads and stores to 0x1000_1000 .. 0x1000_1017 (registers 4 bytes apart:
//   THR/RBR +0x00, IER/DLM +0x04, FCR +0x08, LCR +0x0C, MCR +0x10, LSR +0x14). This bench drives the SoC pins of
//   dcache_v7_v14_compat (l1d_top_single_port + four dummy L2 banks + AXI merge, all as in the real build) and checks
//   on the ONE AXI master port that every UART access:
//     - goes out on the bus (never served from the cache, never a line burst, never merged): one AR / AW per access,
//       len 0, size = access size, exact address, INCR, lock 0, AxCACHE 0000 (device);
//     - carries the right strobes and data bytes (byte lane = address bits [3:0] of the 128-bit beat);
//     - appears on the bus in PROGRAM ORDER (the list of UART accesses seen on AXI must equal the list the CPU issued);
//     - returns the right load data (LSR, and a receive register that gives a new byte on every read).
//   Cacheable traffic runs at the same time (part E) and is checked against a reference memory as in tb_v7_compat_soc.
//
// AXI SIDE
//   axi_mem_model (tb/common) answers every access. Its memory is indexed with address bits [19:0], so the UART
//   registers live at model bytes 0x01000 .. 0x01017 (no cacheable address of this bench uses them). The bench sets
//   LSR = 0x60 (transmitter empty) and, at each AR of the receive register, loads the next receive byte into the model
//   (0xA0, 0xA1, ...), so a read has a side effect like a real RBR.
//
// PARTS
//   A  UART init as a driver does it: LCR = 0x83 (divisor latch), DLL, DLM, LCR = 0x03 (word store), FCR, IER, MCR;
//      LSR byte load (0x60) and LSR word load.
//   B  print "Hello, UART!\n": for each character poll LSR (load, wait for the answer), then store the character.
//   C  burst: 24 characters stored back to back without waiting (more than the 2 NC places per bank: the ordering case).
//   D  receive burst: 12 loads of RBR back to back without waiting; each must get the byte of its program position.
//   E  NOPS random operations: cacheable loads / stores (reference memory) mixed with UART character stores.
//   F  clean: the AXI memory must equal the reference over the cacheable range.
//   At the end: the UART access list on AXI equals the issued list; one AXI read per UART load; mem_err = 0.
//
// OPTIONS (iverilog -D / xvlog -d): SEED=<n> (default 1), NOPS=<n> (default 1500), L2LAT=<n> (default 7),
//   L2M=<0|1> (dcache L2_MODEL, default 0; with 1 the cacheable range is served by the line model, the UART still
//   goes over AXI), VISHWA_UART_PRINT (also builds the wrapper's simulation UART print: characters appear in the log).
// Ends with "TEST PASSED" or "TEST FAILED".
// ============================================================================
module tb_v7_uart_nc;
`ifdef NOPS
    localparam N_OPS = `NOPS;
`else
    localparam N_OPS = 1500;
`endif
`ifdef SEED
    localparam SEED0 = `SEED;
`else
    localparam SEED0 = 1;
`endif
`ifdef L2LAT
    localparam L2_LAT = `L2LAT;
`else
    localparam L2_LAT = 7;
`endif
`ifdef L2M
    localparam L2_MODEL_SEL = `L2M;
`else
    localparam L2_MODEL_SEL = 0;
`endif
    localparam ADDR_WIDTH    = 64;                       // byte address, 64 bits
    localparam WDW           = 64;                       // CPU data, 64 bits
    localparam LINE          = 64;                       // cache line, 64 bytes
    localparam AXI_DW        = 128;                      // AXI data, 128 bits
    localparam BEAT_B        = AXI_DW / 8;               // 16 bytes per beat
    localparam ARLEN_W       = LINE / BEAT_B - 1;        // 3 bits of AxLEN on the old SoC pins
    localparam RID_W         = 6;                        // AXI read id, 6 bits
    localparam WID_W         = 9;                        // AXI write id, 9 bits
    localparam ROB_IDX_WIDTH = 3;                        // LSU index, 3 bits
    localparam NIDX          = (1 << ROB_IDX_WIDTH);     // 8 requests in flight at most
    localparam MEM_BITS      = 20;                       // AXI model memory, 1 MB (address bits [19:0])
    localparam [ADDR_WIDTH-1:0] RANGE_LO = 64'h0002_0000; // cacheable range of this bench
    localparam [ADDR_WIDTH-1:0] RANGE_HI = 64'h0003_FFFF;
    localparam NB         = 4;                           // L2 bank ports (address bits [7:6])
    localparam SETS_PB    = 64;                          // sets per bank
    localparam SET_STRIDE = NB * LINE;                   // next set of the same bank
    localparam TAG_STRIDE = NB * SETS_PB * LINE;         // same set, next tag
    localparam NT         = 7;                           // tags used (more than 4 ways: evictions)
    localparam NS         = 2;                           // sets used per bank
    // ---- the UART ----
    localparam [ADDR_WIDTH-1:0] UART_BASE = 64'h0000_0000_1000_1000;
    localparam [MEM_BITS-1:0]   UART_MEM  = UART_BASE[MEM_BITS-1:0];   // 0x01000: where the model keeps it
    localparam [7:0] OFF_THR = 8'h00, OFF_IER = 8'h04, OFF_FCR = 8'h08, OFF_LCR = 8'h0C, OFF_MCR = 8'h10, OFF_LSR = 8'h14;
    localparam [7:0] LSR_IDLE = 8'h60;                    // THR empty + transmitter empty
    localparam LOGN = 4096;                               // UART access log size

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;
    reg                      valid_cpu = 0, cachable = 1, rd_wr_cpu = 0;
    reg  [1:0]               mem_size_cpu = 0;
    reg  [1:0]               master_id_from_cpu = 0;
    reg  [ROB_IDX_WIDTH-1:0] idx_from_cpu = 0;
    reg  [ADDR_WIDTH-1:0]    PC_from_cpu = 0;
    reg  [WDW-1:0]           data_from_cpu = 0;
    reg                      read_enable_from_lsu = 1;
    reg                      clean = 0, flush = 0;
    wire                     stop, clean_complete, flush_complete, mem_err;
    wire                     r_valid, r_rdwr;
    wire [1:0]               r_size, r_mid;
    wire [ROB_IDX_WIDTH-1:0] r_idx;
    wire [WDW-1:0]           r_data;
    wire                     axi_arvalid, axi_arready, axi_arlock, axi_rvalid, axi_rlast, axi_rready;
    wire [ADDR_WIDTH-1:0]    axi_araddr;
    wire [RID_W-1:0]         axi_arid, axi_rid;
    wire [ARLEN_W-1:0]       axi_arlen, axi_wr_arlen;
    wire [2:0]               axi_arsize, axi_arprot, axi_wr_arsize, axi_wr_arprot;
    wire [1:0]               axi_arburst, axi_wr_arburst, axi_rres, axi_wr_res_error_info;
    wire [3:0]               axi_arcache, axi_arqos, axi_wr_arcache, axi_wr_arqos;
    wire [AXI_DW-1:0]        axi_rdata, axi_wr_d_data;
    wire                     axi_wr_arvalid, axi_wr_arready, axi_wr_arlock, axi_wr_d_valid, axi_wr_d_last, axi_wr_d_ready;
    wire                     axi_wr_res_valid, axi_wr_res_ready;
    wire [ADDR_WIDTH-1:0]    axi_wr_araddr;
    wire [WID_W-1:0]         axi_wr_arid, axi_wr_d_id, axi_wr_res_addr_id;
    wire [BEAT_B-1:0]        axi_wr_strobe;

    dcache_v7_v14_compat #(.L2_MODEL(L2_MODEL_SEL), .L2_LATENCY(L2_LAT)) dut (
        .clk(clk), .rst(rst), .flush(flush), .clean(clean),
        .valid_cpu(valid_cpu), .cachable(cachable), .rd_wr_cpu(rd_wr_cpu), .mem_size_cpu(mem_size_cpu),
        .master_id_from_cpu(master_id_from_cpu), .idx_from_cpu(idx_from_cpu), .PC_from_cpu(PC_from_cpu),
        .inst_pc_from_cpu(64'd0), .data_from_cpu(data_from_cpu),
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
        .stop(stop), .read_enable_from_lsu(read_enable_from_lsu), .clean_complete(clean_complete),
        .flush_complete(flush_complete), .mem_err(mem_err),
        .final_r_cache_hit_from_sheduler(r_valid), .final_r_hit_rd_wr_from_sheduler(r_rdwr),
        .final_r_mem_size_from_sheduler(r_size), .final_r_master_id_from_sheduler(r_mid),
        .final_r_idx_from_sheduler(r_idx), .final_r_data_from_sheduler(r_data)
    );

    wire [WID_W-1:0] mem_rid;
    assign axi_rid = mem_rid[RID_W-1:0];
    axi_mem_model #(.ID_W(WID_W), .ADDR_WIDTH(ADDR_WIDTH), .DATA_W(AXI_DW), .MEM_BITS(MEM_BITS), .LAT(8), .READY_PCT(70),
                    .SEED(SEED0 + 11), .SHARED_PCT(0), .LINE_BYTES(LINE), .HOLD_N(1)) u_mem (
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

    // ---- requests in flight (one per LSU index) ----
    reg [7:0]            ref_mem  [0:(1<<MEM_BITS)-1];   // reference of the cacheable range
    reg                  out_v    [0:NIDX-1];            // index in flight
    reg                  out_wr   [0:NIDX-1];            // store
    reg [1:0]            out_size [0:NIDX-1];            // access size
    reg [WDW-1:0]        out_exp  [0:NIDX-1];            // expected load data
    reg [ADDR_WIDTH-1:0] out_addr [0:NIDX-1];            // address
    reg                  out_rbr  [0:NIDX-1];            // load of the receive register (data known only at its AR)
    integer              out_rbr_k[0:NIDX-1];            // its position among the receive loads (program order)
    integer seed, i, errors, issued, answered, n_out;

    // ---- UART access lists: expected (program order) and seen on AXI ----
    reg                  exp_wr   [0:LOGN-1];
    reg [7:0]            exp_off  [0:LOGN-1];
    reg [1:0]            exp_size [0:LOGN-1];
    reg [WDW-1:0]        exp_data [0:LOGN-1];
    reg                  act_wr   [0:LOGN-1];
    reg [7:0]            act_off  [0:LOGN-1];
    reg [1:0]            act_size [0:LOGN-1];
    reg [WDW-1:0]        act_data [0:LOGN-1];
    integer n_exp, n_act, n_uart_loads, n_rbr_issued, n_rbr_ar, n_uart_ar, n_uart_aw;
    integer n_line_ar, n_line_aw;

    function [7:0] pattern;
        input integer a;
        begin
            pattern = (a * 37) ^ (a >> 7) ^ 8'h5A;
        end
    endfunction
    function [7:0] rx_byte;                              // the k-th byte the UART "receives"
        input integer k;
        begin
            rx_byte = 8'hA0 + k[7:0];
        end
    endfunction
    function [WDW-1:0] size_mask;
        input [1:0] size;
        begin
            size_mask = (size == 2'd3) ? {WDW{1'b1}} : ((64'd1 << (8 << size)) - 64'd1);
        end
    endfunction
    function [WDW-1:0] ref_read;
        input [ADDR_WIDTH-1:0] a;
        input [1:0]            size;
        integer k;
        begin
            ref_read = {WDW{1'b0}};
            for (k = 0; k < (1 << size); k = k + 1) ref_read[k*8 +: 8] = ref_mem[a[MEM_BITS-1:0] + k];
        end
    endfunction
    function is_uart_line;                               // address in the 64-byte line of the UART
        input [ADDR_WIDTH-1:0] a;
        begin
            is_uart_line = ((a & ~(LINE - 1)) == UART_BASE);
        end
    endfunction

    // ---- issue one request on the SoC pins (called at negedge, with a free index and stop = 0) ----
    integer free_idx;
    task pick_free;
        integer k;
        begin
            free_idx = -1;
            for (k = NIDX - 1; k >= 0; k = k - 1) if (!out_v[k]) free_idx = k;
        end
    endtask
    task drive;
        input              nc;
        input              wr;
        input [1:0]        size;
        input [ADDR_WIDTH-1:0] a;
        input [WDW-1:0]    wd;
        begin
            valid_cpu = 1'b1; cachable = !nc; rd_wr_cpu = wr; mem_size_cpu = size; master_id_from_cpu = 2'd0;
            idx_from_cpu = free_idx; PC_from_cpu = a; data_from_cpu = wd;
            out_v[free_idx] = 1'b1; out_wr[free_idx] = wr; out_size[free_idx] = size; out_addr[free_idx] = a;
            out_rbr[free_idx] = 1'b0;
            issued = issued + 1; n_out = n_out + 1;
        end
    endtask
    task issue_mem;                                      // cacheable access of the reference range
        input              wr;
        input [1:0]        size;
        input [ADDR_WIDTH-1:0] a;
        input [WDW-1:0]    wd;
        integer k;
        begin
            pick_free;
            drive(1'b0, wr, size, a, wd);
            if (wr) begin
                for (k = 0; k < (1 << size); k = k + 1) ref_mem[a[MEM_BITS-1:0] + k] = wd[k*8 +: 8];
                out_exp[free_idx] = {WDW{1'b0}};
            end else out_exp[free_idx] = ref_read(a, size);
        end
    endtask
    task issue_uart;                                     // non-cacheable access of a UART register
        input              wr;
        input [1:0]        size;
        input [7:0]        off;
        input [WDW-1:0]    wd;
        integer k;
        begin
            pick_free;
            drive(1'b1, wr, size, UART_BASE + off, wd);
            exp_wr[n_exp] = wr; exp_off[n_exp] = off; exp_size[n_exp] = size; exp_data[n_exp] = wd & size_mask(size);
            n_exp = n_exp + 1;
            if (!wr) begin
                n_uart_loads = n_uart_loads + 1;
                if (off == OFF_THR) begin                   // receive register: the value comes at its AR
                    out_rbr[free_idx] = 1'b1; out_rbr_k[free_idx] = n_rbr_issued; n_rbr_issued = n_rbr_issued + 1;
                    out_exp[free_idx] = {WDW{1'b0}};
                end else begin                              // other registers: what the model holds now
                    out_exp[free_idx] = {WDW{1'b0}};
                    for (k = 0; k < (1 << size); k = k + 1) out_exp[free_idx][k*8 +: 8] = u_mem.mem[UART_MEM + off + k];
                end
            end else out_exp[free_idx] = {WDW{1'b0}};
        end
    endtask
    task wait_slot;                                      // next negedge with a free index and no stop
        integer t;
        begin
            @(negedge clk);
            valid_cpu = 1'b0;
            t = 0;
            while ((stop || n_out >= NIDX) && t < 100000) begin @(negedge clk); t = t + 1; end
        end
    endtask
    task wait_drained;
        integer t;
        begin
            @(negedge clk);
            valid_cpu = 1'b0;
            t = 0;
            while (n_out != 0 && t < 200000) begin
                @(negedge clk);
                read_enable_from_lsu = (({$random(seed)} % 100) < 70);
                t = t + 1;
            end
            read_enable_from_lsu = 1'b1;
            if (n_out != 0) begin
                errors = errors + 1; $display("ERROR %0t: %0d requests never answered", $time, n_out);
            end
        end
    endtask
    task uart_and_wait;                                  // one UART access, then wait for its answer
        input              wr;
        input [1:0]        size;
        input [7:0]        off;
        input [WDW-1:0]    wd;
        begin
            wait_slot; issue_uart(wr, size, off, wd); wait_drained;
        end
    endtask

    // ---- answers ----
    reg [WDW-1:0] expect_now;
    always @(posedge clk) begin
        if (!rst && r_valid && read_enable_from_lsu) begin
            answered = answered + 1;
            if (!out_v[r_idx]) begin
                errors = errors + 1;
                $display("ERROR %0t: response for idx %0d which is not outstanding", $time, r_idx);
            end else begin
                if (r_rdwr !== out_wr[r_idx] || r_size !== out_size[r_idx] || r_mid !== 2'd0) begin
                    errors = errors + 1;
                    $display("ERROR %0t: idx %0d wrong rd_wr / size / master_id (%0d/%0d/%0d)", $time, r_idx, r_rdwr, r_size, r_mid);
                end
                expect_now = out_rbr[r_idx] ? {56'd0, rx_byte(out_rbr_k[r_idx])} : out_exp[r_idx];
                if (!out_wr[r_idx] && r_data !== expect_now) begin
                    errors = errors + 1;
                    $display("ERROR %0t: idx %0d load @%h size %0d: got %h expected %h%0s", $time, r_idx,
                             out_addr[r_idx], out_size[r_idx], r_data, expect_now,
                             out_rbr[r_idx] ? " (receive register: byte of a different program position = reordered reads)" : "");
                end
                out_v[r_idx] = 1'b0;
                n_out = n_out - 1;
            end
        end
    end

    // ---- AXI monitor: UART accesses must be single, device, exact; cacheable ones stay in their range ----
    reg              awq_uart [0:63];
    reg [ADDR_WIDTH-1:0] awq_addr [0:63];
    reg [2:0]        awq_size [0:63];
    integer          awq_head, awq_tail, w_beat_n;
    reg [15:0]       strb_exp;
    reg [WDW-1:0]    wbytes;
    integer          lane, nbytes, kk;
    task check_uart_addr;
        input [8*2-1:0]        ch;
        input [ADDR_WIDTH-1:0] a;
        input integer          len;
        input [2:0]            size;
        input [1:0]            burst;
        input                  lock;
        input [3:0]            cache;
        begin
            if (len != 0) begin
                errors = errors + 1;
                $display("ERROR %0t: %0s %h is a LINE burst (len %0d) of the UART line: the UART was handled as cacheable", $time, ch, a, len);
            end else begin
                if (size > 3'd3 || (a % (1 << size)) != 0 || burst !== 2'd1 || lock !== 1'b0) begin
                    errors = errors + 1;
                    $display("ERROR %0t: %0s %h size/burst/lock = %0d/%0d/%0d", $time, ch, a, size, burst, lock);
                end
                if (cache !== 4'b0000) begin
                    errors = errors + 1; $display("ERROR %0t: %0s %h AxCACHE = %b, expected 0000 (device)", $time, ch, a, cache);
                end
                if (a < UART_BASE || a > UART_BASE + OFF_LSR + 3) begin
                    errors = errors + 1; $display("ERROR %0t: %0s %h is not a UART register", $time, ch, a);
                end
            end
        end
    endtask
    always @(posedge clk) begin
        if (!rst) begin
            if (axi_arvalid && axi_arready) begin
                if (is_uart_line(axi_araddr)) begin
                    n_uart_ar = n_uart_ar + 1;
                    if (axi_arlen != 0) n_line_ar = n_line_ar + 1;
                    check_uart_addr("AR", axi_araddr, axi_arlen, axi_arsize, axi_arburst, axi_arlock, axi_arcache);
                    if (n_act < LOGN) begin
                        act_wr[n_act] = 1'b0; act_off[n_act] = axi_araddr[7:0] - UART_BASE[7:0];
                        act_size[n_act] = axi_arsize[1:0]; act_data[n_act] = {WDW{1'b0}}; n_act = n_act + 1;
                    end
                    if (axi_araddr == UART_BASE + OFF_THR) begin   // receive register: put the next byte in place
                        u_mem.mem[UART_MEM] = rx_byte(n_rbr_ar);
                        n_rbr_ar = n_rbr_ar + 1;
                    end
                end else if (axi_araddr < RANGE_LO || axi_araddr > RANGE_HI) begin
                    errors = errors + 1; $display("ERROR %0t: AR %h outside the cacheable range and not the UART", $time, axi_araddr);
                end
            end
            if (axi_wr_arvalid && axi_wr_arready) begin
                awq_uart[awq_tail % 64] = is_uart_line(axi_wr_araddr);
                awq_addr[awq_tail % 64] = axi_wr_araddr;
                awq_size[awq_tail % 64] = axi_wr_arsize;
                awq_tail = awq_tail + 1;
                if (is_uart_line(axi_wr_araddr)) begin
                    n_uart_aw = n_uart_aw + 1;
                    if (axi_wr_arlen != 0) n_line_aw = n_line_aw + 1;
                    check_uart_addr("AW", axi_wr_araddr, axi_wr_arlen, axi_wr_arsize, axi_wr_arburst, axi_wr_arlock, axi_wr_arcache);
                end else if (axi_wr_araddr < RANGE_LO || axi_wr_araddr > RANGE_HI) begin
                    errors = errors + 1; $display("ERROR %0t: AW %h outside the cacheable range and not the UART", $time, axi_wr_araddr);
                end
            end
            if (axi_wr_d_valid && axi_wr_d_ready) begin
                if (awq_head == awq_tail) begin
                    errors = errors + 1; $display("ERROR %0t: W beat without an address", $time);
                end else begin
                    if (awq_uart[awq_head % 64]) begin
                        lane   = awq_addr[awq_head % 64] % BEAT_B;
                        nbytes = 1 << awq_size[awq_head % 64];
                        strb_exp = ((16'd1 << nbytes) - 16'd1) << lane;
                        if (axi_wr_strobe !== strb_exp) begin
                            errors = errors + 1;
                            $display("ERROR %0t: UART write @%h: WSTRB %h, expected %h", $time, awq_addr[awq_head % 64], axi_wr_strobe, strb_exp);
                        end
                        if (!axi_wr_d_last) begin
                            errors = errors + 1; $display("ERROR %0t: UART write @%h has more than one beat", $time, awq_addr[awq_head % 64]);
                        end
                        wbytes = {WDW{1'b0}};
                        for (kk = 0; kk < nbytes; kk = kk + 1) wbytes[kk*8 +: 8] = axi_wr_d_data[(lane + kk)*8 +: 8];
                        if (n_act < LOGN) begin
                            act_wr[n_act] = 1'b1; act_off[n_act] = awq_addr[awq_head % 64][7:0] - UART_BASE[7:0];
                            act_size[n_act] = awq_size[awq_head % 64][1:0]; act_data[n_act] = wbytes; n_act = n_act + 1;
                        end
                    end
                    if (axi_wr_d_last) awq_head = awq_head + 1;
                end
            end
        end
    end

    // ---- cacheable traffic helpers ----
    function [ADDR_WIDTH-1:0] rand_addr;
        input [1:0] size;
        integer t, s, b, off;
        begin
            off = ({$random(seed)} % LINE) & ~((1 << size) - 1);
            t = {$random(seed)} % NT; s = {$random(seed)} % NS; b = {$random(seed)} % NB;
            rand_addr = RANGE_LO + t * TAG_STRIDE + s * SET_STRIDE + b * LINE + off;
        end
    endfunction
    task fill_pool;                                      // store every dword of the pool once (reference = DUT)
        integer t, s, b, o;
        begin
            for (t = 0; t < NT; t = t + 1)
                for (s = 0; s < NS; s = s + 1)
                    for (b = 0; b < NB; b = b + 1)
                        for (o = 0; o < LINE; o = o + 8) begin
                            wait_slot;
                            issue_mem(1'b1, 2'd3, RANGE_LO + t * TAG_STRIDE + s * SET_STRIDE + b * LINE + o,
                                      {$random(seed), $random(seed)});
                        end
            wait_drained;
        end
    endtask
    integer tx_char;                                     // running character of part E
    task mixed_traffic;
        input integer nops;
        reg wr; reg [1:0] size; reg [WDW-1:0] wd; reg [7:0] tx_byte;
        integer goal, r;
        begin
            goal = issued + nops;
            while (issued < goal) begin
                @(negedge clk);
                valid_cpu = 1'b0;
                read_enable_from_lsu = (({$random(seed)} % 100) < 80);
                if (n_out < NIDX && !stop && ({$random(seed)} % 100) < 60) begin
                    r = {$random(seed)} % 100;
                    if (r < 15) begin
                        tx_byte = 8'h20 + (tx_char % 95);
                        issue_uart(1'b1, 2'd0, OFF_THR, {56'd0, tx_byte});
                        tx_char = tx_char + 1;
                    end else begin
                        wr = (({$random(seed)} % 100) < 45); size = {$random(seed)} % 4; wd = {$random(seed), $random(seed)};
                        issue_mem(wr, size, rand_addr(size), wd);
                    end
                end
            end
            wait_drained;
        end
    endtask
    task do_clean;
        integer t;
        reg seen;
        begin
            @(negedge clk); clean = 1'b1; @(negedge clk); clean = 1'b0;
            t = 0; seen = 1'b0;
            while (!seen && t < 200000) begin @(posedge clk); if (clean_complete) seen = 1'b1; t = t + 1; end
            if (!seen) begin errors = errors + 1; $display("ERROR: clean never completed"); end
            repeat (20) @(negedge clk);
        end
    endtask
    task check_memory;                                   // only with L2_MODEL = 0 (the model holds the range otherwise)
        integer a, bad;
        begin
            bad = 0;
            for (a = RANGE_LO; a <= RANGE_HI; a = a + 1)
                if (u_mem.mem[a] !== ref_mem[a]) begin
                    if (bad < 10) $display("ERROR: memory @%h = %h, expected %h", a, u_mem.mem[a], ref_mem[a]);
                    bad = bad + 1;
                end
            if (bad != 0) begin errors = errors + 1; $display("ERROR: %0d bytes differ after the clean", bad); end
            else $display("CHECK memory equals the reference after the clean");
        end
    endtask

    // ---- the UART text that reached the bus (THR writes while the divisor latch is closed) ----
    task show_uart_text;
        integer k, n; reg dlab;
        begin
            dlab = 1'b0; n = 0;
            $write("UART TEXT ON AXI: \"");
            for (k = 0; k < n_act; k = k + 1)
                if (act_wr[k]) begin
                    if (act_off[k] == OFF_LCR) dlab = act_data[k][7];
                    else if (act_off[k] == OFF_THR && !dlab) begin
                        if (act_data[k][7:0] == 8'd10) $write("\\n"); else $write("%c", act_data[k][7:0]);
                        n = n + 1;
                    end
                end
            $display("\"  (%0d characters)", n);
        end
    endtask

    // ---- main ----
    reg [8*16-1:0] hello;
    reg [8*24-1:0] burst_text;
    integer k, part_err, nbad;
    initial begin
        seed = SEED0;
        errors = 0; issued = 0; answered = 0; n_out = 0;
        n_exp = 0; n_act = 0; n_uart_loads = 0; n_rbr_issued = 0; n_rbr_ar = 0; n_uart_ar = 0; n_uart_aw = 0;
        n_line_ar = 0; n_line_aw = 0; awq_head = 0; awq_tail = 0; tx_char = 0;
        for (i = 0; i < (1 << MEM_BITS); i = i + 1) ref_mem[i] = pattern(i);
        for (i = 0; i < NIDX; i = i + 1) out_v[i] = 1'b0;
        #1;
        u_mem.mem[UART_MEM + OFF_LSR] = LSR_IDLE;              // after the model's own initial fill
        repeat (5) @(negedge clk);
        rst = 1'b0;
        repeat (5) @(negedge clk);
        $display("UART test: base %h, L2_MODEL %0d, L2_LATENCY %0d, SEED %0d", UART_BASE, L2_MODEL_SEL, L2_LAT, SEED0);

        $display("PART A: UART init (byte and word stores), LSR loads");
        uart_and_wait(1'b1, 2'd0, OFF_LCR, 64'h83);            // divisor latch open
        uart_and_wait(1'b1, 2'd0, OFF_THR, 64'h1B);            // DLL
        uart_and_wait(1'b1, 2'd0, OFF_IER, 64'h00);            // DLM
        uart_and_wait(1'b1, 2'd2, OFF_LCR, 64'h0000_0003);     // 8N1, latch closed (word store)
        uart_and_wait(1'b1, 2'd0, OFF_FCR, 64'h07);            // FIFO on + clear
        uart_and_wait(1'b1, 2'd0, OFF_IER, 64'h00);            // no interrupts
        uart_and_wait(1'b1, 2'd0, OFF_MCR, 64'h03);            // DTR, RTS
        uart_and_wait(1'b0, 2'd0, OFF_LSR, 64'd0);             // LSR byte = 0x60
        uart_and_wait(1'b0, 2'd0, OFF_LSR, 64'd0);             // again: must go to the bus again (not cached)
        uart_and_wait(1'b0, 2'd2, OFF_LSR, 64'd0);             // LSR word load

        $display("PART B: print with LSR polling");
        hello = "Hello, UART!\n";
        for (k = 12; k >= 0; k = k - 1) begin
            uart_and_wait(1'b0, 2'd0, OFF_LSR, 64'd0);
            uart_and_wait(1'b1, 2'd0, OFF_THR, {56'd0, hello[k*8 +: 8]});
        end

        $display("PART C: 24 characters stored back to back");
        burst_text = "0123456789ABCDEFGHIJKLMN";
        for (k = 23; k >= 0; k = k - 1) begin
            wait_slot;
            issue_uart(1'b1, 2'd0, OFF_THR, {56'd0, burst_text[k*8 +: 8]});
        end
        wait_drained;
        uart_and_wait(1'b1, 2'd0, OFF_THR, 64'd10);

        $display("PART D: 12 receive-register loads back to back");
        for (k = 0; k < 12; k = k + 1) begin
            wait_slot;
            issue_uart(1'b0, 2'd0, OFF_THR, 64'd0);
        end
        wait_drained;

        $display("PART E: fill the cacheable pool, then %0d mixed cacheable / UART operations", N_OPS);
        fill_pool;
        mixed_traffic(N_OPS);
        uart_and_wait(1'b1, 2'd0, OFF_THR, 64'd10);

        $display("PART F: clean");
        do_clean;
        if (L2_MODEL_SEL == 0) check_memory;

        // ---- final checks ----
        show_uart_text;
        nbad = 0;
        if (n_act != n_exp) begin
            errors = errors + 1;
            $display("ERROR: %0d UART accesses issued, %0d seen on AXI", n_exp, n_act);
        end
        for (k = 0; k < n_exp && k < n_act; k = k + 1)
            if (act_wr[k] !== exp_wr[k] || act_off[k] !== exp_off[k] || act_size[k] !== exp_size[k] ||
                (exp_wr[k] && act_data[k] !== exp_data[k])) begin
                if (nbad < 10)
                    $display("ERROR: UART access %0d: AXI %0s +%h size %0d data %h, program order expects %0s +%h size %0d data %h",
                             k, act_wr[k] ? "W" : "R", act_off[k], act_size[k], act_data[k],
                             exp_wr[k] ? "W" : "R", exp_off[k], exp_size[k], exp_data[k]);
                nbad = nbad + 1;
            end
        if (nbad != 0) begin
            errors = errors + 1; $display("ERROR: %0d UART accesses differ from program order (value or position)", nbad);
        end else $display("CHECK all %0d UART accesses reached AXI in program order with the right size and data", n_exp);
        if (n_uart_ar != n_uart_loads) begin
            errors = errors + 1; $display("ERROR: %0d UART loads but %0d UART reads on AXI", n_uart_loads, n_uart_ar);
        end
        if (n_line_ar != 0 || n_line_aw != 0) begin
            errors = errors + 1; $display("ERROR: %0d line reads / %0d line writes of the UART line", n_line_ar, n_line_aw);
        end
        if (mem_err) begin errors = errors + 1; $display("ERROR: mem_err is set"); end
        $display("RESULT issued %0d, answered %0d; UART: %0d accesses (%0d loads), AXI AR %0d / AW %0d",
                 issued, answered, n_exp, n_uart_loads, n_uart_ar, n_uart_aw);
        if (errors == 0) $display("TEST PASSED");
        else             $display("TEST FAILED (%0d errors)", errors);
        $finish;
    end
    initial begin
        #(64'd200_000_000);
        $display("ERROR: watchdog (200 ms simulated)");
        $display("TEST FAILED (watchdog)");
        $finish;
    end
endmodule
