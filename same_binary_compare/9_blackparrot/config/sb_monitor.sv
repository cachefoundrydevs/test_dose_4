// =====================================================================================================================
// sb_monitor.sv - way 9 (BlackParrot) of same_binary_compare: commit and L1 D-cache counters, end on the tohost store
// =====================================================================================================================
// IN SIMPLE WORDS
//   A passive observer. It is "bound" into every bp_be_top (one core here), like BlackParrot's own nonsynth monitors
//   (bp_be_nonsynth_cosim / _watchdog are bound the same way in testbench.sv). It only READS signals; it never drives
//   the design. It counts:
//     - committed instructions, loads, stores (the commit port, bp_be_top.calculator.commit_pkt_o)
//     - what the L1 D-cache (calculator.pipe_mem.dcache, module bp_be_dcache) sees and does: lookups in the TV stage,
//       hits, miss requests sent to the cache engine (UCE), requests that missed while the one MSHR was busy and were
//       replayed, uncached requests, line fills, fill beats, dirty-line reads (write-backs), late (snoop) returns
//   When the committed store to the ELF's "tohost" word is seen it takes a snapshot of every counter (the comparison
//   uses the snapshot), keeps simulating DRAIN cycles, prints everything as "SB key=value" lines and calls $finish.
//
// HOW IT IS ADDED  config/overlay.pl puts this file into the WORK copy (bp_top/test/common/sb_monitor.sv), adds it to the
//   file list before testbench.sv and inserts into testbench.sv (before its last endmodule):
//       bind bp_be_top sb_monitor #(.bp_params_p(bp_params_p)) sb_mon (.clk_i(clk_i), .reset_i(reset_i));
//   A module-wide bind (no instance list): Verilator 5.036 does not support "bind module:instance" (testbench.sv note).
//
// PLUSARGS (read once at time 0)
//   +tohost=<hex>        address of the tohost word (from the ELF, no 0x). Missing = no end detection (cycle limit only)
//   +sb_max_cycles=<n>   end the run with end_reason=cycle_limit after n core cycles (default 20 000 000)
//   +sb_drain_cycles=<n> cycles simulated after the tohost store commits, before $finish (default 2000)
//
// OUTPUT (stdout, one line each; run.sh greps "^SB ")
//   SB_SHAPE dcache sets=.. assoc=.. block_bits=.. fill_bits=.. kbytes=..      (time 0: the elaborated parameters)
//   SB key=value ...   (decimal unless the key ends in _hex)
//
// CLOCKS  The commit port is sampled on posedge clk_i (the core clock of bp_be_top). The D-cache runs on
//   negedge_clk = ~clk_i (bp_be_pipe_mem.sv line "wire negedge_clk = ~clk_i;"), so its events are sampled on
//   negedge clk_i, i.e. on the D-cache's own rising edge, with the values of the cycle that ends there.
//
// EVERY PROBED PATH (checked against the sources by config/check_hier_paths.pl; module in brackets):
//   calculator.commit_pkt_o [bp_be_calculator_top]                 calculator.pipe_mem.dcache.* [bp_be_dcache]:
//   v_tv_r snoop_tv_r uncached_tv_r decode_tv_r cache_hit_tv paddr_tv_r st_data_tv_r v_o late_o
//   cache_req_o cache_req_v_o cache_req_yumi_i cache_req_metadata_o cache_req_metadata_v_o
//   tag_mem_pkt_i tag_mem_pkt_v_i tag_mem_pkt_yumi_o data_mem_pkt_i data_mem_pkt_v_i data_mem_pkt_yumi_o
//
// EXAMPLE  (inside the simulator command line) ./simsc +init_mem=prog.mem +tohost=80001000 +sb_max_cycles=20000000
// NOT RUN  Written offline on 2026-12-18 against the src/ copy of black-parrot 4a2cef1; never compiled.
// =====================================================================================================================

`include "bp_common_defines.svh"
`include "bp_be_defines.svh"

