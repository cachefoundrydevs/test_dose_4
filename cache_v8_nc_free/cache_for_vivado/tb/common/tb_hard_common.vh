// tb_hard_common.vh: shared part of the tb_hard_* benches (TC101 .. TC300, list sim/tests_hard.txt).
// Included right after the module line. The bench then gives: task run_case(input integer n) and calls hard_main(first, last, name).
// What it adds to tb_spec_common.vh: one snoop driver that runs in the background, snoop bursts, stalls of the memory channels,
// single SRAM bit flips, read / write bus errors, random traffic, and a check of the cache arrays when the cache is quiet.
`ifdef TINY
    localparam SETS = 4, WAYS = 2, LSU_BUF = 4, MSHR = 2, NCE = 1, VCS = 2, RFIFO = 2;
`else
    localparam SETS    = `L1D_SETS;
    localparam WAYS    = `L1D_WAYS;
    localparam LSU_BUF = `L1D_LSU_BUF_DEPTH;
    localparam MSHR    = `L1D_MSHR_ENTRIES;
    localparam NCE     = 2;
    localparam VCS     = `L1D_VC_SLOTS;
    localparam RFIFO   = `L1D_RESP_FIFO_DEPTH;
`endif
`ifdef SEED
    localparam SEED0 = `SEED;
`else
    localparam SEED0 = 1;
