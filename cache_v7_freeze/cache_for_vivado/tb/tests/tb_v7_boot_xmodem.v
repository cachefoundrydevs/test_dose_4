`timescale 1ns/1ps
// ============================================================================
// tb_v7_boot_xmodem.v  (test bench, test side only)  -  the bootloader flow: banner from ROM to the UART, XMODEM
//                                                       download into RAM, then a jump to the downloaded program
// ============================================================================
// IN SIMPLE WORDS
//   The board runs a bootloader from ROM (0x0001_0000). It prints a banner on the UART (0x1000_1000, non-cacheable),
//   receives a program with XMODEM (each byte read from the UART receive register, then stored with a cacheable byte
//   store into RAM at 0x0002_0000), and jumps to 0x0002_0000.
//   The D-cache is WRITE-BACK: the stores of the download stay in the D-cache as dirty lines and do NOT reach RAM.
//   The instruction side (I-cache) fetches the program from RAM over its own AXI port, so it sees the OLD RAM content
//   unless the D-cache was CLEANED (dirty lines written to RAM) before the jump.
//   The CPU top ties the D-cache pin clean to 1'b0 (FENCE.I flushes only the I-cache), which is the case FIX=0.
//
//   This bench drives the SoC pins of dcache_v7_v14_compat (the build used on the board) and models:
//     - ROM 0x10000 .. (banner text) and RAM 0x20000 .. (all zero before the download) in axi_mem_model;
//     - the UART: LSR = 0x61 (data ready, transmitter empty); every AXI read of the receive register gives the next byte
//       of the XMODEM stream (SOH, block number, its complement, 128 data bytes, checksum; at the end EOT);
//     - the instruction fetch after the jump: it reads RAM (the AXI memory) directly, as the I-cache does.
//
// MODES (define FIX):
//   FIX=0  as the board today: FENCE.I, no D-cache clean.      Expected: the fetched program is NOT the downloaded one
//          (RAM still zero) and it stays so for ever, because nothing writes the dirty lines back -> the CPU hangs.
//   FIX=1  the fix: drain the stores, pulse clean, WAIT for clean_complete, then FENCE.I and jump.
//          Expected: the fetched program equals the downloaded one.
//   FIX=2  clean pulsed but the jump does NOT wait for clean_complete. Expected: still stale (the clean walks the whole
//          cache, about 3 cycles per way, plus the write-backs; the fetch comes long before that).
//   Each mode prints TEST PASSED when the cache behaves as expected for that mode (so FIX=0 PASS = the hang reproduced).
//
// OTHER CHECKS (all modes): every load answer is right (banner bytes from ROM, UART bytes, and a read-back of the whole
//   downloaded image through the D-cache, which is correct even in FIX=0: that is why a CRC check in the bootloader passes),
//   mem_err = 0.
//
// OPTIONS: FIX=<0|1|2> (default 1), PROG=<bytes> (default 4096, a multiple of 128), SEED=<n>, L2LAT=<n> (default 7).
// Ends with "TEST PASSED" or "TEST FAILED".
// ============================================================================
module tb_v7_boot_xmodem;
`ifdef FIX
    localparam FIX_MODE = `FIX;
`else
    localparam FIX_MODE = 1;
