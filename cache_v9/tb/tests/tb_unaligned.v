`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_unaligned;
    localparam SETS    = `L1D_SETS;
    localparam WAYS    = `L1D_WAYS;
    localparam LSU_BUF = `L1D_LSU_BUF_DEPTH;
    localparam MSHR    = `L1D_MSHR_ENTRIES;
    localparam NCE     = 2;
    localparam VCS     = `L1D_VC_SLOTS;
    localparam RFIFO   = `L1D_RESP_FIFO_DEPTH;
`ifdef SEED
    localparam SEED0 = `SEED;
`else
    localparam SEED0 = 1;
`endif
`ifdef EXPECT_CHUNK_BUG
    localparam EXPECT_BUG = 1;
`else
    localparam EXPECT_BUG = 0;
`endif
`ifdef PREFETCH_ON
    localparam PROVE_PATH = 0;
`else
    localparam PROVE_PATH = 1;
`endif
`include "tb_ports_common.vh"
`include "tb_spec_common.vh"
    localparam PATHS         = 10;
    localparam P_LOAD_MISS   = 0;
    localparam P_LOAD_HIT    = 1;
    localparam P_LR_MISS     = 2;
    localparam P_LR_HIT      = 3;
    localparam P_VC_LOAD     = 4;
    localparam P_STORE_HIT   = 5;
    localparam P_STORE_MISS  = 6;
    localparam P_VC_STORE    = 7;
    localparam P_ST_LD_HIT   = 8;
    localparam P_ST_LD_MISS  = 9;
    localparam CHUNK_BYTES   = 16;
    localparam WORD_BYTES    = 8;
    localparam SETTLE_CYCLES = 30;
    localparam PAIRS_ALL     = 245;
    localparam PAIRS_LR      = 118;
    localparam BUG_LOADS     = 33;
    localparam BUG_LRS       = 30;
    integer pairs_run     [0:PATHS-1];
    integer pairs_wrong   [0:PATHS-1];
    integer pairs_unexpected [0:PATHS-1];
    integer path_errors   [0:PATHS-1];
    integer path_idx;
    integer not_next_cycle;
    integer slow_hits;
    integer contract_errors;
    integer fill_idx;
    integer size_code;
    integer size_bytes;
    integer start_byte;
    integer pair_number;
    reg [ADDR_WIDTH-1:0] test_line;
    integer entry_test;
    integer entry_after;
    integer reads_before;
    integer vc_answers_before;
    integer vc_swaps_before;
    integer line_wrong;
    integer overlap_byte;
    wire [NB-1:0] vc_answer_pulse;
    wire [NB-1:0] vc_swap_pulse;
    integer       vc_answer_count;
    integer       vc_swap_count;
    integer       probe_idx;
    genvar        probe_bank;
    generate
        for (probe_bank = 0; probe_bank < NB;
             probe_bank = probe_bank + 1) begin : g_stage2_probe
            assign vc_answer_pulse[probe_bank] =
                dut.u_dcache.g_bank[probe_bank].u_bank.u_bank_s2.s2_rsp_valid &
                dut.u_dcache.g_bank[probe_bank].u_bank.u_bank_s2.rsp_from_vc;
            assign vc_swap_pulse[probe_bank] =
                dut.u_dcache.g_bank[probe_bank].u_bank.u_bank_s2.vc_swap_start;
        end
    endgenerate
    initial begin : probe_clear_proc
        vc_answer_count = 0;
        vc_swap_count   = 0;
        contract_errors = 0;
    end
    always @(posedge clk) begin : stage2_probe_proc
        if (!rst) begin
            for (probe_idx = 0; probe_idx < NB; probe_idx = probe_idx + 1)
            begin
                if (vc_answer_pulse[probe_idx] === 1'b1)
                    vc_answer_count = vc_answer_count + 1;
                if (vc_swap_pulse[probe_idx] === 1'b1)
                    vc_swap_count = vc_swap_count + 1;
            end
        end
    end
    integer contract_port;
    integer contract_end;
    always @(posedge clk) begin : contract_proc
        if (!rst) begin
            for (contract_port = 0; contract_port < VPU_PORT;
                 contract_port = contract_port + 1)
                if (req_valid[contract_port]) begin
                    contract_end = req_addr[contract_port*ADDR_WIDTH +: 6] +
                                   (1 << req_size[contract_port*2 +: 2]);
                    if (contract_end > LINE) begin
                        contract_errors = contract_errors + 1;
                        $display("CONTRACT port %0d address %h size %0d leaves the line",
                                 contract_port,
                                 req_addr[contract_port*ADDR_WIDTH +: ADDR_WIDTH],
                                 req_size[contract_port*2 +: 2]);
                    end
                end
        end
    end
`ifndef PREFETCH_ON
    initial begin : prefetch_off_proc
        force dut.prefetch_on = 1'b0;
    end
