// =====================================================================================================================
// tb_same_binary.v - way 6 testbench top: the smart_run SoC (soc.v, C910 core 0 + L2 + AXI SRAM) running ONE given
//                    RV64 ELF image, end on the program's store to tohost, L1 D-cache counts from the core's own wires
// =====================================================================================================================
// In simple words: replaces smart_run/logical/tb/tb_verilator.v (same module name "top", same clock / reset scheme, the
// same soc instance), but
//   - loads <+image=FILE> (config/make_image.pl: program at SRAM offset 0 = bus address 0x8000_0000 through the
//     interconnect overlay, boot stub at the reset vector) into the 16 byte RAMs of the SRAM model, zeroing the rest,
//     and prints a load checksum that run.sh compares with make_image.pl's (load check),
//   - has NO 0x444333222 "pass" value and no console address (those belong to smart_run's own crt0 / tests),
//   - ends when the committed store to tohost (+tohost=HEX, from the ELF symbol) leaves the store queue (the L1D is
//     write-back: the store never reaches the bus or the SRAM), reads its value, prints the counters and stops,
//   - counts, cycle by cycle, measurement only (hierarchical reads, nothing is driven into the core):
//       committed instructions / loads / stores  ct_rtu_rob_rt retire slots 0..2 (num, split, load, store flags),
//                                                only PCs in the program window; snapshot at the LAST store retired
//                                                (= the tohost store: the program then loops in "j ." without memory
//                                                accesses), counted like minstret (ct_hpcp_top.v:1330: vld && !split, x num)
//       vendor HPM D-cache events               ct_lsu_ld_da / ct_lsu_st_da lsu_hpcp_{ld,st}_cache_{access,miss}: the
//                                                ungated sources of HPM events "L1 D-cache read/write access/miss"
//                                                (the HPM counters themselves count only if software programs
//                                                mhpmevent, which the ELF does not)
//       line fetches                             ct_lsu_rb create (load / store, cacheable), ct_lsu_lfb address-entry
//                                                create from RB (demand) and from PFU (prefetch)
//       RB merges                                first-pass cacheable loads that join a read-buffer entry already
//                                                fetching the same line (ld_da_rb_merge_vld; also part of the HPM
//                                                "read miss" event, which therefore = primary misses + merges)
//       index waits                              first-pass cacheable loads discarded because their set index has a
//                                                fill in flight (RB / LFB / LM hit_idx): the load replays later and
//                                                then normally hits. Stores have no merge path: a store whose index
//                                                hits a fill in flight waits (st_da_rb_create_vld needs !hit_idx)
//       cycles                                   CPU clock cycles from the release of the reset pulse (clocks 11..19)
// Plusargs: +image=FILE +tohost=HEX [+max_cycles=N] [+stall_cycles=N] [+program_base=HEX] [+program_bytes=HEX]
// Output lines "SB key=value" (parsed by run.sh) and "SB-END reason=...".
// Plain Verilog-2005 (blocking counters inside one clocked block: testbench code, not RTL).
// Hierarchical paths are checked offline against src/ by config/check_hier_paths.pl (run.sh runs it before a build).
// tohost value: the SQ keeps store data rotated by address[2:0]; for an 8-byte aligned tohost (riscv-tests / CVA6
// convention: own section, 4 KB aligned) the low word of the entry is the stored value. run.sh warns otherwise.
// =====================================================================================================================
`timescale 1ns/100ps

`define APB_BASE_ADDR   40'hb0000000                         // as tb_verilator.v (used by cpu_sub_system_axi.v)
`define RTL_MEM         top.x_soc.x_axi_slave128.x_f_spsram_large
`define CPU_TOP         top.x_soc.x_cpu_sub_system_axi.x_rv_integration_platform.x_cpu_top
`define CPU_RESET_N     `CPU_TOP.pad_cpu_rst_b
`define CORE0           `CPU_TOP.x_ct_top_0.x_ct_core
`define LSU             `CORE0.x_ct_lsu_top
`define LOAD_DA         `LSU.x_ct_lsu_ld_da
`define STORE_DA        `LSU.x_ct_lsu_st_da
`define READ_BUFFER     `LSU.x_ct_lsu_rb
`define LINE_FILL       `LSU.x_ct_lsu_lfb
`define STORE_QUEUE     `LSU.x_ct_lsu_sq
`define WRITE_MERGE     `LSU.x_ct_lsu_wmb
`define WMB_COLLECT     `LSU.x_ct_lsu_wmb_ce
`define RETIRE          `CORE0.x_ct_rtu_top.x_ct_rtu_rob.x_ct_rtu_rob_rt

