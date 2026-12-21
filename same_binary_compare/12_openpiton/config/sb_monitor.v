// =====================================================================================================================
// sb_monitor.v - way 12 measurement monitor inside OpenPiton's cmp_top: end on the tohost store, count the CVA6 L1D,
//                the L1.5 and the L1.5 -> L2 traffic of tile 0, print "SB key=value" lines, then $finish
// =====================================================================================================================
// IN SIMPLE WORDS
//   OpenPiton's own testbench (verif/env/manycore/manycore_top.v.pyv, module cmp_top) runs the chip with its DRAM model.
//   config/overlay.pl adds ONE line to a work copy of it: "sb_monitor sb_monitor ();" just before "endmodule // cmp_top",
//   and appends this file to manycore.flist. The monitor only READS signals through hierarchical paths (nothing is
//   driven into the design). It watches four places of tile 0:
//     1. the CVA6 commit port          (i_cva6.commit_ack / commit_instr_id_commit: what the program really did)
//     2. the CVA6 L1 D-cache ports     (i_wt_dcache.req_ports_i/o, miss_req/ack/nc: loads and stores that reach the L1D)
//     3. the CVA6 -> L1.5 requests     (tile wires transducer_l15_*: L1D load misses, write-through stores, I-fills)
//     4. the L1.5 -> L2 messages       (noc1encoder inputs: line requests; noc3encoder inputs: write-backs)
//   The run ends when the L1.5 accepts the CVA6 store to "tohost" (the L1.5 and L2 are write-back, so the store never
//   reaches the DRAM model: it is caught where it leaves the core). Its data is byte-swapped by the wrapper
//   (wt_l15_adapter.sv: swendian64), so the monitor swaps it back before printing tohost_value.
// PLUSARGS (run.sh passes them to Vcmp_top)
//   +sb_tohost=HEX           address of the ELF symbol tohost (required)
//   +sb_program_base=HEX     first byte of the program window (PC filter for committed counts; default 80000000)
//   +sb_program_bytes=HEX    size of the program window (default 10000000)
//   +sb_image_bytes=HEX      bytes of mem.image to checksum (load check; 0 = skip)
//   +sb_max_cycles=N         clock edges before "max_cycles" (default 6000000)
//   +sb_stall_cycles=N       cycles without a program commit before "stall" (default 300000)
//   +sb_never_started=N      core cycles out of reset without a program commit before "never_started" (default 200000)
//   +sb_progress=N           print an "SBP" progress line every N clock edges (0 = never; default 500000)
// OUTPUT  "SB key=value" lines (parsed by run.sh) and "SB-END reason=..."; "SBP ..." progress lines (log only).
// EXAMPLE obj_dir/Vcmp_top +sb_tohost=80001000 +sb_image_bytes=a080 +max_cycle=12100000 +TIMEOUT=600000
// COUNTING WINDOW  all event counters count from the first committed instruction whose PC is in the program window
//   (the boot ROM at 0xfff1010000 is excluded) to the end. Committed loads / stores / instructions are also
//   snapshotted at the LAST committed store (= the tohost store; the program then spins without memory accesses).
// LOAD LATENCY (plan "6b" of COMPARISON_2026-12-17.md)  CVA6 wt_dcache serves one load at a time on port 1: a sample
//   starts at the grant (data_req & data_gnt) and ends at the next data_rvalid of port 1; a kill_req in between drops
//   the sample. Class: "hit" = no L1D miss request on port 1 in between; "miss" = an L1D miss request was sent (the line
//   came from the L1.5); "l15_miss" = a subset of "miss" during which the L1.5 also sent a cacheable data load line
//   request to the L2 (no other load can be pending then: port 1 is blocking, I-fills and store fills have other types).
// ASSUMPTIONS (not verified: nothing was built)  each accepted request gives exactly one pulse of the handshakes used
//   (header_ack, noc1 req_ack, noc3 req_ack, miss_ack); Verilator accepts member selects on hierarchical struct
//   references (commit_instr_id_commit[0].fu, req_ports_i[1].data_req); read_64b_call (DPI, imported in $unit by
//   manycore_top.v.pyv) is visible here. Constants are the values of the pinned sources (see the comments).
// Hierarchical paths are checked offline by config/check_hier_paths.pl (run.sh runs it before a build).
// Testbench code (blocking counters in one clocked block), not RTL. NOT RUN.
// =====================================================================================================================
`define SB_TILE   cmp_top.system.chip.tile0
`define SB_CVA6   `SB_TILE.g_ariane_core.core.ariane.i_cva6
`define SB_L1D    `SB_CVA6.i_cache_subsystem.i_wt_dcache
`define SB_NOC1   `SB_TILE.l15.l15.noc1encoder
`define SB_NOC3   `SB_TILE.l15.l15.noc3encoder

module sb_monitor ();
  // ---- constants of the pinned sources ----
  localparam [3:0] FU_LOAD  = 4'd1;                          // ariane_pkg.sv fu_t: LOAD = 1
  localparam [3:0] FU_STORE = 4'd2;                          // ariane_pkg.sv fu_t: STORE = 2
  localparam [4:0] RQ_LOAD  = 5'b00000;                      // wt_cache_pkg.sv L15_LOAD_RQ
  localparam [4:0] RQ_IMISS = 5'b10000;                      // wt_cache_pkg.sv L15_IMISS_RQ
  localparam [4:0] RQ_STORE = 5'b00001;                      // wt_cache_pkg.sv L15_STORE_RQ
  localparam [4:0] RQ_AMO   = 5'b00110;                      // wt_cache_pkg.sv L15_ATOMIC_RQ
  localparam [4:0] N1_WB_GUARD   = 5'd1;                     // l15.h.pyv L15_NOC1_REQTYPE_WRITEBACK_GUARD
  localparam [4:0] N1_LD         = 5'd2;                     // L15_NOC1_REQTYPE_LD_REQUEST
  localparam [4:0] N1_IFILL      = 5'd3;                     // L15_NOC1_REQTYPE_IFILL_REQUEST
  localparam [4:0] N1_WRITETHRU  = 5'd4;                     // L15_NOC1_REQTYPE_WRITETHROUGH_REQUEST
  localparam [4:0] N1_ST_UPGRADE = 5'd5;                     // L15_NOC1_REQTYPE_ST_UPGRADE_REQUEST
  localparam [4:0] N1_ST_FILL    = 5'd6;                     // L15_NOC1_REQTYPE_ST_FILL_REQUEST
  localparam [2:0] N3_WRITEBACK  = 3'd1;                     // L15_NOC3_REQTYPE_WRITEBACK
  localparam       CHECKSUM_MODULUS = 65521;                 // as make_image.pl

  // ---- clock and reset of the core (clk_gated of the tile; rst_ni is released after the 32 768-cycle wake-up) ----
  wire clk        = `SB_CVA6.clk_i;
  wire core_rst_n = `SB_CVA6.rst_ni;

  // ---- settings (plusargs) ----
  reg [63:0] tohost, program_base, program_bytes, image_bytes;
  reg [63:0] max_cycles, stall_cycles, never_started_cycles, progress_every;

  // ---- state and counters (64 bit) ----
  reg [63:0] clock_edges, cycles, program_start_cycle, last_commit_cycle;
  reg        program_started, finished, checksum_done;
  reg [31:0] load_checksum;
  reg [63:0] retired_total, committed_instr, committed_loads, committed_stores;
  reg [63:0] snap_instr, snap_loads, snap_stores, snap_cycle;
  reg [63:0] l1d_load_grants, l1d_load_kills, l1d_load_rvalids, l1d_store_grants;
  reg [63:0] l1d_load_misses, l1d_load_nc, l1d_ptw_misses, l1d_writes_out;
  reg [63:0] l15_load_req, l15_nc_load_req, l15_ifill_req, l15_store_req, l15_nc_store_req, l15_amo_req, l15_other_req;
  reg [63:0] noc1_load_lines, noc1_nc_loads, noc1_prefetch_loads, noc1_ifills, noc1_writethroughs;
  reg [63:0] noc1_store_upgrades, noc1_store_fills, noc1_wb_guards, noc1_other;
  reg [63:0] noc3_writebacks, noc3_other;
  reg [63:0] lat_start, lat_sum_all, lat_n_all, lat_sum_hit, lat_n_hit, lat_sum_miss, lat_n_miss, lat_sum_l15m, lat_n_l15m;
  reg        lat_pending, lat_l1d_miss, lat_l15_miss;
  reg [63:0] tohost_raw, tohost_value;
  reg [63:0] word;
  integer    k, b;

  // ---- one commit port: count it (p = port number, only for readability) ----
  task count_commit;
    input        ack;
    input        exception;
    input [63:0] pc;
    input [3:0]  fu;
    begin
      if (ack && !exception) begin
        if (pc >= program_base && pc < program_base + program_bytes) begin
          if (!program_started) begin program_started = 1'b1; program_start_cycle = cycles; end
          retired_total = retired_total + 1;
          committed_instr = committed_instr + 1;
          if (fu == FU_LOAD)  committed_loads  = committed_loads + 1;
          if (fu == FU_STORE) begin
            committed_stores = committed_stores + 1;
            snap_instr = committed_instr; snap_loads = committed_loads; snap_stores = committed_stores; snap_cycle = cycles;
          end
          last_commit_cycle = cycles;
        end
      end
    end
  endtask

  // ---- print everything and stop ----
  task finish_run;
    input [8*16-1:0] reason;
    begin
      finished = 1'b1;
      $display("SB end_reason=%0s", reason);
      $display("SB end_cycle=%0d", cycles);
      $display("SB clock_edges=%0d", clock_edges);
      $display("SB program_started=%0d", program_started);
      $display("SB program_start_cycle=%0d", program_start_cycle);
      $display("SB load_checksum=%0d", load_checksum);
      $display("SB tohost_value_found=%0d", (reason == "tohost") ? 1 : 0);
      $display("SB tohost_raw=%0d", tohost_raw);
      $display("SB tohost_value=%0d", tohost_value);
      $display("SB committed_instr=%0d", snap_instr);
      $display("SB committed_loads=%0d", snap_loads);
      $display("SB committed_stores=%0d", snap_stores);
      $display("SB last_store_cycle=%0d", snap_cycle);
      $display("SB retired_instr_total=%0d", retired_total);
      $display("SB l1d_load_grants=%0d", l1d_load_grants);
      $display("SB l1d_load_kills=%0d", l1d_load_kills);
      $display("SB l1d_load_rvalids=%0d", l1d_load_rvalids);
      $display("SB l1d_store_grants=%0d", l1d_store_grants);
      $display("SB l1d_load_misses=%0d", l1d_load_misses);
      $display("SB l1d_load_nc=%0d", l1d_load_nc);
      $display("SB l1d_ptw_misses=%0d", l1d_ptw_misses);
      $display("SB l1d_writes_out=%0d", l1d_writes_out);
      $display("SB l15_load_req=%0d", l15_load_req);
      $display("SB l15_nc_load_req=%0d", l15_nc_load_req);
      $display("SB l15_ifill_req=%0d", l15_ifill_req);
      $display("SB l15_store_req=%0d", l15_store_req);
      $display("SB l15_nc_store_req=%0d", l15_nc_store_req);
      $display("SB l15_amo_req=%0d", l15_amo_req);
      $display("SB l15_other_req=%0d", l15_other_req);
      $display("SB noc1_load_lines=%0d", noc1_load_lines);
      $display("SB noc1_nc_loads=%0d", noc1_nc_loads);
      $display("SB noc1_prefetch_loads=%0d", noc1_prefetch_loads);
      $display("SB noc1_ifills=%0d", noc1_ifills);
      $display("SB noc1_writethroughs=%0d", noc1_writethroughs);
      $display("SB noc1_store_upgrades=%0d", noc1_store_upgrades);
      $display("SB noc1_store_fills=%0d", noc1_store_fills);
      $display("SB noc1_wb_guards=%0d", noc1_wb_guards);
      $display("SB noc1_other=%0d", noc1_other);
      $display("SB noc3_writebacks=%0d", noc3_writebacks);
      $display("SB noc3_other=%0d", noc3_other);
      $display("SB lat_sum_all=%0d", lat_sum_all);
      $display("SB lat_n_all=%0d", lat_n_all);
      $display("SB lat_sum_hit=%0d", lat_sum_hit);
      $display("SB lat_n_hit=%0d", lat_n_hit);
      $display("SB lat_sum_miss=%0d", lat_sum_miss);
      $display("SB lat_n_miss=%0d", lat_n_miss);
      $display("SB lat_sum_l15_miss=%0d", lat_sum_l15m);
      $display("SB lat_n_l15_miss=%0d", lat_n_l15m);
      $display("SB-END reason=%0s cycle=%0d", reason, cycles);
      $finish;
    end
  endtask

  initial begin
    tohost = 64'h0; program_base = 64'h80000000; program_bytes = 64'h10000000; image_bytes = 64'h0;
    max_cycles = 64'd6000000; stall_cycles = 64'd300000; never_started_cycles = 64'd200000; progress_every = 64'd500000;
    if (!$value$plusargs("sb_tohost=%h", tohost)) $display("SB-WARNING no +sb_tohost: the run cannot end on tohost");
    if ($value$plusargs("sb_program_base=%h", program_base)) ;
    if ($value$plusargs("sb_program_bytes=%h", program_bytes)) ;
    if ($value$plusargs("sb_image_bytes=%h", image_bytes)) ;
    if ($value$plusargs("sb_max_cycles=%d", max_cycles)) ;
    if ($value$plusargs("sb_stall_cycles=%d", stall_cycles)) ;
    if ($value$plusargs("sb_never_started=%d", never_started_cycles)) ;
    if ($value$plusargs("sb_progress=%d", progress_every)) ;
    clock_edges = 0; cycles = 0; program_start_cycle = 0; last_commit_cycle = 0;
    program_started = 0; finished = 0; checksum_done = 0; load_checksum = 0;
    retired_total = 0; committed_instr = 0; committed_loads = 0; committed_stores = 0;
    snap_instr = 0; snap_loads = 0; snap_stores = 0; snap_cycle = 0;
    l1d_load_grants = 0; l1d_load_kills = 0; l1d_load_rvalids = 0; l1d_store_grants = 0;
    l1d_load_misses = 0; l1d_load_nc = 0; l1d_ptw_misses = 0; l1d_writes_out = 0;
    l15_load_req = 0; l15_nc_load_req = 0; l15_ifill_req = 0; l15_store_req = 0; l15_nc_store_req = 0; l15_amo_req = 0; l15_other_req = 0;
    noc1_load_lines = 0; noc1_nc_loads = 0; noc1_prefetch_loads = 0; noc1_ifills = 0; noc1_writethroughs = 0;
    noc1_store_upgrades = 0; noc1_store_fills = 0; noc1_wb_guards = 0; noc1_other = 0; noc3_writebacks = 0; noc3_other = 0;
    lat_start = 0; lat_sum_all = 0; lat_n_all = 0; lat_sum_hit = 0; lat_n_hit = 0; lat_sum_miss = 0; lat_n_miss = 0;
    lat_sum_l15m = 0; lat_n_l15m = 0; lat_pending = 0; lat_l1d_miss = 0; lat_l15_miss = 0;
    tohost_raw = 0; tohost_value = 0;
  end

  always @(posedge clk) begin
    if (!finished) begin
      clock_edges = clock_edges + 1;

      // ---- load check, once, at the first clock edge (my_top.cpp loads mem.image before the first tick) ----
      if (!checksum_done) begin
        checksum_done = 1'b1;
        for (k = 0; k < image_bytes; k = k + 8) begin
          word = read_64b_call(program_base + k);            // big-endian by address: bits 63:56 = byte at +0
          for (b = 0; b < 8; b = b + 1)
            load_checksum = load_checksum + word[63 - 8*b -: 8] * (((k + b) % CHECKSUM_MODULUS) + 1);
        end
        $display("SB load_checksum_at_start=%0d", load_checksum);
      end

      if (core_rst_n) cycles = cycles + 1;

      // ---- 1. commit port (NR_COMMIT_PORTS = 2 in ariane_pkg.sv; port 0 first, so a snapshot at a store on port 0
      //         does not include port 1 of the same cycle) ----
      count_commit(`SB_CVA6.commit_ack[0], `SB_CVA6.commit_instr_id_commit[0].ex.valid,
                   `SB_CVA6.commit_instr_id_commit[0].pc, `SB_CVA6.commit_instr_id_commit[0].fu);
      count_commit(`SB_CVA6.commit_ack[1], `SB_CVA6.commit_instr_id_commit[1].ex.valid,
                   `SB_CVA6.commit_instr_id_commit[1].pc, `SB_CVA6.commit_instr_id_commit[1].fu);

      if (program_started) begin
        // ---- 2. CVA6 L1D (wt_dcache): port 0 = PTW, 1 = load unit, 2 = store unit / write buffer ----
        // latency sample end first (a new grant may come in the same cycle as the answer)
        if (lat_pending && `SB_L1D.req_ports_o[1].data_rvalid) begin
          lat_pending = 1'b0;
          lat_sum_all = lat_sum_all + (cycles - lat_start); lat_n_all = lat_n_all + 1;
          if (lat_l1d_miss) begin
            lat_sum_miss = lat_sum_miss + (cycles - lat_start); lat_n_miss = lat_n_miss + 1;
            if (lat_l15_miss) begin lat_sum_l15m = lat_sum_l15m + (cycles - lat_start); lat_n_l15m = lat_n_l15m + 1; end
          end else begin
            lat_sum_hit = lat_sum_hit + (cycles - lat_start); lat_n_hit = lat_n_hit + 1;
          end
        end
        if (`SB_L1D.req_ports_o[1].data_rvalid) l1d_load_rvalids = l1d_load_rvalids + 1;
        if (`SB_L1D.req_ports_i[1].kill_req) begin l1d_load_kills = l1d_load_kills + 1; lat_pending = 1'b0; end
        if (`SB_L1D.req_ports_i[1].data_req && `SB_L1D.req_ports_o[1].data_gnt) begin
          l1d_load_grants = l1d_load_grants + 1;
          lat_pending = 1'b1; lat_start = cycles; lat_l1d_miss = 1'b0; lat_l15_miss = 1'b0;
        end
        if (`SB_L1D.req_ports_i[2].data_req && `SB_L1D.req_ports_o[2].data_gnt) l1d_store_grants = l1d_store_grants + 1;
        if (`SB_L1D.miss_req[1] && `SB_L1D.miss_ack[1]) begin
          if (`SB_L1D.miss_nc[1]) l1d_load_nc = l1d_load_nc + 1;
          else begin l1d_load_misses = l1d_load_misses + 1; lat_l1d_miss = 1'b1; end
        end
        if (`SB_L1D.miss_req[0] && `SB_L1D.miss_ack[0]) l1d_ptw_misses = l1d_ptw_misses + 1;
        if (`SB_L1D.miss_req[2] && `SB_L1D.miss_ack[2] && `SB_L1D.miss_we[2]) l1d_writes_out = l1d_writes_out + 1;

        // ---- 3. CVA6 -> L1.5 requests (accepted = val & header_ack) ----
        if (`SB_TILE.transducer_l15_val && `SB_TILE.l15_transducer_header_ack) begin
          case (`SB_TILE.transducer_l15_rqtype)
            RQ_LOAD:  if (`SB_TILE.transducer_l15_nc) l15_nc_load_req = l15_nc_load_req + 1; else l15_load_req = l15_load_req + 1;
            RQ_IMISS: l15_ifill_req = l15_ifill_req + 1;
            RQ_STORE: if (`SB_TILE.transducer_l15_nc) l15_nc_store_req = l15_nc_store_req + 1; else l15_store_req = l15_store_req + 1;
            RQ_AMO:   l15_amo_req = l15_amo_req + 1;
            default:  l15_other_req = l15_other_req + 1;
          endcase
        end

        // ---- 4. L1.5 -> L2 (NoC1 requests, L1.5 source only; NoC3 write-backs) ----
        if (`SB_NOC1.noc1buffer_noc1encoder_req_val && `SB_NOC1.noc1encoder_noc1buffer_req_ack) begin
          case (`SB_NOC1.noc1buffer_noc1encoder_req_type)
            N1_LD: begin
              if (`SB_NOC1.noc1buffer_noc1encoder_req_non_cacheable) noc1_nc_loads = noc1_nc_loads + 1;
              else if (`SB_NOC1.noc1buffer_noc1encoder_req_prefetch) noc1_prefetch_loads = noc1_prefetch_loads + 1;
              else begin noc1_load_lines = noc1_load_lines + 1; if (lat_pending) lat_l15_miss = 1'b1; end
            end
            N1_IFILL:      noc1_ifills = noc1_ifills + 1;
            N1_WRITETHRU:  noc1_writethroughs = noc1_writethroughs + 1;
            N1_ST_UPGRADE: noc1_store_upgrades = noc1_store_upgrades + 1;
            N1_ST_FILL:    noc1_store_fills = noc1_store_fills + 1;
            N1_WB_GUARD:   noc1_wb_guards = noc1_wb_guards + 1;
            default:       noc1_other = noc1_other + 1;
          endcase
        end
        if (`SB_NOC3.l15_noc3encoder_req_val && `SB_NOC3.noc3encoder_l15_req_ack) begin
          if (`SB_NOC3.l15_noc3encoder_req_type == N3_WRITEBACK) noc3_writebacks = noc3_writebacks + 1;
          else noc3_other = noc3_other + 1;
        end
      end

      // ---- progress line (log only) ----
      if (progress_every != 0 && (clock_edges % progress_every) == 0)
        $display("SBP edges=%0d cycles=%0d instr=%0d loads=%0d stores=%0d l15_lines=%0d", clock_edges, cycles,
                 committed_instr, committed_loads, committed_stores, noc1_load_lines + noc1_store_fills);

      // ---- end conditions: tohost store accepted by the L1.5 (any time), then the limits ----
      if (`SB_TILE.transducer_l15_val && `SB_TILE.l15_transducer_header_ack &&
          `SB_TILE.transducer_l15_rqtype == RQ_STORE && tohost != 64'h0 &&
          `SB_TILE.transducer_l15_address[39:3] == tohost[39:3]) begin
        tohost_raw = `SB_TILE.transducer_l15_data;
        // undo swendian64 of wt_l15_adapter.sv (SwapEndianess = 1): byte 0 <-> byte 7, ...
        tohost_value = {tohost_raw[7:0], tohost_raw[15:8], tohost_raw[23:16], tohost_raw[31:24],
                        tohost_raw[39:32], tohost_raw[47:40], tohost_raw[55:48], tohost_raw[63:56]};
        finish_run("tohost");
      end
      else if (clock_edges >= max_cycles) finish_run("max_cycles");
      else if (program_started && (cycles - last_commit_cycle) > stall_cycles) finish_run("stall");
      else if (!program_started && cycles > never_started_cycles) finish_run("never_started");
    end
  end
endmodule

`undef SB_TILE
`undef SB_CVA6
`undef SB_L1D
`undef SB_NOC1
`undef SB_NOC3