`endif
`define TBP_SNOOP_DIRECT
`define TBP_VPU
`include "tb_ports_common.vh"
`include "tb_spec_common.vh"
    localparam TAGW = ADDR_WIDTH - 6 - $clog2(NB) - $clog2(SETS);
    localparam LW   = LINE * 8;
    integer e, e2, ev, i, j, k, off;           // scratch of run_case only
    reg     ok, ok2;
    reg     expect_mem_err = 1'b0;             // the bus-error cases set it: mem_err must then be 1
    reg     expect_ecc_unc = 1'b0;
    reg     skip_array_check = 1'b0;

    // ---------------------------------------------------------------- small request helpers (dword accesses unless a size is given)
    function [ADDR_WIDTH-1:0] A;               // tag, set (relative to the case), bank
        input integer t, s, b;
        A = line_addr(t, case_set(s), b);
    endfunction
    function [63:0] rv;
        input integer dummy;
        rv = {$random(seed), $random(seed)};
    endfunction
    function [LW-1:0] rl;
        input integer dummy;
        integer q;
        for (q = 0; q < LINE/4; q = q + 1) rl[q*32 +: 32] = $random(seed);
    endfunction
    function integer pct;
        input integer p;
        pct = ({$random(seed)} % 100) < p;
    endfunction
    task ld;  input integer p; input [ADDR_WIDTH-1:0] a; send_when_free(p, K_LD, 1'b0, 2'd3, a, 0, OP_ADD, e); endtask
    task lds; input integer p; input [1:0] sz; input [ADDR_WIDTH-1:0] a; send_when_free(p, K_LD, 1'b0, sz, a, 0, OP_ADD, e); endtask
    task ldw; input [ADDR_WIDTH-1:0] a; send_and_wait(0, K_LD, 1'b0, 2'd3, a, 0, OP_ADD, e); endtask
    task st;  input [ADDR_WIDTH-1:0] a; input [63:0] v; send_when_free(ST_PORT, K_ST, 1'b0, 2'd3, a, v, OP_ADD, e2); endtask
    task sts; input [1:0] sz; input [ADDR_WIDTH-1:0] a; input [63:0] v; send_when_free(ST_PORT, K_ST, 1'b0, sz, a, v, OP_ADD, e2); endtask
    task stw; input [ADDR_WIDTH-1:0] a; input [63:0] v; send_and_wait(ST_PORT, K_ST, 1'b0, 2'd3, a, v, OP_ADD, e2); endtask
    task am;  input [3:0] op; input [1:0] sz; input [ADDR_WIDTH-1:0] a; input [63:0] v; send_when_free(ST_PORT, K_AMO, 1'b0, sz, a, v, op, e2); endtask
    task amw; input [3:0] op; input [1:0] sz; input [ADDR_WIDTH-1:0] a; input [63:0] v; send_and_wait(ST_PORT, K_AMO, 1'b0, sz, a, v, op, e2); endtask
    task lrw; input integer p; input [1:0] sz; input [ADDR_WIDTH-1:0] a; send_and_wait(p, K_LR, 1'b0, sz, a, 0, OP_ADD, e); endtask
    task vl;  input [ADDR_WIDTH-1:0] a; vpu_send_when_free(1'b0, a, {LW{1'b0}}, ev); endtask
    task vlw; input [ADDR_WIDTH-1:0] a; vpu_send_and_wait(1'b0, a, {LW{1'b0}}, ev); endtask
    task vs;  input [ADDR_WIDTH-1:0] a; vpu_send_when_free(1'b1, a, rl(0), ev); endtask
    task vsw; input [ADDR_WIDTH-1:0] a; vpu_send_and_wait(1'b1, a, rl(0), ev); endtask
    task ticks; input integer n; repeat (n) tick; endtask
    // fill: n dirty (or clean) lines, tags t0 .. t0+n-1, in one set and bank, one after the other
    task fill;
        input integer t0, n, s, b;
        input         dirty;
        integer q;
        for (q = 0; q < n; q = q + 1)
            if (dirty) stw(A(t0 + q, s, b) + 8 * (q % 8), rv(0)); else ldw(A(t0 + q, s, b));
    endtask

    // ---------------------------------------------------------------- memory channel stalls (the model and the cache see the same pin)
    task stall_w; input on; if (on) begin st_on[0] = 1'b1; force u_mem.awready = 1'b0; force u_mem.wready = 1'b0; end
                            else    begin st_on[0] = 1'b0; release u_mem.awready; release u_mem.wready; end endtask
    task stall_b; input on; if (on) begin st_on[1] = 1'b1; force u_mem.bvalid = 1'b0; end else begin st_on[1] = 1'b0; release u_mem.bvalid; end endtask
    task stall_ar; input on; if (on) begin st_on[2] = 1'b1; force u_mem.arready = 1'b0; end else begin st_on[2] = 1'b0; release u_mem.arready; end endtask
    task stall_r; input on; if (on) begin st_on[3] = 1'b1; force u_mem.rvalid = 1'b0; end else begin st_on[3] = 1'b0; release u_mem.rvalid; end endtask

    // no stall lasts for ever: a case may wait for something that needs the stalled channel, so after STALL_MAX cycles it is released.
    // The same for a port whose answers are not taken.
    localparam STALL_MAX = 2500;
    integer st_age = 0, sp, st_released = 0;
    integer re_age [0:PORTS];
    initial for (sp = 0; sp <= PORTS; sp = sp + 1) re_age[sp] = 0;
    reg  [3:0] st_on = 4'd0;
    always @(negedge clk) begin : stall_limit_proc
        st_age = (st_on != 0) ? st_age + 1 : 0;
        if (st_age > STALL_MAX) begin
            release u_mem.awready; release u_mem.wready; release u_mem.bvalid; release u_mem.arready; release u_mem.rvalid;
            st_on = 4'd0; st_released = st_released + 1;
        end
        for (sp = 0; sp < PORTS; sp = sp + 1) begin
            re_age[sp] = read_enable[sp] ? 0 : re_age[sp] + 1;
            if (re_age[sp] > STALL_MAX) read_enable[sp] = 1'b1;
        end
        re_age[PORTS] = vread_enable ? 0 : re_age[PORTS] + 1;
        if (re_age[PORTS] > STALL_MAX) vread_enable = 1'b1;
    end

    // ---------------------------------------------------------------- bus errors: read bursts of the listed lines / the next write answer
    localparam ERRN = 8;
    reg                  err_v [0:ERRN-1];
    reg [ADDR_WIDTH-1:0] err_a [0:ERRN-1];
    reg [1:0]            err_code = 2'd2;
    integer              err_beat = -1;        // -1: every beat, else only this beat
    reg                  err_b = 1'b0;         // 1: every write answer is an error
    integer              err_seen = 0;
    integer              eq, errq;
    reg                  err_now;
    initial for (errq = 0; errq < ERRN; errq = errq + 1) err_v[errq] = 1'b0;
    always @(posedge clk) begin
        #2;
        err_now = 1'b0;
        for (eq = 0; eq < ERRN; eq = eq + 1)
            if (err_v[eq] && r_busy === 1'b1 && line_of(r_line) == line_of(err_a[eq])) err_now = 1'b1;
        if (err_beat >= 0 && u_mem.r_beat != err_beat) err_now = 1'b0;
        if (err_now) force u_mem.rresp = err_code; else release u_mem.rresp;
        if (err_now && rvalid === 1'b1) err_seen = err_seen + 1;
        if (err_b) force u_mem.bresp = 2'd2; else release u_mem.bresp;
    end
    task err_set; input integer n; input [ADDR_WIDTH-1:0] a; begin err_v[n] = 1'b1; err_a[n] = a; end endtask
    task err_clear; integer q; for (q = 0; q < ERRN; q = q + 1) err_v[q] = 1'b0; endtask
    // after a write whose line read ended with a bus error: the reference takes the memory content of the line again
    task ref_from_mem;
        input [ADDR_WIDTH-1:0] a;
        integer q;
        for (q = 0; q < LINE; q = q + 1) ref_mem[line_of(a) + q] = u_mem.mem[line_of(a) + q];
    endtask

    // ---------------------------------------------------------------- snoops
    integer          answer_count = 0, answers_present = 0, answers_dirty = 0;
    reg              answer_present, answer_dirty;
    reg [LW-1:0]     answer_data;
    reg [ADDR_WIDTH-1:0] answer_line;
    reg              snoop_present, snoop_dirty;
    reg [LW-1:0]     snoop_data;
    integer          snoop_latency;
    localparam LOGN = 64;
    reg [ADDR_WIDTH-1:0] log_line [0:LOGN-1];
    reg                  log_p [0:LOGN-1], log_d [0:LOGN-1];
    reg [LW-1:0]         log_data [0:LOGN-1];
    always @(posedge clk) begin : snoop_answer_proc
        if (!rst && snpr_valid === 1'b1 && snpr_ready === 1'b1) begin
            answer_present = snpr_present; answer_dirty = snpr_dirty;
            answer_data    = snpr_data;    answer_line  = line_of(snpr_addr);
            log_line[answer_count % LOGN] = answer_line;  log_p[answer_count % LOGN] = snpr_present;
            log_d[answer_count % LOGN]    = snpr_dirty;   log_data[answer_count % LOGN] = snpr_data;
            answer_count = answer_count + 1;
            if (snpr_present) answers_present = answers_present + 1;
            if (snpr_dirty)   answers_dirty   = answers_dirty + 1;
            if (snpr_dirty && !snpr_present) begin errors = errors + 1; $display("ERROR %0t: snoop answer dirty, not present", $time); end
        end
    end
    function [LW-1:0] ref_line;
        input [ADDR_WIDTH-1:0] a;
        integer q;
        for (q = 0; q < LINE; q = q + 1) ref_line[q*8 +: 8] = ref_mem[line_of(a) + q];
    endfunction
    function line_read_under_way;
        input [ADDR_WIDTH-1:0] a;
        integer q;
        begin
            line_read_under_way = (r_busy === 1'b1) && (line_of(r_line) == line_of(a));
            for (q = 0; q < 256; q = q + 1)
                if (pend_v[q] === 1'b1 && line_of(pend_a[q*ADDR_WIDTH +: ADDR_WIDTH]) == line_of(a)) line_read_under_way = 1'b1;
        end
    endfunction
    function line_outstanding;
        input [ADDR_WIDTH-1:0] a;
        integer q;
        begin
            line_outstanding = 1'b0;
            for (q = 0; q < NOUT; q = q + 1) if (out_v[q] && line_of(out_addr[q]) == line_of(a)) line_outstanding = 1'b1;
            for (q = 0; q < NIDX; q = q + 1) if (vout_v[q] && line_of(vout_addr[q]) == line_of(a)) line_outstanding = 1'b1;
        end
    endfunction
    // the background driver: bg_go = 1 starts one snoop, it sets bg_go = 0 when the answer came (and the outside write is done)
    reg                  bg_go = 1'b0, bg_inv = 1'b0, bg_ow = 1'b0;
    reg [ADDR_WIDTH-1:0] bg_a = 0;
    integer              bg_wait_n, bg_cnt, bg_q, bg_t;
    reg                  bg_rdy;
    reg [63:0]           bg_val;
    reg [ADDR_WIDTH-1:0] bg_oa;
    always begin : snoop_driver_proc
        wait (bg_go);
        bg_t = cyc;
        direct_hold_line = line_of(bg_a); direct_hold_valid = 1'b1;
        @(negedge clk);
        bg_wait_n = 0;
        while (line_read_under_way(bg_a) && bg_wait_n < 20000) begin @(negedge clk); bg_wait_n = bg_wait_n + 1; end
        bg_cnt = answer_count;
        direct_snoop_addr = bg_a; direct_snoop_inv = bg_inv; direct_snoop_valid = 1'b1;
        bg_rdy = 1'b0; bg_wait_n = 0;
        while (!bg_rdy && bg_wait_n < 20000) begin #1; bg_rdy = (snp_ready === 1'b1); @(negedge clk); bg_wait_n = bg_wait_n + 1; end
        direct_snoop_valid = 1'b0;
        bg_wait_n = 0;
        while (answer_count == bg_cnt && bg_wait_n < 20000) begin @(negedge clk); bg_wait_n = bg_wait_n + 1; end
        if (answer_count == bg_cnt) begin errors = errors + 1; $display("ERROR %0t: snoop of %h never answered", $time, bg_a); end
        else if (answer_line != line_of(bg_a)) begin errors = errors + 1; $display("ERROR %0t: snoop answer for %h, sent for %h", $time, answer_line, line_of(bg_a)); end
        snoop_present = answer_present; snoop_dirty = answer_dirty; snoop_data = answer_data; snoop_latency = cyc - bg_t;
        @(posedge clk);
        if (bg_ow && bg_inv && !line_outstanding(bg_a)) begin
            bg_oa  = line_of(bg_a) + 8 * ({$random(seed)} % 8);
            bg_val = rv(0);
            for (bg_q = 0; bg_q < 8; bg_q = bg_q + 1) begin
                u_mem.mem[bg_oa[MEM_BITS-1:0] + bg_q] = bg_val[bg_q*8 +: 8];
                ref_mem[bg_oa[MEM_BITS-1:0] + bg_q]   = bg_val[bg_q*8 +: 8];
            end
        end
        repeat (2) @(negedge clk);
        direct_hold_valid = 1'b0;
        bg_go = 1'b0;
        @(negedge clk);
    end
    task sn_start;                             // starts a snoop and goes on
        input [ADDR_WIDTH-1:0] a;
        input inv, ow;
        begin sn_done; bg_a = a; bg_inv = inv; bg_ow = ow; bg_go = 1'b1; end
    endtask
    task sn_done;
        integer w;
        begin w = 0; while (bg_go && w < 70000) begin tick; w = w + 1; end end
    endtask
    task sn;                                   // one snoop, waits for its answer
        input [ADDR_WIDTH-1:0] a;
        input inv, ow;
        begin tick; sn_start(a, inv, ow); sn_done; end
    endtask
    task sn_expect;
        input [ADDR_WIDTH-1:0] a;
        input inv, p, d;
        input [8*64-1:0] what;
        begin
            sn(a, inv, 1'b0);
            check(snoop_present == p && snoop_dirty == d, what);
            if (d && snoop_dirty) check(snoop_data == ref_line(a), "the dirty snoop data is the latest line");
        end
    endtask
    // burst: n snoops without a gap; no request to these lines may be open. bl / bi hold the lines and the invalidate flags
    reg [ADDR_WIDTH-1:0] bl [0:63];
    reg                  bi [0:63];
    integer              burst_first;
    task sn_burst_send;
        input integer n;
        integer q, w;
        reg     rdy;
        begin
            burst_first = answer_count;
            for (q = 0; q < n; q = q + 1) begin
                direct_snoop_addr = bl[q]; direct_snoop_inv = bi[q]; direct_snoop_valid = 1'b1;
                rdy = 1'b0; w = 0;
                while (!rdy && w < 20000) begin #1; rdy = (snp_ready === 1'b1); @(negedge clk); w = w + 1; end
                if (!rdy) begin errors = errors + 1; $display("ERROR %0t: snoop %0d of a burst was never taken", $time, q); end
            end
            direct_snoop_valid = 1'b0;
        end
    endtask
    task sn_burst_wait;
        input integer n;
        integer w;
        begin
            w = 0;
            while (answer_count < burst_first + n && w < 20000) begin tick; w = w + 1; end
            check(answer_count == burst_first + n, "every snoop of the burst was answered once");
            ticks(4);
        end
    endtask

    // ---------------------------------------------------------------- views of the arrays and single bit flips
    integer              pr_s = 0;
    wire [2*WAYS-1:0]    v_state [0:NB-1];
    wire [TAGW-1:0]      v_tag   [0:NB*WAYS-1];
    wire [LW-1:0]        v_data  [0:NB*WAYS-1];
    wire [2:0]           v_vcst  [0:NB*VCS-1];
    wire                 v_vcdirty [0:NB*VCS-1];
    wire                 v_vcfly [0:NB*VCS-1];  // write-back already given to the write port
    wire [ADDR_WIDTH-7:0] v_vcline [0:NB*VCS-1];
    wire [NB-1:0]        v_mshr_busy, v_vec_used, v_trk_busy, v_snp_busy;
    wire [NB*PORTS-1:0]  v_fifo_over;
    event                fl_ev;
    integer              fl_b, fl_w, fl_s, fl_bit;
    reg                  fl_tag;
    genvar gb, gw, gv, gp;
    generate
        for (gb = 0; gb < NB; gb = gb + 1) begin : g_view
            assign v_state[gb]     = dut.u_dcache.g_bank[gb].u_bank.u_bank_s1.u_meta.states[pr_s];
            assign v_mshr_busy[gb] = |dut.u_dcache.g_bank[gb].u_bank.u_mshr.entry_busy;
            assign v_vec_used[gb]  = |dut.u_dcache.g_bank[gb].u_bank.u_vector_store_buf.slot_used;
            assign v_trk_busy[gb]  = !dut.u_dcache.g_bank[gb].u_bank.u_bank_s0.tracker_empty;
            assign v_snp_busy[gb]  = !dut.u_dcache.g_bank[gb].u_bank.u_bank_s0.u_snp.buffer_empty;
            assign v_fifo_over[gb*PORTS + 0] = dut.u_dcache.u_rsp_merge_0.fifo_push[gb] && dut.u_dcache.u_rsp_merge_0.fifo_full[gb];
            assign v_fifo_over[gb*PORTS + 1] = dut.u_dcache.u_rsp_merge_1.fifo_push[gb] && dut.u_dcache.u_rsp_merge_1.fifo_full[gb];
            assign v_fifo_over[gb*PORTS + 2] = dut.u_dcache.u_rsp_merge_2.fifo_push[gb] && dut.u_dcache.u_rsp_merge_2.fifo_full[gb];
            assign v_fifo_over[gb*PORTS + 3] = dut.u_dcache.g_vpu_out.u_rsp_merge_3.fifo_push[gb] && dut.u_dcache.g_vpu_out.u_rsp_merge_3.fifo_full[gb];
            for (gw = 0; gw < WAYS; gw = gw + 1) begin : g_way_view
                assign v_tag[gb*WAYS + gw]  = dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_tag_array.g_way[gw].u_way_tag_sram.memory[pr_s];
                assign v_data[gb*WAYS + gw] = dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_data_array.g_way[gw].u_way_line_sram.memory[pr_s];
                always @(fl_ev) if (fl_b == gb && fl_w == gw) begin
                    if (fl_tag) dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_tag_array.g_way[gw].u_way_tag_sram.memory[fl_s][fl_bit] =
                               ~dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_tag_array.g_way[gw].u_way_tag_sram.memory[fl_s][fl_bit];
                    else        dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_data_array.g_way[gw].u_way_line_sram.memory[fl_s][fl_bit] =
                               ~dut.u_dcache.g_bank[gb].u_bank.u_bank_r.u_data_array.g_way[gw].u_way_line_sram.memory[fl_s][fl_bit];
                end
            end
            for (gv = 0; gv < VCS; gv = gv + 1) begin : g_vc_view
                assign v_vcst[gb*VCS + gv]    = dut.u_dcache.g_bank[gb].u_bank.u_victim_cache.slot_state[gv];
                assign v_vcdirty[gb*VCS + gv] = dut.u_dcache.g_bank[gb].u_bank.u_victim_cache.slot_dirty[gv];
                assign v_vcfly[gb*VCS + gv]   = dut.u_dcache.g_bank[gb].u_bank.u_victim_cache.slot_wb_in_flight[gv];
                assign v_vcline[gb*VCS + gv]  = dut.u_dcache.g_bank[gb].u_bank.u_victim_cache.slot_line_addr[gv];
            end
        end
    endgenerate
    always @(posedge clk) if (!rst && (|v_fifo_over) === 1'b1) begin
        errors = errors + 1;
        $display("ERROR %0t: answer pushed into a full response FIFO (bank * 4 + port, one-hot %b): the answer is lost", $time, v_fifo_over);
    end
    integer ecc_fixed = 0;
    always @(posedge clk) if (!rst && dut.u_dcache.ecc_correctable_pulse === 1'b1) ecc_fixed = ecc_fixed + 1;
    // where: line a -> f_way (-1 = not in the arrays), f_state, f_vc (slot or -1), f_vcst, f_vcd, f_vcfly. Call it only while nothing moves.
    integer    f_way, f_vc;
    reg [1:0]  f_state;
    reg [2:0]  f_vcst;
    reg        f_vcd, f_vcfly;
    task where;
        input [ADDR_WIDTH-1:0] a;
        integer b, q;
        begin
            ticks(8);
            b = (a / LINE) % NB;
            pr_s = (a / SET_STRIDE) % SETS; #1;
            f_way = -1; f_vc = -1; f_state = 0; f_vcst = 0; f_vcd = 0; f_vcfly = 0;
            for (q = 0; q < WAYS; q = q + 1)
                if (v_state[b][2*q +: 2] != 0 && v_tag[b*WAYS + q] == a / TAG_STRIDE) begin f_way = q; f_state = v_state[b][2*q +: 2]; end
            for (q = 0; q < VCS; q = q + 1)
                if (v_vcst[b*VCS + q] != 0 && v_vcline[b*VCS + q] == a / LINE) begin f_vc = q; f_vcst = v_vcst[b*VCS + q]; f_vcd = v_vcdirty[b*VCS + q]; f_vcfly = v_vcfly[b*VCS + q]; end
            tick;
        end
    endtask
    task flip;                                 // flips one bit of the SRAM word that holds line a (data word: 512 data bits, then 8 x 8 check bits)
        input [ADDR_WIDTH-1:0] a;
        input              in_tag;
        input integer      bit_no;
        begin
            where(a);
            if (f_way < 0) begin errors = errors + 1; $display("ERROR: testbench: flip of line %h, which is not in the cache", a); end
            else begin
                fl_b = (a / LINE) % NB; fl_s = pr_s; fl_w = f_way; fl_tag = in_tag; fl_bit = bit_no;
                -> fl_ev; #1; tick;
            end
        end
    endtask
    // arrays_check: the cache must be quiet. No line twice, every clean copy equals memory, every copy equals the reference, nothing leaked.
    task arrays_check;
        integer s, b, w, x, q, bad;
        reg [ADDR_WIDTH-1:0] la;
        begin
            bad = 0;
            check(v_mshr_busy == 0 && v_trk_busy == 0 && v_snp_busy == 0, "quiet: no miss entry, tracker seat or snoop entry left in use");
            check(v_vec_used == 0, "quiet: no vector-store slot left in use");
            for (s = 0; s < SETS; s = s + 1) begin
                pr_s = s; #1;
                for (b = 0; b < NB; b = b + 1)
                    for (w = 0; w < WAYS; w = w + 1)
                        if (v_state[b][2*w +: 2] != 0) begin
                            la = v_tag[b*WAYS + w] * TAG_STRIDE + s * SET_STRIDE + b * LINE;
                            for (x = w + 1; x < WAYS; x = x + 1)
                                if (v_state[b][2*x +: 2] != 0 && v_tag[b*WAYS + x] == v_tag[b*WAYS + w]) begin
                                    bad = bad + 1; $display("  line %h is in ways %0d and %0d", la, w, x); end
                            for (q = 0; q < VCS; q = q + 1)
                                if (v_vcst[b*VCS + q] != 0 && v_vcline[b*VCS + q] == la / LINE) begin
                                    bad = bad + 1; $display("  line %h is in way %0d and in victim slot %0d", la, w, q); end
                            if (v_data[b*WAYS + w] !== ref_line(la)) begin
                                bad = bad + 1; $display("  line %h way %0d state %0d: data differs from the reference", la, w, v_state[b][2*w +: 2]); end
                            if (v_state[b][2*w +: 2] != 3)
                                for (q = 0; q < LINE; q = q + 1)
                                    if (u_mem.mem[la[MEM_BITS-1:0] + q] !== ref_mem[la[MEM_BITS-1:0] + q]) begin
                                        bad = bad + 1; $display("  line %h is clean (state %0d) but memory is old", la, v_state[b][2*w +: 2]); q = LINE; end
                        end
            end
            for (b = 0; b < NB; b = b + 1)
                for (q = 0; q < VCS; q = q + 1)
                    for (x = q + 1; x < VCS; x = x + 1)
                        if (v_vcst[b*VCS + q] != 0 && v_vcst[b*VCS + x] != 0 && v_vcline[b*VCS + q] == v_vcline[b*VCS + x]) begin
                            bad = bad + 1; $display("  line %h is in victim slots %0d and %0d", {v_vcline[b*VCS + q], 6'd0}, q, x); end
            check(bad == 0, "quiet: no double line, and the arrays agree with the reference");
            tick;
        end
    endtask

    // ---------------------------------------------------------------- random traffic: the knobs are set by the case
    integer tr_tags = 6, tr_sets = 2, tr_banks = NB, tr_t0 = 1;
    integer tr_ld = 60, tr_st = 60, tr_amo = 10, tr_vld = 10, tr_vst = 10, tr_bp = 100, tr_words = 8;
    integer tr_sn = 0, tr_ow = 0;              // per cycle: chance of a snoop, and of an outside write behind an invalidate
    task tr_default;
        begin tr_tags = 6; tr_sets = 2; tr_banks = NB; tr_t0 = 1; tr_ld = 60; tr_st = 60; tr_amo = 10; tr_vld = 10; tr_vst = 10;
              tr_bp = 100; tr_words = 8; tr_sn = 0; tr_ow = 0; end
    endtask
    function [ADDR_WIDTH-1:0] tr_line;
        input integer dummy;
        tr_line = A(tr_t0 + {$random(seed)} % tr_tags, {$random(seed)} % tr_sets, {$random(seed)} % tr_banks);
    endfunction
    task traffic;                              // n cycles
        input integer n;
        integer c, p, sz;
        reg [ADDR_WIDTH-1:0] a;
        begin
            for (c = 0; c < n; c = c + 1) begin
                for (p = 0; p < 2; p = p + 1)
                    if (can_send(p) && pct(tr_ld)) begin
                        sz = {$random(seed)} % 4;
                        a = tr_line(0) + 8 * ({$random(seed)} % tr_words) + (({$random(seed)} % 8) & ~((1 << sz) - 1));
                        if (!rule_r3_clash(a, 1'b0)) send(p, K_LD, 1'b0, sz, a, 0, OP_ADD, e);
                    end
                if (can_send(ST_PORT) && pct(tr_st + tr_amo)) begin
                    a = tr_line(0) + 8 * ({$random(seed)} % tr_words);
                    if (({$random(seed)} % (tr_st + tr_amo)) < tr_amo) begin
                        sz = 2 + {$random(seed)} % 2;
                        if (sz == 2) a = a + 4 * ({$random(seed)} % 2);
                        if (!rule_r3_clash(a, 1'b1)) send(ST_PORT, K_AMO, 1'b0, sz, a, rv(0), {$random(seed)} % 9, e2);
                    end else begin
                        sz = {$random(seed)} % 4;
                        a = a + (({$random(seed)} % 8) & ~((1 << sz) - 1));
                        if (!rule_r3_clash(a, 1'b1)) send(ST_PORT, K_ST, 1'b0, sz, a, rv(0), OP_ADD, e2);
                    end
                end
                if (can_send_vpu(0) && pct(tr_vld + tr_vst)) begin
                    a = tr_line(0);
                    p = ({$random(seed)} % (tr_vld + tr_vst)) < tr_vst;
                    if (!rule_r3_clash(a, p[0])) send_vpu(p[0], a, rl(0), ev);
                end
                if (tr_sn != 0 && !bg_go && pct(tr_sn)) begin
                    bg_a = tr_line(0); bg_inv = pct(50); bg_ow = pct(tr_ow); bg_go = 1'b1;
                end
                tick;
                for (p = 0; p < PORTS; p = p + 1) read_enable[p] = pct(tr_bp);
                vread_enable = pct(tr_bp);
            end
            tick;
            read_enable = {PORTS{1'b1}}; vread_enable = 1'b1;
            sn_done;
        end
    endtask

    // ---------------------------------------------------------------- end of a case and of the bench
    task fin;                                  // drain, look into the arrays, flush, compare all memory
        begin
            sn_done;
            quiesce(QUIET_CYCLES);
            if (!skip_array_check) arrays_check;
            pulse_and_wait(1'b1);
            check_whole_memory("after the final flush");
            for (off = 0; off < PORTS; off = off + 1) read_enable[off] = 1'b1;
            case_end;
        end
    endtask
    // hard reset in the middle of anything: the bench forgets the open requests, the reference becomes what memory holds
    task reset_now;
        input integer n;
        integer q;
        begin
            @(negedge clk);
            rst = 1'b1; req_valid = 0; vreq_valid = 1'b0; direct_snoop_valid = 1'b0; direct_hold_valid = 1'b0; flush = 0; clean = 0;
            repeat (n) @(negedge clk);
            for (q = 0; q < NOUT; q = q + 1) out_v[q] = 1'b0;
            for (q = 0; q < NIDX; q = q + 1) vout_v[q] = 1'b0;
            for (q = 0; q < PORTS; q = q + 1) n_out[q] = 0;
            vn_out = 0; total_out = 0;
            for (q = 0; q < (1 << MEM_BITS); q = q + 1) ref_mem[q] = u_mem.mem[q];
            rst = 1'b0;
            repeat (4) @(negedge clk);
        end
    endtask
    task hard_main;
        input integer first, last;
        input [8*24-1:0] name;
        integer n;
        begin
            init_tb;
            for (n = first; n <= last; n = n + 1)
                if (case_wanted(n)) begin tr_default; stop_lag = 0; mem_sh_mode = 2'd1; run_case(n); end
            if (expect_mem_err) begin
                check(mem_err === 1'b1, "the injected bus error set mem_err");
                force dut.axi_error_sticky = 1'b0;      // finish_tb takes mem_err = 1 as a failure
                #1;
            end else
                check(dut.u_dcache.ecc_uncorrectable_sticky === expect_ecc_unc, "ecc_uncorrectable_sticky is as expected");
            spec_finish(name);
        end
    endtask