module top (
  input wire clk                                             // driven by sim_main.cpp (one edge per time step)
);
  localparam RAM_ROWS          = 2097152;                    // 2^21 rows of 16 bytes = 32 MB (f_spsram_large ADDR_WIDTH 21)
  localparam CHECKSUM_MODULUS  = 65521;                      // weight of byte at offset o = (o mod 65521) + 1
  localparam VALUE_WAIT_CYCLES = 32;                         // cycles to find the tohost value in the WMB collect entry

  // ------------------------------------------------------------------ clock / reset (as tb_verilator.v)
  reg        jtag_clk;
  reg        reset_n;
  reg        jtag_reset_n;
  integer    jtag_clk_count;
  integer    reset_count;
  integer    jtag_reset_count;
  wire [7:0] gpio_port;
  wire       jtag_tdo;
  wire       uart_out;

  initial begin
    jtag_clk = 1'b0; jtag_clk_count = 0;
    reset_n = 1'b1; reset_count = 0;
    jtag_reset_n = 1'b1; jtag_reset_count = 0;
  end
  always @(posedge clk) begin                                // JTAG clock = clk / 4
    if (jtag_clk_count < 1) jtag_clk_count = jtag_clk_count + 1;
    else begin jtag_clk_count = 0; jtag_clk = !jtag_clk; end
  end
  always @(posedge clk) begin                                // core reset low for clocks 11..19
    reset_count = reset_count + 1;
    if (reset_count > 10 && reset_count < 20) reset_n = 1'b0;
    else if (reset_count > 20) reset_n = 1'b1;
  end
  always @(posedge clk) begin                                // JTAG reset low for clocks 41..79
    jtag_reset_count = jtag_reset_count + 1;
    if (jtag_reset_count > 40 && jtag_reset_count < 80) jtag_reset_n = 1'b0;
    else if (jtag_reset_count > 80) jtag_reset_n = 1'b1;
  end

  soc x_soc (
    .i_pad_clk         (clk         ),
    .b_pad_gpio_porta  (gpio_port   ),
    .i_pad_jtg_trst_b  (jtag_reset_n),
    .i_pad_jtg_tclk    (jtag_clk    ),
    .i_pad_jtg_tdi     (1'b0        ),
    .i_pad_jtg_tms     (1'b0        ),
    .i_pad_uart0_sin   (1'b1        ),
    .o_pad_jtg_tdo     (jtag_tdo    ),
    .o_pad_uart0_sout  (uart_out    ),
    .i_pad_rst_b       (reset_n     )
  );

  // ------------------------------------------------------------------ plusargs
  reg [8*1024-1:0] image_file;
  reg [63:0]       tohost_address;
  reg [63:0]       max_cycles;
  reg [63:0]       stall_cycles;
  reg [63:0]       program_base;
  reg [63:0]       program_bytes;

  // ------------------------------------------------------------------ memory load
  reg [127:0] image_row [0:RAM_ROWS-1];                      // 128-bit row: byte k in bits 8k+7:8k
  integer     row;
  reg [31:0]  load_checksum;
  reg [31:0]  byte_offset;

  task add_byte_to_checksum;                                 // checksum += byte * ((offset mod 65521) + 1)
    input [7:0]  data_byte;
    input [31:0] offset;
    begin
      load_checksum = load_checksum + data_byte * ((offset % CHECKSUM_MODULUS) + 1);
    end
  endtask

  initial begin
    if (!$value$plusargs("image=%s", image_file)) begin $display("SB-END reason=no_image (+image= missing)"); $finish; end
    if (!$value$plusargs("tohost=%h", tohost_address)) begin $display("SB-END reason=no_tohost (+tohost= missing)"); $finish; end
    if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = 64'd5000000;
    if (!$value$plusargs("stall_cycles=%d", stall_cycles)) stall_cycles = 64'd200000;
    if (!$value$plusargs("program_base=%h", program_base)) program_base = 64'h80000000;
    if (!$value$plusargs("program_bytes=%h", program_bytes)) program_bytes = 64'h02000000;
    for (row = 0; row < RAM_ROWS; row = row + 1) image_row[row] = 128'b0;
    $readmemh(image_file, image_row);
    load_checksum = 32'b0;
    for (row = 0; row < RAM_ROWS; row = row + 1) begin
      `RTL_MEM.ram0.mem[row]  = image_row[row][  7:  0];
      `RTL_MEM.ram1.mem[row]  = image_row[row][ 15:  8];
      `RTL_MEM.ram2.mem[row]  = image_row[row][ 23: 16];
      `RTL_MEM.ram3.mem[row]  = image_row[row][ 31: 24];
      `RTL_MEM.ram4.mem[row]  = image_row[row][ 39: 32];
      `RTL_MEM.ram5.mem[row]  = image_row[row][ 47: 40];
      `RTL_MEM.ram6.mem[row]  = image_row[row][ 55: 48];
      `RTL_MEM.ram7.mem[row]  = image_row[row][ 63: 56];
      `RTL_MEM.ram8.mem[row]  = image_row[row][ 71: 64];
      `RTL_MEM.ram9.mem[row]  = image_row[row][ 79: 72];
      `RTL_MEM.ram10.mem[row] = image_row[row][ 87: 80];
      `RTL_MEM.ram11.mem[row] = image_row[row][ 95: 88];
      `RTL_MEM.ram12.mem[row] = image_row[row][103: 96];
      `RTL_MEM.ram13.mem[row] = image_row[row][111:104];
      `RTL_MEM.ram14.mem[row] = image_row[row][119:112];
      `RTL_MEM.ram15.mem[row] = image_row[row][127:120];
    end
    // the checksum is read back from the SRAM model itself (proves the copy, not only the file)
    for (row = 0; row < RAM_ROWS; row = row + 1) begin
      byte_offset = row * 16;
      add_byte_to_checksum(`RTL_MEM.ram0.mem[row],  byte_offset +  0);
      add_byte_to_checksum(`RTL_MEM.ram1.mem[row],  byte_offset +  1);
      add_byte_to_checksum(`RTL_MEM.ram2.mem[row],  byte_offset +  2);
      add_byte_to_checksum(`RTL_MEM.ram3.mem[row],  byte_offset +  3);
      add_byte_to_checksum(`RTL_MEM.ram4.mem[row],  byte_offset +  4);
      add_byte_to_checksum(`RTL_MEM.ram5.mem[row],  byte_offset +  5);
      add_byte_to_checksum(`RTL_MEM.ram6.mem[row],  byte_offset +  6);
      add_byte_to_checksum(`RTL_MEM.ram7.mem[row],  byte_offset +  7);
      add_byte_to_checksum(`RTL_MEM.ram8.mem[row],  byte_offset +  8);
      add_byte_to_checksum(`RTL_MEM.ram9.mem[row],  byte_offset +  9);
      add_byte_to_checksum(`RTL_MEM.ram10.mem[row], byte_offset + 10);
      add_byte_to_checksum(`RTL_MEM.ram11.mem[row], byte_offset + 11);
      add_byte_to_checksum(`RTL_MEM.ram12.mem[row], byte_offset + 12);
      add_byte_to_checksum(`RTL_MEM.ram13.mem[row], byte_offset + 13);
      add_byte_to_checksum(`RTL_MEM.ram14.mem[row], byte_offset + 14);
      add_byte_to_checksum(`RTL_MEM.ram15.mem[row], byte_offset + 15);
    end
    $display("SB load_checksum=%0d", load_checksum);
    $display("SB tohost_address=0x%0h", tohost_address);
  end

  // ------------------------------------------------------------------ counters
  reg [63:0] cycle_count;              // CPU clock cycles since core reset release
  reg [63:0] last_retire_cycle;        // for the stall watchdog
  reg        program_started;          // a retire slot with a PC in the program window was seen
  reg [63:0] program_start_cycle;
  reg [1:0]  end_state;                // 0 running, 1 tohost store left the store queue: find its value, 2 done
  reg [63:0] end_cycle;
  reg [7:0]  value_wait;
  reg        tohost_value_found;
  reg [63:0] tohost_value;
  // committed (running totals and the snapshot at the last store retired)
  reg [63:0] committed_instr,  committed_loads,  committed_stores,  retired_split_entries;
  reg [63:0] snapshot_instr,   snapshot_loads,   snapshot_stores,   snapshot_cycle;
  // D-cache events
  reg [63:0] hpm_read_access,  hpm_read_miss,    hpm_write_access,  hpm_write_miss;
  reg [63:0] uncached_loads;
  reg [63:0] load_line_requests, store_line_requests;
  reg [63:0] fills_from_read_buffer, fills_from_prefetch;
  reg [63:0] load_index_waits;
  reg [63:0] load_rb_merges;           // first-pass loads merged into a read-buffer entry (same line in flight)
  reg        reset_pulse_seen;         // the core reset went low once (cycle_count starts at its release)

  initial begin
    cycle_count = 0; last_retire_cycle = 0; program_started = 1'b0; program_start_cycle = 0;
    end_state = 2'd0; end_cycle = 0; value_wait = 0; tohost_value_found = 1'b0; tohost_value = 0;
    committed_instr = 0; committed_loads = 0; committed_stores = 0; retired_split_entries = 0;
    snapshot_instr = 0; snapshot_loads = 0; snapshot_stores = 0; snapshot_cycle = 0;
    hpm_read_access = 0; hpm_read_miss = 0; hpm_write_access = 0; hpm_write_miss = 0; uncached_loads = 0;
    load_line_requests = 0; store_line_requests = 0; fills_from_read_buffer = 0; fills_from_prefetch = 0;
    load_index_waits = 0; load_rb_merges = 0; reset_pulse_seen = 1'b0;
  end

  // one retire slot: in program order slot 0, 1, 2 of the same cycle
  task count_retire_slot;
    input        slot_valid;
    input [38:0] slot_pc_half;          // PC[39:1]
    input [1:0]  slot_instr_count;      // instructions folded into this ROB entry (1..3)
    input        slot_split;            // part of a split instruction (counted on the last part, as minstret)
    input        slot_load;
    input        slot_store;
    reg   [63:0] slot_pc;
    begin
      slot_pc = {24'b0, slot_pc_half, 1'b0};
      if (slot_valid) last_retire_cycle = cycle_count;
      if (slot_valid && slot_pc >= program_base && slot_pc < program_base + program_bytes) begin
        if (!program_started) begin program_started = 1'b1; program_start_cycle = cycle_count; end
        if (!slot_split) committed_instr = committed_instr + slot_instr_count;
        else             retired_split_entries = retired_split_entries + 1;
        if (slot_load && !slot_split)  committed_loads = committed_loads + 1;
        if (slot_store && !slot_split) begin
          committed_stores = committed_stores + 1;
          snapshot_instr = committed_instr; snapshot_loads = committed_loads;
          snapshot_stores = committed_stores; snapshot_cycle = cycle_count;
        end
      end
    end
  endtask

  task print_results;
    input [8*16-1:0] reason;
    begin
      $display("SB end_reason=%0s", reason);
      $display("SB end_cycle=%0d", end_cycle);
      $display("SB program_start_cycle=%0d", program_start_cycle);
      $display("SB tohost_value_found=%0d", tohost_value_found);
      $display("SB tohost_value=0x%0h", tohost_value);
      $display("SB committed_instr=%0d", snapshot_instr);
      $display("SB committed_loads=%0d", snapshot_loads);
      $display("SB committed_stores=%0d", snapshot_stores);
      $display("SB cycles_at_last_store_retire=%0d", snapshot_cycle);
      $display("SB retired_instr_total=%0d", committed_instr);
      $display("SB retired_loads_total=%0d", committed_loads);
      $display("SB retired_stores_total=%0d", committed_stores);
      $display("SB retired_split_entries=%0d", retired_split_entries);
      $display("SB hpm_read_access=%0d", hpm_read_access);
      $display("SB hpm_read_miss=%0d", hpm_read_miss);
      $display("SB hpm_write_access=%0d", hpm_write_access);
      $display("SB hpm_write_miss=%0d", hpm_write_miss);
      $display("SB uncached_loads=%0d", uncached_loads);
      $display("SB load_line_requests=%0d", load_line_requests);
      $display("SB store_line_requests=%0d", store_line_requests);
      $display("SB fills_from_read_buffer=%0d", fills_from_read_buffer);
      $display("SB fills_from_prefetch=%0d", fills_from_prefetch);
      $display("SB load_index_waits=%0d", load_index_waits);
      $display("SB load_rb_merges=%0d", load_rb_merges);
      $display("SB-END reason=%0s", reason);
    end
  endtask

  always @(posedge clk) begin
    if (!`CPU_RESET_N) reset_pulse_seen = 1'b1;      // rst_b is 1 before the pulse: do not count those clocks
    if (`CPU_RESET_N && reset_pulse_seen) cycle_count = cycle_count + 1;
    if (end_state == 2'd0) begin
      // ---- retire (program order: slot 0, 1, 2) ----
      count_retire_slot(`RETIRE.retire_inst0_vld, `RETIRE.rob_retire_inst0_cur_pc, `RETIRE.rob_retire_inst0_num,
                        `RETIRE.rob_retire_inst0_split, `RETIRE.rob_retire_inst0_load, `RETIRE.rob_retire_inst0_store);
      count_retire_slot(`RETIRE.retire_inst1_vld, `RETIRE.rob_retire_inst1_cur_pc, `RETIRE.rob_retire_inst1_num,
                        `RETIRE.rob_retire_inst1_split, `RETIRE.rob_retire_inst1_load, `RETIRE.rob_retire_inst1_store);
      count_retire_slot(`RETIRE.retire_inst2_vld, `RETIRE.rob_retire_inst2_cur_pc, `RETIRE.rob_retire_inst2_num,
                        `RETIRE.rob_retire_inst2_split, `RETIRE.rob_retire_inst2_load, `RETIRE.rob_retire_inst2_store);
      // ---- D-cache events (one load pipe, one store pipe: at most 1 per cycle each) ----
      if (program_started) begin
        if (`LOAD_DA.lsu_hpcp_ld_cache_access)  hpm_read_access  = hpm_read_access  + 1;
        if (`LOAD_DA.lsu_hpcp_ld_cache_miss)    hpm_read_miss    = hpm_read_miss    + 1;
        if (`STORE_DA.lsu_hpcp_st_cache_access) hpm_write_access = hpm_write_access + 1;
        if (`STORE_DA.lsu_hpcp_st_cache_miss)   hpm_write_miss   = hpm_write_miss   + 1;
        if (`LOAD_DA.ld_da_inst_vld && `LOAD_DA.ld_da_ld_inst && !`LOAD_DA.ld_da_page_ca && !`LOAD_DA.ld_da_already_da)
          uncached_loads = uncached_loads + 1;
        if (`READ_BUFFER.rb_create_ld_success && `READ_BUFFER.ld_da_rb_create_lfb)
          load_line_requests = load_line_requests + 1;
        if (`READ_BUFFER.rb_create_st_success && `READ_BUFFER.st_da_rb_create_lfb)
          store_line_requests = store_line_requests + 1;
        if (`LINE_FILL.lfb_addr_rb_create_vld)  fills_from_read_buffer = fills_from_read_buffer + 1;
        if (`LINE_FILL.lfb_addr_pfu_create_vld) fills_from_prefetch    = fills_from_prefetch    + 1;
        if (`LOAD_DA.lsu_hpcp_ld_cache_access && `LOAD_DA.ld_da_hit_idx_discard_req)
          load_index_waits = load_index_waits + 1;
        if (`LOAD_DA.lsu_hpcp_ld_cache_access && `LOAD_DA.ld_da_rb_merge_vld)
          load_rb_merges = load_rb_merges + 1;
      end
      // ---- end: the committed tohost store leaves the store queue (SQ -> WMB collect entry) ----
      if (program_started && `WRITE_MERGE.wmb_sq_pop_to_ce_grnt
          && `STORE_QUEUE.sq_pop_addr[39:3] == tohost_address[39:3]) begin
        end_state = 2'd1; end_cycle = cycle_count;
      end
      else if (cycle_count >= max_cycles) begin
        end_cycle = cycle_count; end_state = 2'd2; print_results("max_cycles"); $finish;
      end
      else if (cycle_count > last_retire_cycle + stall_cycles) begin
        end_cycle = cycle_count; end_state = 2'd2; print_results(program_started ? "stall" : "never_started"); $finish;
      end
    end
    else if (end_state == 2'd1) begin
      // the collect entry holds the popped store one cycle later: its data comes from the SQ entry it points to
      if (`WMB_COLLECT.wmb_ce_addr[39:3] == tohost_address[39:3]) begin
        tohost_value = `STORE_QUEUE.wmb_ce_data64; tohost_value_found = 1'b1;
      end
      value_wait = value_wait + 1;
      if (tohost_value_found || value_wait >= VALUE_WAIT_CYCLES) begin
        end_state = 2'd2; print_results("tohost"); $finish;
      end
    end
  end
endmodule