module sb_monitor
 import bp_common_pkg::*;
 import bp_be_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg   // default e_bp_default_cfg: the configuration of the core
   `declare_bp_proc_params(bp_params_p)
   )
  (input clk_i                                            // in, 1 bit: core clock of bp_be_top (rising edge = commit)
   , input reset_i                                        // in, 1 bit: synchronous reset of bp_be_top, active high
   );

  // The same struct declarations bp_be_pipe_mem.sv makes (commit packet, D-cache engine packets)
  `declare_bp_core_if(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p);
  `declare_bp_be_if(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p, fetch_ptr_p, issue_ptr_p);
  `declare_bp_be_dcache_engine_if(paddr_width_p, dcache_tag_width_p, dcache_sets_p, dcache_assoc_p, dword_width_gp, dcache_block_width_p, dcache_fill_width_p, dcache_req_id_width_p);

  // -------------------------------------------------------------------------------------------------------------------
  // Snoop: commit port (the cosim monitor reads the same signal: "calculator.commit_pkt_o")
  // -------------------------------------------------------------------------------------------------------------------
  wire bp_be_commit_pkt_s commit_snoop = calculator.commit_pkt_o;   // one packet per cycle (in-order, 1 commit)
  wire [31:0] commit_instr_bits = commit_snoop.instr;                // 32-bit encoding of the committing instruction
  wire [6:0]  commit_opcode     = commit_instr_bits[6:0];            // RISC-V major opcode
  wire [4:0]  commit_amo_funct5 = commit_instr_bits[31:27];          // AMO: 00010 = LR, 00011 = SC

  // -------------------------------------------------------------------------------------------------------------------
  // Snoop: L1 D-cache internals (bp_be_dcache.sv names; the upstream dcache tracer reads the same kind of names)
  // -------------------------------------------------------------------------------------------------------------------