`endif
`ifdef PROG
    localparam PROG_BYTES = `PROG;
`else
    localparam PROG_BYTES = 4096;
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
    localparam BLOCK         = 128;                      // XMODEM data bytes per block
    localparam NBLK          = PROG_BYTES / BLOCK;       // blocks of the download
    localparam RXN           = NBLK * (BLOCK + 4) + 1;   // bytes of the receive stream (+ EOT)
    localparam [ADDR_WIDTH-1:0] ROM_BASE  = 64'h0000_0000_0001_0000;
    localparam [ADDR_WIDTH-1:0] RAM_BASE  = 64'h0000_0000_0002_0000;
    localparam [ADDR_WIDTH-1:0] UART_BASE = 64'h0000_0000_1000_1000;
    localparam [MEM_BITS-1:0]   UART_MEM  = UART_BASE[MEM_BITS-1:0];   // 0x01000: where the model keeps it
    localparam [7:0] OFF_THR = 8'h00, OFF_LSR = 8'h14;
    localparam [7:0] LSR_VAL = 8'h61;                    // data ready + THR empty + transmitter empty
    localparam [7:0] X_SOH = 8'h01, X_EOT = 8'h04, X_ACK = 8'h06;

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

    dcache_v7_v14_compat #(.L2_MODEL(0), .L2_LATENCY(L2_LAT)) dut (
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

    // ---- the program image and the XMODEM receive stream ----
    function [7:0] prog_byte;                            // byte k of the downloaded program (never 0 in a whole word)
        input integer k;
        begin
            prog_byte = ((k * 73) ^ (k >> 5) ^ 8'h93) | ((k % 4 == 0) ? 8'h03 : 8'h00);  // low byte of each word: opcode bits 11
        end
    endfunction
    reg [7:0] rx_stream [0:RXN-1];                       // what the UART receives, in order
    integer n_rx_ar;                                     // receive-register reads seen on AXI
    task build_stream;
        integer b, k, p;
        reg [7:0] sum;
        begin
            p = 0;
            for (b = 0; b < NBLK; b = b + 1) begin
                rx_stream[p] = X_SOH;                 p = p + 1;
                rx_stream[p] = (b + 1) & 8'hFF;       p = p + 1;
                rx_stream[p] = ~((b + 1) & 8'hFF);    p = p + 1;
                sum = 8'd0;
                for (k = 0; k < BLOCK; k = k + 1) begin
                    rx_stream[p] = prog_byte(b * BLOCK + k); sum = sum + rx_stream[p]; p = p + 1;
                end
                rx_stream[p] = sum;                   p = p + 1;
            end
            rx_stream[p] = X_EOT;
        end
    endtask

    // ---- requests in flight (one per LSU index) ----
    reg                  out_v    [0:NIDX-1];
    reg                  out_wr   [0:NIDX-1];
    reg [1:0]            out_size [0:NIDX-1];
    reg [ADDR_WIDTH-1:0] out_addr [0:NIDX-1];
    reg                  out_chk  [0:NIDX-1];            // 1 = answer data is checked against out_exp
    reg                  out_rbr  [0:NIDX-1];            // receive-register load: expected byte known by its position
    integer              out_rbr_k[0:NIDX-1];
    reg [WDW-1:0]        out_exp  [0:NIDX-1];
    integer seed, i, errors, issued, answered, n_out, n_rbr_issued;
    reg [WDW-1:0] last_load_data;                        // data of the last load answer (the bootloader uses it)

    integer free_idx;
    task pick_free;
        integer k;
        begin
            free_idx = -1;
            for (k = NIDX - 1; k >= 0; k = k - 1) if (!out_v[k]) free_idx = k;
        end
    endtask
    task issue;                                          // one request at negedge
        input              nc;
        input              wr;
        input [1:0]        size;
        input [ADDR_WIDTH-1:0] a;
        input [WDW-1:0]    wd;
        input              chk;
        input [WDW-1:0]    exp;
        begin
            pick_free;
            valid_cpu = 1'b1; cachable = !nc; rd_wr_cpu = wr; mem_size_cpu = size; master_id_from_cpu = 2'd0;
            idx_from_cpu = free_idx; PC_from_cpu = a; data_from_cpu = wd;
            out_v[free_idx] = 1'b1; out_wr[free_idx] = wr; out_size[free_idx] = size; out_addr[free_idx] = a;
            out_chk[free_idx] = chk && !wr; out_exp[free_idx] = exp; out_rbr[free_idx] = 1'b0;
            if (nc && !wr && a == UART_BASE + OFF_THR) begin
                out_rbr[free_idx] = 1'b1; out_rbr_k[free_idx] = n_rbr_issued; n_rbr_issued = n_rbr_issued + 1;
            end
            issued = issued + 1; n_out = n_out + 1;
        end
    endtask
    task wait_slot;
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
            while (n_out != 0 && t < 200000) begin @(negedge clk); t = t + 1; end
            if (n_out != 0) begin errors = errors + 1; $display("ERROR %0t: %0d requests never answered", $time, n_out); end
        end
    endtask
    task load_and_wait;                                  // one load, wait for its answer (last_load_data)
        input              nc;
        input [1:0]        size;
        input [ADDR_WIDTH-1:0] a;
        input              chk;
        input [WDW-1:0]    exp;
        begin
            wait_slot; issue(nc, 1'b0, size, a, {WDW{1'b0}}, chk, exp); wait_drained;
        end
    endtask
    task uart_putc;                                      // poll LSR (THR empty), then store the character
        input [7:0] ch;
        begin
            load_and_wait(1'b1, 2'd0, UART_BASE + OFF_LSR, 1'b1, {56'd0, LSR_VAL});
            wait_slot; issue(1'b1, 1'b1, 2'd0, UART_BASE + OFF_THR, {56'd0, ch}, 1'b0, 64'd0);
        end
    endtask
    reg [7:0] rx_now;
    task uart_getc;                                      // poll LSR (data ready), then read the receive register
        begin
            load_and_wait(1'b1, 2'd0, UART_BASE + OFF_LSR, 1'b1, {56'd0, LSR_VAL});
            load_and_wait(1'b1, 2'd0, UART_BASE + OFF_THR, 1'b0, 64'd0);
            rx_now = last_load_data[7:0];
        end
    endtask

    // ---- answers ----
    reg [WDW-1:0] expect_now;
    always @(posedge clk) begin
        if (!rst && r_valid && read_enable_from_lsu) begin
            answered = answered + 1;
            if (!out_v[r_idx]) begin
                errors = errors + 1; $display("ERROR %0t: response for idx %0d which is not outstanding", $time, r_idx);
            end else begin
                if (!out_wr[r_idx]) begin
                    last_load_data = r_data;
                    expect_now = out_rbr[r_idx] ? {56'd0, rx_stream[out_rbr_k[r_idx]]} : out_exp[r_idx];
                    if ((out_chk[r_idx] || out_rbr[r_idx]) && r_data !== expect_now) begin
                        errors = errors + 1;
                        $display("ERROR %0t: load @%h size %0d: got %h expected %h", $time, out_addr[r_idx], out_size[r_idx],
                                 r_data, expect_now);
                    end
                end
                out_v[r_idx] = 1'b0;
                n_out = n_out - 1;
            end
        end
    end

    // ---- AXI side: the receive register gives the next stream byte at each read; count RAM line write-backs ----
    integer n_ram_aw, n_ram_aw_before_jump;
    always @(posedge clk) begin
        if (!rst) begin
            if (axi_arvalid && axi_arready && axi_araddr == UART_BASE + OFF_THR) begin
                u_mem.mem[UART_MEM] = (n_rx_ar < RXN) ? rx_stream[n_rx_ar] : 8'h00;
                n_rx_ar = n_rx_ar + 1;
            end
            if (axi_wr_arvalid && axi_wr_arready && axi_wr_araddr >= RAM_BASE && axi_wr_araddr < RAM_BASE + PROG_BYTES)
                n_ram_aw = n_ram_aw + 1;
        end
    end

    // ---- instruction fetch after the jump: the I-cache reads RAM over its own AXI port ----
    integer stale_bytes, stale_lines, first_stale;
    task ifetch_check;
        input [8*24-1:0] when;
        integer a, ln_bad;
        begin
            stale_bytes = 0; stale_lines = 0; first_stale = -1;
            for (a = 0; a < PROG_BYTES; a = a + 1) begin
                if (a % LINE == 0) ln_bad = 0;
                if (u_mem.mem[RAM_BASE[MEM_BITS-1:0] + a] !== prog_byte(a)) begin
                    if (first_stale < 0) first_stale = a;
                    stale_bytes = stale_bytes + 1;
                    if (!ln_bad) begin stale_lines = stale_lines + 1; ln_bad = 1; end
                end
            end
            if (stale_bytes == 0)
                $display("IFETCH %0s: RAM 0x%h..+%0d equals the downloaded program: the CPU runs it", when, RAM_BASE, PROG_BYTES);
            else
                $display("IFETCH %0s: %0d of %0d bytes (%0d of %0d lines) in RAM are NOT the program; first at 0x%h: RAM %h, program %h",
                         when, stale_bytes, PROG_BYTES, stale_lines, PROG_BYTES / LINE, RAM_BASE + first_stale,
                         u_mem.mem[RAM_BASE[MEM_BITS-1:0] + first_stale], prog_byte(first_stale));
        end
    endtask

    // ---- main ----
    reg [8*32-1:0] banner;
    integer k, b, nbanner, wr_ptr, clean_cycles;
    reg seen;
    initial begin
        seed = SEED0;
        errors = 0; issued = 0; answered = 0; n_out = 0; n_rbr_issued = 0; n_rx_ar = 0; n_ram_aw = 0;
        for (i = 0; i < NIDX; i = i + 1) out_v[i] = 1'b0;
        build_stream;
        #1;                                                      // after the model's own initial fill
        banner = "BOOTROM v7 -- send .bin\015\n";
        nbanner = 25;
        for (k = 0; k < nbanner; k = k + 1) u_mem.mem[ROM_BASE[MEM_BITS-1:0] + k] = banner[(nbanner - 1 - k)*8 +: 8];
        u_mem.mem[ROM_BASE[MEM_BITS-1:0] + nbanner] = 8'h00;
        for (k = 0; k < PROG_BYTES + 4096; k = k + 1) u_mem.mem[RAM_BASE[MEM_BITS-1:0] + k] = 8'h00;  // RAM after power-up
        u_mem.mem[UART_MEM + OFF_LSR] = LSR_VAL;
        repeat (5) @(negedge clk);
        rst = 1'b0;
        repeat (5) @(negedge clk);
        $display("BOOT test: FIX=%0d, program %0d bytes (%0d XMODEM blocks) to 0x%h, ROM 0x%h, UART 0x%h, L2_LATENCY %0d",
                 FIX_MODE, PROG_BYTES, NBLK, RAM_BASE, ROM_BASE, UART_BASE, L2_LAT);

        // 1. banner: read each character from ROM (cacheable byte load), print it
        $write("STEP 1 banner on UART: \"");
        for (k = 0; k < nbanner; k = k + 1) begin
            load_and_wait(1'b0, 2'd0, ROM_BASE + k, 1'b1, {56'd0, banner[(nbanner - 1 - k)*8 +: 8]});
            if (last_load_data[7:0] == 8'h0d) $write("\\r"); else if (last_load_data[7:0] == 8'h0a) $write("\\n");
            else $write("%c", last_load_data[7:0]);
            uart_putc(last_load_data[7:0]);
        end
        $display("\"");

        // 2. XMODEM receive: per block SOH, n, ~n, 128 data bytes (each stored to RAM), checksum; ACK; then EOT
        $display("STEP 2 XMODEM download of %0d blocks", NBLK);
        wr_ptr = 0;
        for (b = 0; b < NBLK; b = b + 1) begin
            uart_getc; if (rx_now !== X_SOH) begin errors = errors + 1; $display("ERROR: block %0d: no SOH (%h)", b, rx_now); end
            uart_getc; uart_getc;
            for (k = 0; k < BLOCK; k = k + 1) begin
                uart_getc;
                wait_slot; issue(1'b0, 1'b1, 2'd0, RAM_BASE + wr_ptr, {56'd0, rx_now}, 1'b0, 64'd0);   // sb to RAM
                wr_ptr = wr_ptr + 1;
            end
            uart_getc;                                           // checksum
            uart_putc(X_ACK);
        end
        uart_getc; if (rx_now !== X_EOT) begin errors = errors + 1; $display("ERROR: no EOT (%h)", rx_now); end
        uart_putc(X_ACK);
        wait_drained;
        $display("STEP 2 done: %0d bytes stored; RAM line write-backs on AXI so far: %0d", wr_ptr, n_ram_aw);

        // 3. read-back check through the D-cache (what a bootloader CRC check sees)
        for (k = 0; k < PROG_BYTES; k = k + 8) begin
            wait_slot;
            issue(1'b0, 1'b0, 2'd3, RAM_BASE + k, 64'd0, 1'b1,
                  {prog_byte(k+7), prog_byte(k+6), prog_byte(k+5), prog_byte(k+4),
                   prog_byte(k+3), prog_byte(k+2), prog_byte(k+1), prog_byte(k)});
        end
        wait_drained;
        $display("STEP 3 read-back through the D-cache: %0s", (errors == 0) ? "correct (a CRC check here passes)" : "WRONG");

        // 4. jump to RAM_BASE
        n_ram_aw_before_jump = n_ram_aw;
        if (FIX_MODE == 1 || FIX_MODE == 2) begin
            @(negedge clk); clean = 1'b1; @(negedge clk); clean = 1'b0;
        end
        if (FIX_MODE == 1) begin
            clean_cycles = 0; seen = 1'b0;
            while (!seen && clean_cycles < 500000) begin @(posedge clk); if (clean_complete) seen = 1'b1; clean_cycles = clean_cycles + 1; end
            if (!seen) begin errors = errors + 1; $display("ERROR: clean never completed"); end
            else $display("STEP 4 clean_complete after %0d cycles, %0d RAM line write-backs", clean_cycles, n_ram_aw - n_ram_aw_before_jump);
        end
        repeat (4) @(negedge clk);                               // FENCE.I + redirect: the first fetch
        ifetch_check("at the jump");
        if (FIX_MODE == 1) begin
            if (stale_bytes != 0) begin errors = errors + 1; $display("ERROR: the fix did not put the program in RAM"); end
        end else begin
            if (stale_bytes == 0) begin errors = errors + 1; $display("ERROR: expected stale RAM in FIX=%0d, but RAM is right", FIX_MODE); end
            else $display("REPRODUCED: the CPU fetches stale RAM (zeros = illegal instruction -> trap -> hang)");
        end
        if (FIX_MODE == 0) begin                                 // nothing ever writes the dirty lines back
            repeat (50000) @(negedge clk);
            ifetch_check("50000 cycles later");
            if (stale_bytes == 0) begin errors = errors + 1; $display("ERROR: RAM became right by itself"); end
            else $display("REPRODUCED: still stale 50000 cycles later: the program stays in the D-cache for ever");
        end
        if (FIX_MODE == 2) begin                                 // the clean does finish later
            seen = 1'b0; clean_cycles = 0;
            while (!seen && clean_cycles < 500000) begin @(posedge clk); if (clean_complete) seen = 1'b1; clean_cycles = clean_cycles + 1; end
            ifetch_check("after clean_complete");
            if (stale_bytes != 0) begin errors = errors + 1; $display("ERROR: RAM still wrong after the clean finished"); end
        end

        if (mem_err) begin errors = errors + 1; $display("ERROR: mem_err is set"); end
        $display("RESULT issued %0d, answered %0d, receive reads %0d of %0d", issued, answered, n_rx_ar, RXN);
        if (n_rx_ar != RXN) begin errors = errors + 1; $display("ERROR: receive-register reads %0d, stream %0d", n_rx_ar, RXN); end
        if (errors == 0) $display("TEST PASSED (FIX=%0d behaves as expected)", FIX_MODE);
        else             $display("TEST FAILED (%0d errors)", errors);
        $finish;
    end
    initial begin
        #(64'd2_000_000_000);
        $display("ERROR: watchdog (2 s simulated)");
        $display("TEST FAILED (watchdog)");
        $finish;
    end
endmodule