`endif
    function [7:0] start_value;
        input integer byte_addr;
        begin
            start_value = 1 + (((byte_addr / LINE) * 67 +
                                (byte_addr % LINE) * 3) % 127);
        end
    endfunction
    function [8*10-1:0] path_name;
        input integer path;
        begin
            case (path)
                P_LOAD_MISS:  path_name = "load_miss";
                P_LOAD_HIT:   path_name = "load_hit";
                P_LR_MISS:    path_name = "lr_miss";
                P_LR_HIT:     path_name = "lr_hit";
                P_VC_LOAD:    path_name = "vc_load";
                P_STORE_HIT:  path_name = "store_hit";
                P_STORE_MISS: path_name = "store_miss";
                P_VC_STORE:   path_name = "vc_store";
                P_ST_LD_HIT:  path_name = "st_ld_hit";
                default:      path_name = "st_ld_miss";
            endcase
        end
    endfunction
    function [ADDR_WIDTH-1:0] pair_line;
        input integer tag;
        begin
            pair_line = line_addr(tag, pair_number / NB, pair_number % NB);
        end
    endfunction
    function [WDW-1:0] store_word;
        input [ADDR_WIDTH-1:0] a;
        integer k;
        begin
            for (k = 0; k < WORD_BYTES; k = k + 1)
                store_word[k*8 +: 8] = (k < size_bytes) ?
                    (ref_mem[a[MEM_BITS-1:0] + k] | 8'h80) : 8'hEE;
        end
    endfunction
    function [WDW-1:0] old_answer;
        input [WDW-1:0] right_answer;
        integer k;
        begin
            old_answer = right_answer;
            for (k = 0; k < WORD_BYTES; k = k + 1)
                if ((start_byte % CHUNK_BYTES) + k >= CHUNK_BYTES)
                    old_answer[k*8 +: 8] = 8'h00;
        end
    endfunction
    task send_quiet;
        input integer          pt;
        input [2:0]            kind;
        input integer          size;
        input [ADDR_WIDTH-1:0] a;
        input [WDW-1:0]        wd;
        output integer         entry;
        begin
            send_when_free(pt, kind, 1'b0, size[1:0], a, wd, OP_ADD, entry);
            out_chk[entry] = 1'b0;
        end
    endtask
    task load_and_settle;
        input [ADDR_WIDTH-1:0] a;
        integer entry_fill;
        begin
            send_and_wait(0, K_LD, 1'b0, 2'd3, a, {WDW{1'b0}}, OP_ADD,
                          entry_fill);
            repeat (SETTLE_CYCLES) tick;
        end
    endtask
    task put_in_victim_cache;
        input integer tag;
        integer newer_idx;
        begin
            load_and_settle(pair_line(tag));
            for (newer_idx = 1; newer_idx <= WAYS + 1;
                 newer_idx = newer_idx + 1)
                load_and_settle(pair_line(tag + newer_idx));
        end
    endtask
    task note_counters;
        begin
            reads_before      = axi_read_count;
            vc_answers_before = vc_answer_count;
            vc_swaps_before   = vc_swap_count;
        end
    endtask
    task prove_reads;
        input integer path;
        input integer reads_wanted;
        begin
            if (PROVE_PATH != 0 &&
                (axi_read_count - reads_before) != reads_wanted) begin
                path_errors[path] = path_errors[path] + 1;
                $display("PATH %0s size %0d offset %0d: %0d L2 reads, wanted %0d",
                         path_name(path), size_bytes, start_byte,
                         axi_read_count - reads_before, reads_wanted);
            end
        end
    endtask
    task prove_that;
        input integer    path;
        input            ok;
        input [8*40-1:0] what;
        begin
            if (PROVE_PATH != 0 && !ok) begin
                path_errors[path] = path_errors[path] + 1;
                $display("PATH %0s size %0d offset %0d: not %0s",
                         path_name(path), size_bytes, start_byte, what);
            end
        end
    endtask
    task judge_load;
        input integer path;
        input integer entry;
        reg   may_be_old;
        begin
            pairs_run[path] = pairs_run[path] + 1;
            may_be_old = (EXPECT_BUG != 0) &&
                         (path == P_LOAD_MISS || path == P_LR_MISS) &&
                         ((start_byte % CHUNK_BYTES) + size_bytes >
                          CHUNK_BYTES);
            if (got_d[entry] !== out_exp[entry]) begin
                pairs_wrong[path] = pairs_wrong[path] + 1;
                $display("MISMATCH %0s size %0d offset %0d: got %h wanted %h",
                         path_name(path), size_bytes, start_byte,
                         got_d[entry], out_exp[entry]);
            end
            if (got_d[entry] !== (may_be_old ? old_answer(out_exp[entry]) :
                                               out_exp[entry]))
                pairs_unexpected[path] = pairs_unexpected[path] + 1;
        end
    endtask
    task judge_store;
        input integer path;
        input [ADDR_WIDTH-1:0] line;
        integer word_idx;
        integer entry_word;
        begin
            pairs_run[path] = pairs_run[path] + 1;
            line_wrong = 0;
            for (word_idx = 0; word_idx < LINE / WORD_BYTES;
                 word_idx = word_idx + 1) begin
                send_quiet(1, K_LD, 3, line + word_idx * WORD_BYTES,
                           {WDW{1'b0}}, entry_word);
                tick;
                wait_entry(entry_word);
                if (got_d[entry_word] !== out_exp[entry_word]) begin
                    line_wrong = line_wrong + 1;
                    $display("MISMATCH %0s size %0d offset %0d: word %0d got %h wanted %h",
                             path_name(path), size_bytes, start_byte,
                             word_idx, got_d[entry_word],
                             out_exp[entry_word]);
                end
            end
            if (line_wrong != 0) begin
                pairs_wrong[path]      = pairs_wrong[path] + 1;
                pairs_unexpected[path] = pairs_unexpected[path] + 1;
            end
        end
    endtask
    task one_read_pair;
        input [2:0]   kind;
        input integer tag;
        input integer path_miss;
        input integer path_hit;
        begin
            test_line = pair_line(tag);
            note_counters;
            send_quiet(pair_number % 2, kind, size_code,
                       test_line + start_byte, {WDW{1'b0}}, entry_test);
            tick;
            wait_entry(entry_test);
            judge_load(path_miss, entry_test);
            repeat (SETTLE_CYCLES) tick;
            prove_reads(path_miss, 1);
            note_counters;
            send_quiet((pair_number + 1) % 2, kind, size_code,
                       test_line + start_byte, {WDW{1'b0}}, entry_test);
            tick;
            wait_entry(entry_test);
            judge_load(path_hit, entry_test);
            if (latency_of(entry_test) != HIT_CYCLES)
                slow_hits = slow_hits + 1;
            repeat (SETTLE_CYCLES) tick;
            prove_reads(path_hit, 0);
            prove_that(path_hit, vc_answer_count == vc_answers_before,
                       "answered by the array");
        end
    endtask
    task one_vc_load;
        input integer tag;
        begin
            put_in_victim_cache(tag);
            test_line = pair_line(tag);
            note_counters;
            send_quiet(pair_number % 2, K_LD, size_code,
                       test_line + start_byte, {WDW{1'b0}}, entry_test);
            tick;
            wait_entry(entry_test);
            judge_load(P_VC_LOAD, entry_test);
            repeat (SETTLE_CYCLES) tick;
            prove_reads(P_VC_LOAD, 0);
            prove_that(P_VC_LOAD, vc_answer_count > vc_answers_before,
                       "answered by the victim cache");
        end
    endtask
    task one_store;
        input integer path;
        input integer tag;
        input integer place;
        begin
            if (place == 1) load_and_settle(pair_line(tag));
            if (place == 2) put_in_victim_cache(tag);
            test_line = pair_line(tag);
            note_counters;
            send_quiet(ST_PORT, K_ST, size_code, test_line + start_byte,
                       store_word(test_line + start_byte), entry_test);
            tick;
            wait_entry(entry_test);
            repeat (SETTLE_CYCLES) tick;
            prove_reads(path, (place == 0) ? 1 : 0);
            if (place == 2)
                prove_that(path, vc_swap_count > vc_swaps_before,
                           "swapped back from the victim cache");
            judge_store(path, test_line);
        end
    endtask
    task one_store_then_load;
        input integer path;
        input integer tag;
        input integer cached;
        begin
            if (cached != 0) load_and_settle(pair_line(tag));
            test_line    = pair_line(tag);
            overlap_byte = (start_byte >= 3) ? (start_byte - 3) : 0;
            if (overlap_byte > LINE - WORD_BYTES)
                overlap_byte = LINE - WORD_BYTES;
            note_counters;
            send_quiet(ST_PORT, K_ST, size_code, test_line + start_byte,
                       store_word(test_line + start_byte), entry_test);
            tick;
            send_quiet(0, K_LD, 3, test_line + overlap_byte, {WDW{1'b0}},
                       entry_after);
            if (out_t[entry_after] != out_t[entry_test] + 1)
                not_next_cycle = not_next_cycle + 1;
            tick;
            wait_entry(entry_test);
            wait_entry(entry_after);
            judge_load(path, entry_after);
            repeat (SETTLE_CYCLES) tick;
            prove_reads(path, (cached != 0) ? 0 : 1);
        end
    endtask
    task sweep;
        input integer group;
        begin
            $display("=== %0s (cycle %0d) ===", path_name(group), cyc);
            empty_cache;
            pair_number = 0;
            for (size_code = 0; size_code <= 3; size_code = size_code + 1)
            begin
                size_bytes = 1 << size_code;
                for (start_byte = 0; start_byte + size_bytes <= LINE;
                     start_byte = start_byte + 1) begin
                    case (group)
                        P_LOAD_MISS:  one_read_pair(K_LD, 1, P_LOAD_MISS,
                                                    P_LOAD_HIT);
                        P_LR_MISS:    if (size_code >= 2)
                                          one_read_pair(K_LR, 2, P_LR_MISS,
                                                        P_LR_HIT);
                        P_VC_LOAD:    one_vc_load(8);
                        P_STORE_HIT:  one_store(P_STORE_HIT, 3, 1);
                        P_STORE_MISS: one_store(P_STORE_MISS, 4, 0);
                        P_VC_STORE:   one_store(P_VC_STORE, 16, 2);
                        P_ST_LD_HIT:  one_store_then_load(P_ST_LD_HIT, 5, 1);
                        default:      one_store_then_load(P_ST_LD_MISS, 6, 0);
                    endcase
                    pair_number = pair_number + 1;
                end
            end
            quiesce(SETTLE_CYCLES);
        end
    endtask
    task report;
        integer pairs_wanted;
        integer wrong_wanted;
        begin
            for (path_idx = 0; path_idx < PATHS; path_idx = path_idx + 1)
            begin
                pairs_wanted = (path_idx == P_LR_MISS ||
                                path_idx == P_LR_HIT) ? PAIRS_LR : PAIRS_ALL;
                wrong_wanted = (EXPECT_BUG == 0)       ? 0 :
                               (path_idx == P_LOAD_MISS) ? BUG_LOADS :
                               (path_idx == P_LR_MISS)   ? BUG_LRS : 0;
                $display("RESULT %0s: %0d pairs, %0d wrong (wanted %0d), %0d unexpected, %0d on another path",
                         path_name(path_idx), pairs_run[path_idx],
                         pairs_wrong[path_idx], wrong_wanted,
                         pairs_unexpected[path_idx], path_errors[path_idx]);
                if (pairs_run[path_idx] != pairs_wanted ||
                    pairs_wrong[path_idx] != wrong_wanted ||
                    pairs_unexpected[path_idx] != 0 ||
                    path_errors[path_idx] != 0)
                    errors = errors + 1;
            end
            $display("RESULT load hits not in %0d cycles: %0d; loads not sent in the cycle after their store: %0d; contract errors: %0d",
                     HIT_CYCLES, slow_hits, not_next_cycle, contract_errors);
            if (contract_errors != 0) errors = errors + 1;
            if (PROVE_PATH != 0 && slow_hits != 0) errors = errors + 1;
        end
    endtask
    initial begin : test_proc
        for (path_idx = 0; path_idx < PATHS; path_idx = path_idx + 1) begin
            pairs_run[path_idx]        = 0;
            pairs_wrong[path_idx]      = 0;
            pairs_unexpected[path_idx] = 0;
            path_errors[path_idx]      = 0;
        end
        not_next_cycle = 0;
        slow_hits      = 0;
        init_tb_pre_reset;
        for (fill_idx = 0; fill_idx < (1 << MEM_BITS);
             fill_idx = fill_idx + 1) begin
            u_mem.mem[fill_idx] = start_value(fill_idx);
            ref_mem[fill_idx]   = start_value(fill_idx);
        end
        init_tb_release_reset(20);
        sweep(P_LOAD_MISS);
        sweep(P_LR_MISS);
        sweep(P_VC_LOAD);
        sweep(P_STORE_HIT);
        sweep(P_STORE_MISS);
        sweep(P_VC_STORE);
        sweep(P_ST_LD_HIT);
        sweep(P_ST_LD_MISS);
        flush_and_compare("end of the test, after a flush");
        report;
        finish_tb("tb_unaligned");
    end
endmodule