`define SB_DC calculator.pipe_mem.dcache
  wire                                dc_valid_tv       = `SB_DC.v_tv_r;          // a request is in the TV stage
  wire                                dc_snoop_tv       = `SB_DC.snoop_tv_r;      // ... and it is the late (fill) replay
  wire                                dc_uncached_tv    = `SB_DC.uncached_tv_r;   // ... and it is uncached
  wire bp_be_dcache_decode_s          dc_decode_tv      = `SB_DC.decode_tv_r;     // ... its decoded operation
  wire                                dc_hit_tv         = `SB_DC.cache_hit_tv;    // TV stage finished without a miss
  wire [paddr_width_p-1:0]            dc_paddr_tv       = `SB_DC.paddr_tv_r;      // physical address in TV
  wire [dword_width_gp-1:0]           dc_store_data_tv  = `SB_DC.st_data_tv_r;    // raw store data (rs2) in TV
  wire                                dc_valid_out      = `SB_DC.v_o;             // data / completion returned
  wire                                dc_late_out       = `SB_DC.late_o;          // ... through the late (snoop) path
  wire bp_be_dcache_req_s             dc_req            = `SB_DC.cache_req_o;     // request to the cache engine
  wire                                dc_req_valid      = `SB_DC.cache_req_v_o;
  wire                                dc_req_accept     = `SB_DC.cache_req_yumi_i;
  wire bp_be_dcache_req_metadata_s    dc_req_meta       = `SB_DC.cache_req_metadata_o;   // victim way + dirty, 1 cycle later
  wire                                dc_req_meta_valid = `SB_DC.cache_req_metadata_v_o;
  wire bp_be_dcache_tag_mem_pkt_s     dc_tag_pkt        = `SB_DC.tag_mem_pkt_i;   // engine -> tag array
  wire                                dc_tag_pkt_valid  = `SB_DC.tag_mem_pkt_v_i;
  wire                                dc_tag_pkt_accept = `SB_DC.tag_mem_pkt_yumi_o;
  wire bp_be_dcache_data_mem_pkt_s    dc_data_pkt       = `SB_DC.data_mem_pkt_i;  // engine -> data array (fill / read)
  wire                                dc_data_pkt_valid = `SB_DC.data_mem_pkt_v_i;
  wire                                dc_data_pkt_accept= `SB_DC.data_mem_pkt_yumi_o;
`undef SB_DC

  // -------------------------------------------------------------------------------------------------------------------
  // Plusargs
  // -------------------------------------------------------------------------------------------------------------------
  logic [63:0] tohost_addr;            // +tohost=<hex>
  logic        tohost_given;           // 1 = +tohost was given
  longint      max_cycles;             // +sb_max_cycles
  longint      drain_cycles;           // +sb_drain_cycles
  initial
    begin
      tohost_addr  = '0;
      tohost_given = $value$plusargs("tohost=%h", tohost_addr);
      if (!$value$plusargs("sb_max_cycles=%d", max_cycles)) max_cycles = 20000000;
      if (!$value$plusargs("sb_drain_cycles=%d", drain_cycles)) drain_cycles = 2000;
      $display("SB_SHAPE dcache sets=%0d assoc=%0d block_bits=%0d fill_bits=%0d kbytes=%0d mshr=%0d"
               , dcache_sets_p, dcache_assoc_p, dcache_block_width_p, dcache_fill_width_p
               , (dcache_sets_p * dcache_assoc_p * dcache_block_width_p) / 8192, dcache_mshr_p);
      $display("SB tohost_given=%0d", tohost_given);
      $display("SB tohost_addr_hex=%0h", tohost_addr);
    end

  // -------------------------------------------------------------------------------------------------------------------
  // Counters: index constants, one array for the live values and one for the snapshot at the tohost store
  // -------------------------------------------------------------------------------------------------------------------
  localparam int C_INSTR          = 0;   // committed instructions (instret)
  localparam int C_LOADS          = 1;   // committed loads: LOAD, LOAD-FP, LR
  localparam int C_STORES         = 2;   // committed stores: STORE, STORE-FP, SC
  localparam int C_AMOS           = 3;   // committed AMOs other than LR / SC
  localparam int C_EXCEPTIONS     = 4;   // commit packets with exception or interrupt (traps taken)
  localparam int C_DC_LOAD_PASS   = 5;   // cacheable load lookups in TV, first pass (incl. wrong path and replays)
  localparam int C_DC_LOAD_HIT    = 6;   // ... finished in TV without a miss
  localparam int C_DC_LOAD_MISS   = 7;   // e_miss_load requests accepted by the engine (a line fetch)
  localparam int C_DC_LOAD_HELD   = 8;   // load passes that missed while the engine was busy (no request, replayed)
  localparam int C_DC_STORE_PASS  = 9;   // cacheable store / SC / AMO lookups in TV, first pass
  localparam int C_DC_STORE_HIT   = 10;  // ... finished in TV without a miss
  localparam int C_DC_STORE_MISS  = 11;  // e_miss_store requests accepted by the engine
  localparam int C_DC_STORE_HELD  = 12;  // store passes that missed while the engine was busy (replayed)
  localparam int C_DC_UC_LOADS    = 13;  // e_uc_load requests accepted (uncached loads: UART LSR polls)
  localparam int C_DC_UC_STORES   = 14;  // e_uc_store requests accepted (uncached stores: UART THR writes)
  localparam int C_DC_OTHER_REQ   = 15;  // other accepted engine requests (uc_amo, cache ops, write-through)
  localparam int C_DC_FILLS       = 16;  // tag_mem set_tag packets accepted = lines installed by a fill
  localparam int C_DC_FILL_BEATS  = 17;  // data_mem write packets accepted (fill_width bits each)
  localparam int C_DC_DIRTY_READS = 18;  // data_mem read packets accepted (the engine reads a dirty line to write it back)
  localparam int C_DC_UC_RETURNS  = 19;  // data_mem uncached packets accepted (uncached load data)
  localparam int C_DC_DIRTY_VICT  = 20;  // miss requests whose victim way was dirty (metadata, 1 cycle after accept)
  localparam int C_DC_LATE        = 21;  // v_o through the late (snoop) path: missed loads completed by the fill
  localparam int C_DC_TV_UNCACHED = 22;  // TV first passes that were uncached (loads and stores)
  localparam int C_NUM            = 23;  // number of counters

  // Two arrays so that each is written by ONE always_ff (commit side: posedge, D-cache side: negedge); an index
  // belongs to exactly one of them (C_INSTR .. C_EXCEPTIONS: commit side, the rest: D-cache side).
  localparam int C_LAST_COMMIT = C_EXCEPTIONS;
  longint unsigned commit_count [C_NUM];  // running counters of the commit side
  longint unsigned dc_count [C_NUM];      // running counters of the D-cache side
  longint unsigned snap_count [C_NUM];   // copy at the tohost store commit

  function automatic longint unsigned live_value(input int index);
    return (index <= C_LAST_COMMIT) ? commit_count[index] : dc_count[index];
  endfunction

  function automatic string counter_name(input int index);
    case (index)
      C_INSTR:          return "committed_instr";
      C_LOADS:          return "committed_loads";
      C_STORES:         return "committed_stores";
      C_AMOS:           return "committed_amos";
      C_EXCEPTIONS:     return "trace_exceptions";
      C_DC_LOAD_PASS:   return "dc_load_lookups";
      C_DC_LOAD_HIT:    return "dc_load_hits";
      C_DC_LOAD_MISS:   return "dc_load_miss_requests";
      C_DC_LOAD_HELD:   return "dc_load_held";
      C_DC_STORE_PASS:  return "dc_store_lookups";
      C_DC_STORE_HIT:   return "dc_store_hits";
      C_DC_STORE_MISS:  return "dc_store_miss_requests";
      C_DC_STORE_HELD:  return "dc_store_held";
      C_DC_UC_LOADS:    return "dc_uncached_loads";
      C_DC_UC_STORES:   return "dc_uncached_stores";
      C_DC_OTHER_REQ:   return "dc_other_requests";
      C_DC_FILLS:       return "dc_fills";
      C_DC_FILL_BEATS:  return "dc_fill_beats";
      C_DC_DIRTY_READS: return "dc_dirty_line_reads";
      C_DC_UC_RETURNS:  return "dc_uncached_returns";
      C_DC_DIRTY_VICT:  return "dc_dirty_victims";
      C_DC_LATE:        return "dc_late_returns";
      C_DC_TV_UNCACHED: return "dc_uncached_lookups";
      default:          return "unknown";
    endcase
  endfunction

  // -------------------------------------------------------------------------------------------------------------------
  // Commit side (posedge clk_i)
  // -------------------------------------------------------------------------------------------------------------------
  wire committed        = commit_snoop.instret;                                    // instruction retired this cycle
  wire is_lr            = (commit_opcode == 7'b0101111) && (commit_amo_funct5 == 5'b00010);
  wire is_sc            = (commit_opcode == 7'b0101111) && (commit_amo_funct5 == 5'b00011);
  wire is_amo_other     = (commit_opcode == 7'b0101111) && !is_lr && !is_sc;
  wire is_load          = (commit_opcode == 7'b0000011) || (commit_opcode == 7'b0000111) || is_lr;
  wire is_store         = (commit_opcode == 7'b0100011) || (commit_opcode == 7'b0100111) || is_sc;
  wire [63:0] commit_address = 64'(commit_snoop.vaddr);                           // rs1 + imm (pipe_sys retire_vaddr_r)
  wire tohost_store     = committed && is_store && tohost_given
                          && (commit_address[vaddr_width_p-1:0] == tohost_addr[vaddr_width_p-1:0]);

  longint unsigned cycle_count;          // core cycles since reset was released
  longint unsigned first_commit_cycle;   // cycle of the first committed instruction
  logic            first_commit_seen;
  logic [63:0]     first_commit_pc;
  logic [63:0]     last_commit_pc;
  logic            end_seen;             // tohost store committed
  longint unsigned end_cycle;            // ... at this cycle
  longint unsigned drain_left;
  logic            finished;             // SB lines already printed

  initial
    begin
      for (int i = 0; i < C_NUM; i++) begin commit_count[i] = 0; dc_count[i] = 0; snap_count[i] = 0; end
      cycle_count = 0; first_commit_cycle = 0; first_commit_seen = 0; first_commit_pc = '0; last_commit_pc = '0;
      end_seen = 0; end_cycle = 0; drain_left = 0; finished = 0;
    end

  // -------------------------------------------------------------------------------------------------------------------
  // D-cache side (negedge clk_i = rising edge of the D-cache clock): tohost value seen in TV
  // -------------------------------------------------------------------------------------------------------------------
  logic        tohost_value_found;       // a store to the tohost dword finished in TV
  logic [63:0] tohost_value;             // its raw store data (rs2); run.sh uses the low word
  logic        last_accept_was_miss;     // the last accepted engine request was e_miss_load / e_miss_store
  initial begin tohost_value_found = 0; tohost_value = '0; last_accept_was_miss = 0; end

  wire tv_first_pass   = dc_valid_tv && !dc_snoop_tv && !dc_decode_tv.ptw_op && !dc_decode_tv.cache_op;
  wire tv_load_pass    = tv_first_pass && !dc_uncached_tv && dc_decode_tv.load_op && !dc_decode_tv.store_op;
  wire tv_store_pass   = tv_first_pass && !dc_uncached_tv && dc_decode_tv.store_op;
  wire req_accepted    = dc_req_valid && dc_req_accept;
  wire req_miss_load   = req_accepted && (dc_req.msg_type == e_miss_load);
  wire req_miss_store  = req_accepted && (dc_req.msg_type == e_miss_store);
  wire req_uc_load     = req_accepted && (dc_req.msg_type == e_uc_load);
  wire req_uc_store    = req_accepted && (dc_req.msg_type == e_uc_store);
  wire tag_fill        = dc_tag_pkt_valid && dc_tag_pkt_accept && (dc_tag_pkt.opcode == e_cache_tag_mem_set_tag);
  wire data_fill_beat  = dc_data_pkt_valid && dc_data_pkt_accept && (dc_data_pkt.opcode == e_cache_data_mem_write);
  wire data_dirty_read = dc_data_pkt_valid && dc_data_pkt_accept && (dc_data_pkt.opcode == e_cache_data_mem_read);
  wire data_uc_return  = dc_data_pkt_valid && dc_data_pkt_accept && (dc_data_pkt.opcode == e_cache_data_mem_uncached);
  wire tohost_in_tv    = dc_valid_tv && dc_hit_tv && dc_decode_tv.store_op && tohost_given
                         && (dc_paddr_tv[paddr_width_p-1:3] == tohost_addr[paddr_width_p-1:3]);

  always_ff @(negedge clk_i)
    if (!reset_i && !finished)
      begin
        dc_count[C_DC_LOAD_PASS]   <= dc_count[C_DC_LOAD_PASS]   + tv_load_pass;
        dc_count[C_DC_LOAD_HIT]    <= dc_count[C_DC_LOAD_HIT]    + (tv_load_pass && dc_hit_tv);
        dc_count[C_DC_LOAD_HELD]   <= dc_count[C_DC_LOAD_HELD]   + (tv_load_pass && !dc_hit_tv && !req_accepted);
        dc_count[C_DC_STORE_PASS]  <= dc_count[C_DC_STORE_PASS]  + tv_store_pass;
        dc_count[C_DC_STORE_HIT]   <= dc_count[C_DC_STORE_HIT]   + (tv_store_pass && dc_hit_tv);
        dc_count[C_DC_STORE_HELD]  <= dc_count[C_DC_STORE_HELD]  + (tv_store_pass && !dc_hit_tv && !req_accepted);
        dc_count[C_DC_TV_UNCACHED] <= dc_count[C_DC_TV_UNCACHED] + (tv_first_pass && dc_uncached_tv);
        dc_count[C_DC_LOAD_MISS]   <= dc_count[C_DC_LOAD_MISS]   + req_miss_load;
        dc_count[C_DC_STORE_MISS]  <= dc_count[C_DC_STORE_MISS]  + req_miss_store;
        dc_count[C_DC_UC_LOADS]    <= dc_count[C_DC_UC_LOADS]    + req_uc_load;
        dc_count[C_DC_UC_STORES]   <= dc_count[C_DC_UC_STORES]   + req_uc_store;
        dc_count[C_DC_OTHER_REQ]   <= dc_count[C_DC_OTHER_REQ]
                                        + (req_accepted && !req_miss_load && !req_miss_store && !req_uc_load && !req_uc_store);
        dc_count[C_DC_FILLS]       <= dc_count[C_DC_FILLS]       + tag_fill;
        dc_count[C_DC_FILL_BEATS]  <= dc_count[C_DC_FILL_BEATS]  + data_fill_beat;
        dc_count[C_DC_DIRTY_READS] <= dc_count[C_DC_DIRTY_READS] + data_dirty_read;
        dc_count[C_DC_UC_RETURNS]  <= dc_count[C_DC_UC_RETURNS]  + data_uc_return;
        dc_count[C_DC_DIRTY_VICT]  <= dc_count[C_DC_DIRTY_VICT]
                                        + (dc_req_meta_valid && last_accept_was_miss && dc_req_meta.dirty);
        dc_count[C_DC_LATE]        <= dc_count[C_DC_LATE]        + (dc_valid_out && dc_late_out);
        if (req_accepted) last_accept_was_miss <= req_miss_load || req_miss_store;
        if (tohost_in_tv && !tohost_value_found)   // also after end_seen: a missed tohost store may finish late (fill replay)
          begin
            tohost_value_found <= 1'b1;
            tohost_value       <= dc_store_data_tv;
          end
      end

  // -------------------------------------------------------------------------------------------------------------------
  // Printing
  // -------------------------------------------------------------------------------------------------------------------
  task automatic print_all(input string end_reason);
    for (int i = 0; i < C_NUM; i++)
      $display("SB %s=%0d", counter_name(i), (end_seen ? snap_count[i] : live_value(i)));
    for (int i = 0; i < C_NUM; i++)
      $display("SB %s_total=%0d", counter_name(i), live_value(i));
    $display("SB end_reason=%s", end_reason);
    $display("SB end_found=%0d", end_seen);
    $display("SB end_cycle=%0d", end_cycle);
    $display("SB last_cycle=%0d", cycle_count);
    $display("SB program_start_cycle=%0d", first_commit_cycle);
    $display("SB first_commit_pc_hex=%0h", first_commit_pc);
    $display("SB last_commit_pc_hex=%0h", last_commit_pc);
    $display("SB tohost_value_found=%0d", tohost_value_found);
    $display("SB tohost_value=%0d", tohost_value[31:0]);
    $display("SB tohost_value64_hex=%0h", tohost_value);
    $display("SB max_cycles_cap=%0d", max_cycles);
    $display("SB drain_cycles=%0d", drain_cycles);
  endtask

  always_ff @(posedge clk_i)
    if (!reset_i && !finished)
      begin
        cycle_count <= cycle_count + 1;
        commit_count[C_INSTR]      <= commit_count[C_INSTR]      + committed;
        commit_count[C_LOADS]      <= commit_count[C_LOADS]      + (committed && is_load);
        commit_count[C_STORES]     <= commit_count[C_STORES]     + (committed && is_store);
        commit_count[C_AMOS]       <= commit_count[C_AMOS]       + (committed && is_amo_other);
        commit_count[C_EXCEPTIONS] <= commit_count[C_EXCEPTIONS] + (commit_snoop.exception || commit_snoop._interrupt);
        if (committed)
          begin
            last_commit_pc <= 64'(commit_snoop.pc);
            if (!first_commit_seen)
              begin
                first_commit_seen  <= 1'b1;
                first_commit_cycle <= cycle_count;
                first_commit_pc    <= 64'(commit_snoop.pc);
              end
          end
        if (tohost_store && !end_seen)
          begin
            // snapshot INCLUDING this store (the D-cache already finished it: a store commits after its TV hit)
            for (int i = 0; i < C_NUM; i++) snap_count[i] <= live_value(i);
            snap_count[C_INSTR]  <= commit_count[C_INSTR] + 1;
            snap_count[C_STORES] <= commit_count[C_STORES] + 1;
            end_seen   <= 1'b1;
            end_cycle  <= cycle_count;
            drain_left <= drain_cycles;
          end
        else if (end_seen)
          begin
            if (drain_left == 0)
              begin
                print_all("tohost");
                finished <= 1'b1;
                $finish;
              end
            else
              drain_left <= drain_left - 1;
          end
        if (!end_seen && cycle_count >= max_cycles)
          begin
            print_all("cycle_limit");
            finished <= 1'b1;
            $finish;
          end
      end

  // Another monitor ended the run first (upstream watchdog stall, perf limit, host "finish" write): print anyway
  final
    if (!finished)
      print_all(end_seen ? "finish_during_drain" : "finish_by_other_monitor");

endmodule
