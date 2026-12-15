// l1d_hit_monitor.v - simulation-only per-request hit / miss counter of the D-cache, watchdog and answer checks
`ifndef L1D_HIT_MONITOR_V
`define L1D_HIT_MONITOR_V
`default_nettype none

module l1d_hit_monitor #(
    parameter        BANKS       = 4,
    parameter        SEATS       = 8,
    parameter        SEAT_W      = 3,
    parameter        ACTION_W    = 3,
    parameter [63:0] MARK_ADDR   = 64'h0000_0000_0003_FFC0,
    parameter        REPORT_FILE = "v8_hit_miss_report.txt",
    parameter        IDX_W       = 3,
    parameter        WATCHDOG    = 5000,
    parameter        TRACE_LIMIT = 1000,
    parameter        CW          = 40
) (
    input  wire                      clk,
    input  wire                      rst,
    input  wire                      cpu_valid,
    input  wire                      cpu_is_store,
    input  wire                      cpu_cacheable,
    input  wire [63:0]               cpu_addr,
    input  wire [63:0]               cpu_data,
    input  wire [IDX_W-1:0]          cpu_idx,
    input  wire [63:0]               cpu_pc,
    input  wire                      rsp_valid,
    input  wire [IDX_W-1:0]          rsp_idx,
    input  wire                      rsp_is_write,
    input  wire [63:0]               rsp_data,
    input  wire [1:0]                cpu_size,
    input  wire [BANKS-1:0]          s2_live,
    input  wire [BANKS-1:0]          s2_cacheable,
    input  wire [BANKS-1:0]          s2_store,
    input  wire [BANKS-1:0]          s2_hit,
    input  wire [BANKS-1:0]          mshr_hit,
    input  wire [BANKS-1:0]          vc_hit,
    input  wire [BANKS-1:0]          s2_rsp_valid,
    input  wire [BANKS-1:0]          s2_action_valid,
    input  wire [BANKS*ACTION_W-1:0] s2_action_code,
    input  wire [BANKS*SEAT_W-1:0]   s2_seat,
    input  wire [BANKS-1:0]          s2_lsu_pf,
    input  wire [BANKS-1:0]          mshr_allocate
);
    localparam [ACTION_W-1:0] ACT_OWNED     = 3'd5;
    localparam [ACTION_W-1:0] ACT_ECC_SCRUB = 3'd6;

    localparam K_HIT = 0, K_VC = 1, K_MERGED = 2, K_MISS = 3;
    reg [CW-1:0] request_count [0:1][0:1][0:3];
    reg [CW-1:0] replays    [0:1];
    reg [CW-1:0] pf_seen    [0:1];
    reg [CW-1:0] pf_issued  [0:1];
    reg [CW-1:0] cycles     [0:1];
    reg [CW-1:0] bank_req   [0:BANKS-1];
    reg [CW-1:0] bank_hit   [0:BANKS-1];
    reg          seen       [0:BANKS-1][0:SEATS-1];
    reg          timed_on;
    reg          done;

    integer bank_idx, seat_idx, window_idx, outcome_idx, direction_idx;
    reg [SEAT_W-1:0]   seat;
    reg [ACTION_W-1:0] code;
    reg                first, completes, counted;
    reg [1:0]          kind;
    reg                is_st;
    integer cycle_increment [0:1][0:3];
    integer inc_replay, inc_pf_seen, inc_pf_issued;

    wire mark = cpu_valid && cpu_is_store && (cpu_addr == MARK_ADDR);

    always @(posedge clk) begin
        if (rst) begin
            for (window_idx = 0; window_idx < 2; window_idx = window_idx + 1) begin
                for (direction_idx = 0; direction_idx < 2; direction_idx = direction_idx + 1) for (outcome_idx = 0; outcome_idx < 4; outcome_idx = outcome_idx + 1) request_count[window_idx][direction_idx][outcome_idx] <= 0;
                replays[window_idx] <= 0; pf_seen[window_idx] <= 0; pf_issued[window_idx] <= 0; cycles[window_idx] <= 0;
            end
            for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1) begin
                bank_req[bank_idx] <= 0; bank_hit[bank_idx] <= 0;
                for (seat_idx = 0; seat_idx < SEATS; seat_idx = seat_idx + 1) seen[bank_idx][seat_idx] <= 1'b0;
            end
            timed_on <= 1'b0;
            done     <= 1'b0;
        end else if (!done) begin
            cycles[0] <= cycles[0] + 1;
            if (timed_on) cycles[1] <= cycles[1] + 1;
            for (direction_idx = 0; direction_idx < 2; direction_idx = direction_idx + 1) for (outcome_idx = 0; outcome_idx < 4; outcome_idx = outcome_idx + 1) cycle_increment[direction_idx][outcome_idx] = 0;
            inc_replay = 0; inc_pf_seen = 0; inc_pf_issued = 0;
            for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1) begin
                if (s2_lsu_pf[bank_idx]) begin
                    inc_pf_seen = inc_pf_seen + 1;
                    if (mshr_allocate[bank_idx]) inc_pf_issued = inc_pf_issued + 1;
                end
                if (s2_live[bank_idx] && s2_cacheable[bank_idx]) begin
                    seat      = s2_seat[bank_idx*SEAT_W +: SEAT_W];
                    code      = s2_action_code[bank_idx*ACTION_W +: ACTION_W];
                    first     = !seen[bank_idx][seat];
                    completes = s2_rsp_valid[bank_idx] || (s2_action_valid[bank_idx] && code == ACT_OWNED);
                    counted   = first && !(s2_action_valid[bank_idx] && code == ACT_ECC_SCRUB);
                    is_st     = s2_store[bank_idx];
                    if (s2_hit[bank_idx])        kind = K_HIT;
                    else if (mshr_hit[bank_idx]) kind = K_MERGED;
                    else if (vc_hit[bank_idx])   kind = K_VC;
                    else                  kind = K_MISS;
                    if (counted) begin
                        cycle_increment[is_st][kind] = cycle_increment[is_st][kind] + 1;
                        bank_req[bank_idx] <= bank_req[bank_idx] + 1;
                        if (kind == K_HIT) bank_hit[bank_idx] <= bank_hit[bank_idx] + 1;
                    end else if (!first) begin
                        inc_replay = inc_replay + 1;
                    end
                    if (completes)    seen[bank_idx][seat] <= 1'b0;
                    else if (counted) seen[bank_idx][seat] <= 1'b1;
                end
            end
            for (window_idx = 0; window_idx < 2; window_idx = window_idx + 1) begin
                if (window_idx == 0 || timed_on) begin
                    for (direction_idx = 0; direction_idx < 2; direction_idx = direction_idx + 1) for (outcome_idx = 0; outcome_idx < 4; outcome_idx = outcome_idx + 1) request_count[window_idx][direction_idx][outcome_idx] <= request_count[window_idx][direction_idx][outcome_idx] + cycle_increment[direction_idx][outcome_idx];
                    replays[window_idx]   <= replays[window_idx]   + inc_replay;
                    pf_seen[window_idx]   <= pf_seen[window_idx]   + inc_pf_seen;
                    pf_issued[window_idx] <= pf_issued[window_idx] + inc_pf_issued;
                end
            end
            if (mark) begin
                if (cpu_data[1:0] == 2'd1) begin
                    timed_on <= 1'b1;
                    $display("L1D-HITMON: timed window START at cycle %0d", cycles[0]);
                end else if (cpu_data[1:0] == 2'd2) begin
                    timed_on <= 1'b0;
                    $display("L1D-HITMON: timed window STOP at cycle %0d", cycles[0]);
                end else if (cpu_data[1:0] == 2'd3) begin
                    done <= 1'b1;
                    $display("L1D-HITMON: END marker at cycle %0d", cycles[0]);
                end
            end
        end
    end

    localparam IDX_COUNT = 1 << IDX_W;
    reg            pending_valid    [0:IDX_COUNT-1];
    reg            pending_reported [0:IDX_COUNT-1];
    reg            pending_store    [0:IDX_COUNT-1];
    reg [63:0]     pending_addr     [0:IDX_COUNT-1];
    reg [63:0]     pending_pc       [0:IDX_COUNT-1];
    reg [CW-1:0]   pending_since    [0:IDX_COUNT-1];
    reg [CW-1:0]   watchdog_cycle;
    integer        trace_count;
    integer        pending_idx;
    always @(posedge clk) begin
        if (rst) begin
            watchdog_cycle <= 0;
            trace_count    <= 0;
            for (pending_idx = 0; pending_idx < IDX_COUNT; pending_idx = pending_idx + 1) begin
                pending_valid[pending_idx] <= 1'b0; pending_reported[pending_idx] <= 1'b0;
            end
        end else begin
            watchdog_cycle <= watchdog_cycle + 1;
            if (trace_count < TRACE_LIMIT) trace_count <= trace_count + (cpu_valid ? 1 : 0) + (rsp_valid ? 1 : 0);
            if (rsp_valid) begin
                pending_valid[rsp_idx] <= 1'b0;
                if (!pending_valid[rsp_idx])
                    $display("L1D-HITMON UNEXPECTED: answer (%s) for idx %0d at cycle %0d, but no request with that idx is waiting (data 0x%0h)",
                              rsp_is_write ? "store" : "load", rsp_idx, watchdog_cycle, rsp_data);
                else if (rsp_is_write != pending_store[rsp_idx])
                    $display("L1D-HITMON UNEXPECTED: answer for idx %0d at cycle %0d says %s, the request was a %s (addr 0x%0h)",
                              rsp_idx, watchdog_cycle, rsp_is_write ? "store" : "load", pending_store[rsp_idx] ? "STORE" : "LOAD", pending_addr[rsp_idx]);
                if (trace_count < TRACE_LIMIT)
                    $display("L1D-TRACE %0d RSP idx %0d %s data 0x%016h", watchdog_cycle, rsp_idx, rsp_is_write ? "store-ack" : "load", rsp_data);
            end
            if (cpu_valid) begin
                if (trace_count < TRACE_LIMIT)
                    $display("L1D-TRACE %0d REQ idx %0d %s addr 0x%0h size %0d pc 0x%0h %s data 0x%016h", watchdog_cycle, cpu_idx,
                              cpu_is_store ? "STORE" : "LOAD ", cpu_addr, cpu_size, cpu_pc, cpu_cacheable ? "C " : "NC", cpu_data);
                if (pending_valid[cpu_idx] && !(rsp_valid && rsp_idx == cpu_idx))
                    $display("L1D-HITMON WARNING: idx %0d reused at cycle %0d while its request (addr 0x%0h) has no answer yet", cpu_idx, watchdog_cycle, pending_addr[cpu_idx]);
                pending_valid[cpu_idx]    <= 1'b1;
                pending_reported[cpu_idx] <= 1'b0;
                pending_store[cpu_idx]    <= cpu_is_store;
                pending_addr[cpu_idx]     <= cpu_addr;
                pending_pc[cpu_idx]       <= cpu_pc;
                pending_since[cpu_idx]    <= watchdog_cycle;
            end
            for (pending_idx = 0; pending_idx < IDX_COUNT; pending_idx = pending_idx + 1) begin
                if (pending_valid[pending_idx] && !pending_reported[pending_idx] &&
                    (watchdog_cycle - pending_since[pending_idx] >= WATCHDOG)) begin
                    pending_reported[pending_idx] <= 1'b1;
                    $display("L1D-HITMON STUCK: %s idx %0d addr 0x%0h pc 0x%0h sent at cycle %0d, no answer after %0d cycles",
                              pending_store[pending_idx] ? "STORE" : "LOAD", pending_idx, pending_addr[pending_idx], pending_pc[pending_idx],
                              pending_since[pending_idx], WATCHDOG);
                end
            end
        end
    end

    reg reported;
    integer report_fd;
    task print_window(input integer window_sel, input integer file_desc);
        reg [CW-1:0] ld_tot, st_tot, all_hit, all_vc, all_mg, all_ms, all_tot;
        begin
            ld_tot  = request_count[window_sel][0][0] + request_count[window_sel][0][1] + request_count[window_sel][0][2] + request_count[window_sel][0][3];
            st_tot  = request_count[window_sel][1][0] + request_count[window_sel][1][1] + request_count[window_sel][1][2] + request_count[window_sel][1][3];
            all_hit = request_count[window_sel][0][K_HIT]    + request_count[window_sel][1][K_HIT];
            all_vc  = request_count[window_sel][0][K_VC]     + request_count[window_sel][1][K_VC];
            all_mg  = request_count[window_sel][0][K_MERGED] + request_count[window_sel][1][K_MERGED];
            all_ms  = request_count[window_sel][0][K_MISS]   + request_count[window_sel][1][K_MISS];
            all_tot = ld_tot + st_tot;
            $fdisplay(file_desc, "---- window %s: %0d cycles ----", (window_sel == 0) ? "ALL (reset to end)" : "TIMED (start_time to stop_time)", cycles[window_sel]);
            $fdisplay(file_desc, "%-8s %12s %12s %12s %12s %12s %9s", "", "requests", "hit", "vc_hit", "merged", "miss", "hit %");
            $fdisplay(file_desc, "%-8s %12d %12d %12d %12d %12d %9.3f", "loads",  ld_tot,  request_count[window_sel][0][0], request_count[window_sel][0][1], request_count[window_sel][0][2], request_count[window_sel][0][3],
                      (ld_tot  == 0) ? 0.0 : 100.0 * request_count[window_sel][0][0] / ld_tot);
            $fdisplay(file_desc, "%-8s %12d %12d %12d %12d %12d %9.3f", "stores", st_tot,  request_count[window_sel][1][0], request_count[window_sel][1][1], request_count[window_sel][1][2], request_count[window_sel][1][3],
                      (st_tot  == 0) ? 0.0 : 100.0 * request_count[window_sel][1][0] / st_tot);
            $fdisplay(file_desc, "%-8s %12d %12d %12d %12d %12d %9.3f", "all",    all_tot, all_hit, all_vc, all_mg, all_ms,
                      (all_tot == 0) ? 0.0 : 100.0 * all_hit / all_tot);
            $fdisplay(file_desc, "miss ratio (merged + miss) = %0.3f %%   victim-cache hits = %0.3f %%",
                      (all_tot == 0) ? 0.0 : 100.0 * (all_mg + all_ms) / all_tot, (all_tot == 0) ? 0.0 : 100.0 * all_vc / all_tot);
            $fdisplay(file_desc, "replays (later visits, not counted) = %0d   prefetch ops seen = %0d, fetches issued = %0d",
                      replays[window_sel], pf_seen[window_sel], pf_issued[window_sel]);
        end
    endtask

    always @(posedge clk) begin
        if (rst) reported <= 1'b0;
        else if (done && !reported) begin
            reported <= 1'b1;
            report_fd = $fopen(REPORT_FILE, "w");
            print_window(0, 1);
            print_window(1, 1);
            for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1)
                $display("bank %0d: %0d requests, %0d hits (ALL window)", bank_idx, bank_req[bank_idx], bank_hit[bank_idx]);
            if (report_fd != 0) begin
                print_window(0, report_fd);
                print_window(1, report_fd);
                for (bank_idx = 0; bank_idx < BANKS; bank_idx = bank_idx + 1)
                    $fdisplay(report_fd, "bank %0d: %0d requests, %0d hits (ALL window)", bank_idx, bank_req[bank_idx], bank_hit[bank_idx]);
                $fclose(report_fd);
            end
            $display("L1D-HITMON: report written to %s; simulation stopped", REPORT_FILE);
            `ifndef HITMON_NO_STOP
            $stop;
`endif

        end
    end
endmodule

`default_nettype wire
`endif
