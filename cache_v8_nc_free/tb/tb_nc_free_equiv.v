`timescale 1ns/1ps
`include "l1d_defines.vh"
module tb_nc_free_equiv;
`ifdef TINY
    localparam SETS = 4, WAYS = 2, LSU_BUF = 4, MSHR = 2, VCS = 2, RFIFO = 2;
`else
    localparam SETS = `L1D_SETS, WAYS = `L1D_WAYS, LSU_BUF = `L1D_LSU_BUF_DEPTH,
               MSHR = `L1D_MSHR_ENTRIES, VCS = `L1D_VC_SLOTS, RFIFO = `L1D_RESP_FIFO_DEPTH;
`endif
`ifdef SEED
    localparam SEED0 = `SEED;
`else
    localparam SEED0 = 1;
`endif
`ifdef PF
    localparam PF_ON_TB = `PF;
`else
    localparam PF_ON_TB = 1;
`endif
`ifdef RUN_CYCLES
    localparam RUN_LIMIT = `RUN_CYCLES;
`else
    localparam RUN_LIMIT = 200000;
`endif
`ifdef SNP
    localparam SNP_PCT = `SNP;
`else
    localparam SNP_PCT = 8;
`endif
`ifdef ECC_PM
    localparam ECC_PER_MILLE = `ECC_PM;
`else
    localparam ECC_PER_MILLE = 0;
`endif
`ifdef MAINT_GAP
    localparam MAINT_MIN = `MAINT_GAP;
`else
    localparam MAINT_MIN = 20000;
`endif
`ifdef SHARED
`define TBP_SHARED `SHARED
`else
`define TBP_SHARED 10
`endif
`ifdef EQ_VPU
`define TBP_VPU
`endif
`define TBP_SNOOP
`include "nc_free_equiv_common.vh"
`include "tb_v7_ecc_access.vh"
    integer rot, pp, kk, t_wait;
    reg     quiet;
    task drive_cycle;
        input integer pct;
        reg               wr;
        reg [1:0]         size;
        reg [WDW-1:0]     wd;
        reg [ADDR_WIDTH-1:0]  a;
        reg [LINE*8-1:0]  vd;
        integer           r, r2, ent, off, w;
        begin
            rot = rot + 1;
            for (kk = 0; kk < PORTS; kk = kk + 1) begin
                pp = (kk + rot) % PORTS;
                if (can_send(pp) && ({$random(seed)} % 100) < pct) begin
                    r    = {$random(seed)} % 100;
                    r2   = {$random(seed)} % 100;
                    size = {$random(seed)} % 4;
                    wd   = {$random(seed), $random(seed)};
                    off  = (({$random(seed)} % LINE)) & ~((1 << size) - 1);
                    if (r < 25) a = line_addr(1 + ({$random(seed)} % 3), 0, 1) + off;
                    else        a = line_addr({$random(seed)} % NT, {$random(seed)} % NS, {$random(seed)} % NB) + off;
                    if (pp == ST_PORT) begin
                        if (r2 < 16) begin
                            size = (({$random(seed)} % 2) == 0) ? 2'd3 : 2'd2;
                            a    = {a[ADDR_WIDTH-1:3], 3'd0} + ((size == 2'd2) ? (({$random(seed)} % 2) * 4) : 0);
                            if (!rule_r3_clash(a, 1'b1)) begin
                                if (r2 < 10) send(pp, K_AMO, 1'b0, size, a, wd, {$random(seed)} % 9, ent);
                                else         send(pp, K_SC, 1'b0, size, a, ref_read(a, size), 4'd0, ent);
                            end
                        end else if (!rule_r3_clash(a, 1'b1)) begin
                            send(pp, K_ST, 1'b0, size, a, wd, 4'd0, ent);
                        end
                    end else if (pp < ST_PORT) begin
                        if (r2 < 8) begin
                            size = (({$random(seed)} % 2) == 0) ? 2'd3 : 2'd2;
                            a    = {a[ADDR_WIDTH-1:3], 3'd0} + ((size == 2'd2) ? (({$random(seed)} % 2) * 4) : 0);
                            if (!rule_r3_clash(a, 1'b0)) send(pp, K_LR, 1'b0, size, a, 64'd0, 4'd0, ent);
                        end else if (!rule_r3_clash(a, 1'b0)) begin
                            send(pp, K_LD, 1'b0, size, a, 64'd0, 4'd0, ent);
                        end
                    end
                end
            end
            if (HAS_VPU_TB != 0 && can_send_vpu(0) && ({$random(seed)} % 100) < (pct / 4)) begin
                wr = (({$random(seed)} % 2) == 0);
                a  = line_addr({$random(seed)} % NT, {$random(seed)} % NS, {$random(seed)} % NB);
                for (w = 0; w < LINE / 4; w = w + 1) vd[w*32 +: 32] = $random(seed);
                if (!rule_r3_clash(a, wr)) send_vpu(wr, a, vd, ent);
            end
        end
    endtask
    integer n_ecc_data, n_ecc_tag;
    task inject_ecc;
        integer bank, way, set, bitpos;
        begin
            bank   = {$random(seed)} % NB;
            way    = {$random(seed)} % WAYS;
            set    = {$random(seed)} % NS;
            if (({$random(seed)} % 4) != 0) begin
                bitpos = {$random(seed)} % CODED_LINE_W;
                flip_data_way(bank, way, set, bitpos);
                n_ecc_data = n_ecc_data + 1;
            end else begin
                bitpos = {$random(seed)} % CODED_TAG_W;
                flip_tag_way(bank, way, set, bitpos);
                n_ecc_tag = n_ecc_tag + 1;
            end
        end
    endtask
    integer mstate, mcnt, next_maint, mop, n_flush, n_clean;
    task maint_step;
        begin
            case (mstate)
                0: if (cyc >= next_maint) begin quiet = 1'b1; snp_en = 1'b0; mstate = 1; mcnt = 0; end
                1: begin
                       mcnt = mcnt + 1;
                       if (total_out == 0 && sg_idle) begin
                           mop = {$random(seed)} % 2;
                           if (mop == 1) flush = 1'b1; else clean = 1'b1;
                           mstate = 2;
                       end else if (mcnt > 200000) begin
                           errors = errors + 1; $display("ERROR: requests never drained before a flush / clean"); mstate = 0; quiet = 1'b0; snp_en = 1'b1;
                       end
                   end
                2: begin flush = 1'b0; clean = 1'b0; mstate = 3; mcnt = 0; end
                3: begin
                       mcnt = mcnt + 1;
                       if (flush_complete || clean_complete) begin
                           if (mop == 1) n_flush = n_flush + 1; else n_clean = n_clean + 1;
                           quiet = 1'b0; snp_en = 1'b1; mstate = 0;
                           next_maint = cyc + MAINT_MIN + ({$random(seed)} % MAINT_MIN);
                       end else if (mcnt > 300000) begin
                           errors = errors + 1; $display("ERROR: flush / clean never completed"); mstate = 0; quiet = 1'b0; snp_en = 1'b1;
                       end
                   end
                default: mstate = 0;
            endcase
        end
    endtask
    task snoops_off;
        integer t;
        begin
            snp_en = 1'b0;
            t = 0;
            while (!sg_idle && t < 100000) begin tick; t = t + 1; end
            if (!sg_idle) begin errors = errors + 1; $display("ERROR %0t: snoops never finished", $time); end
        end
    endtask
    integer n_l2_req, n_ecc_pulse, n_snp_taken;
    integer cov_bank;
    always @(posedge clk) begin
        if (rst) begin
            n_l2_req = 0; n_ecc_pulse = 0; n_snp_taken = 0;
        end else begin
            for (cov_bank = 0; cov_bank < 4; cov_bank = cov_bank + 1)
                if (dut.l1_dcache_req_valid_bus[cov_bank] === 1'b1 && dut.s0_dcache_req_ready_bus[cov_bank] === 1'b1) n_l2_req = n_l2_req + 1;
            if (dut.u_dcache.ecc_correctable_pulse === 1'b1) n_ecc_pulse = n_ecc_pulse + 1;
            if (snp_valid && snp_ready) n_snp_taken = n_snp_taken + 1;
        end
    end
    wire [25:0]  dump_flags = {dut.u_dcache.flush_complete, dut.u_dcache.clean_complete,
                               dut.u_dcache.cpu_request_stop_3, dut.u_dcache.cpu_request_stop_2,
                               dut.u_dcache.cpu_request_stop_1, dut.u_dcache.cpu_request_stop_0,
                               dut.u_dcache.l2_error_sticky, dut.u_dcache.amo_lock_timeout_sticky,
                               dut.u_dcache.ecc_correctable_pulse, dut.u_dcache.ecc_uncorrectable_sticky,
                               dut.u_dcache.l1d_rsp_ready_b3, dut.u_dcache.l1d_rsp_ready_b2,
                               dut.u_dcache.l1d_rsp_ready_b1, dut.u_dcache.l1d_rsp_ready_b0,
                               dut.u_dcache.l1d_snp_ready_b3, dut.u_dcache.l1d_snp_ready_b2,
                               dut.u_dcache.l1d_snp_ready_b1, dut.u_dcache.l1d_snp_ready_b0,
                               dut.u_dcache.l1_dcache_req_valid_b3, dut.u_dcache.l1_dcache_req_valid_b2,
                               dut.u_dcache.l1_dcache_req_valid_b1, dut.u_dcache.l1_dcache_req_valid_b0,
                               dut.u_dcache.l1d_ans_valid_b3, dut.u_dcache.l1d_ans_valid_b2,
                               dut.u_dcache.l1d_ans_valid_b1, dut.u_dcache.l1d_ans_valid_b0};
    wire [71:0]  dump_answer_0 = {dut.u_dcache.lsu_response_valid_0, dut.u_dcache.lsu_response_size_0,
                                  dut.u_dcache.lsu_response_master_id_0, dut.u_dcache.lsu_response_rob_index_0,
                                  dut.u_dcache.lsu_response_data_0};
    wire [71:0]  dump_answer_1 = {dut.u_dcache.lsu_response_valid_1, dut.u_dcache.lsu_response_size_1,
                                  dut.u_dcache.lsu_response_master_id_1, dut.u_dcache.lsu_response_rob_index_1,
                                  dut.u_dcache.lsu_response_data_1};
    wire [72:0]  dump_answer_2 = {dut.u_dcache.lsu_response_valid_2, dut.u_dcache.lsu_response_is_write_ack_2,
                                  dut.u_dcache.lsu_response_size_2, dut.u_dcache.lsu_response_master_id_2,
                                  dut.u_dcache.lsu_response_rob_index_2, dut.u_dcache.lsu_response_data_2};
    wire [518:0] dump_answer_3 = {dut.u_dcache.lsu_response_valid_3, dut.u_dcache.lsu_response_is_write_ack_3,
                                  dut.u_dcache.lsu_response_master_id_3, dut.u_dcache.lsu_response_rob_index_3,
                                  dut.u_dcache.lsu_response_data_3};
    wire [587:0] dump_request_0 = dut.u_dcache.l1_dcache_req_b0 & ~{587'd0, dut.u_dcache.l1_dcache_req_b0[523]};
    wire [587:0] dump_request_1 = dut.u_dcache.l1_dcache_req_b1 & ~{587'd0, dut.u_dcache.l1_dcache_req_b1[523]};
    wire [587:0] dump_request_2 = dut.u_dcache.l1_dcache_req_b2 & ~{587'd0, dut.u_dcache.l1_dcache_req_b2[523]};
    wire [587:0] dump_request_3 = dut.u_dcache.l1_dcache_req_b3 & ~{587'd0, dut.u_dcache.l1_dcache_req_b3[523]};
    wire [515:0] dump_snoop_answer_0 = dut.u_dcache.l1d_ans_data_b0;
    wire [515:0] dump_snoop_answer_1 = dut.u_dcache.l1d_ans_data_b1;
    wire [515:0] dump_snoop_answer_2 = dut.u_dcache.l1d_ans_data_b2;
    wire [515:0] dump_snoop_answer_3 = dut.u_dcache.l1d_ans_data_b3;
    reg  [25:0]  last_flags;
    reg  [71:0]  last_answer_0, last_answer_1;
    reg  [72:0]  last_answer_2;
    reg  [518:0] last_answer_3;
    reg  [587:0] last_request_0, last_request_1, last_request_2, last_request_3;
    reg  [515:0] last_snoop_answer_0, last_snoop_answer_1, last_snoop_answer_2, last_snoop_answer_3;
    integer      dump_fd, dump_lines, dump_cycle;
    reg          dump_on, dump_first;
    initial begin
        dump_lines = 0; dump_cycle = 0; dump_first = 1'b1;
`ifdef NO_DUMP
        dump_on = 1'b0; dump_fd = 0;
`else
        dump_fd = $fopen("pins_dump.txt", "w");
        dump_on = (dump_fd != 0);
`endif
    end
    always @(negedge clk) begin
        #4;
        if (dump_on) begin
            if (dump_first || last_flags !== dump_flags)                   begin $fdisplay(dump_fd, "%0d C %h",  dump_cycle, dump_flags);          dump_lines = dump_lines + 1; end
            if (dump_first || last_answer_0 !== dump_answer_0)             begin $fdisplay(dump_fd, "%0d R0 %h", dump_cycle, dump_answer_0);       dump_lines = dump_lines + 1; end
            if (dump_first || last_answer_1 !== dump_answer_1)             begin $fdisplay(dump_fd, "%0d R1 %h", dump_cycle, dump_answer_1);       dump_lines = dump_lines + 1; end
            if (dump_first || last_answer_2 !== dump_answer_2)             begin $fdisplay(dump_fd, "%0d R2 %h", dump_cycle, dump_answer_2);       dump_lines = dump_lines + 1; end
            if (dump_first || last_answer_3 !== dump_answer_3)             begin $fdisplay(dump_fd, "%0d R3 %h", dump_cycle, dump_answer_3);       dump_lines = dump_lines + 1; end
            if (dump_first || last_request_0 !== dump_request_0)           begin $fdisplay(dump_fd, "%0d Q0 %h", dump_cycle, dump_request_0);      dump_lines = dump_lines + 1; end
            if (dump_first || last_request_1 !== dump_request_1)           begin $fdisplay(dump_fd, "%0d Q1 %h", dump_cycle, dump_request_1);      dump_lines = dump_lines + 1; end
            if (dump_first || last_request_2 !== dump_request_2)           begin $fdisplay(dump_fd, "%0d Q2 %h", dump_cycle, dump_request_2);      dump_lines = dump_lines + 1; end
            if (dump_first || last_request_3 !== dump_request_3)           begin $fdisplay(dump_fd, "%0d Q3 %h", dump_cycle, dump_request_3);      dump_lines = dump_lines + 1; end
            if (dump_first || last_snoop_answer_0 !== dump_snoop_answer_0) begin $fdisplay(dump_fd, "%0d A0 %h", dump_cycle, dump_snoop_answer_0); dump_lines = dump_lines + 1; end
            if (dump_first || last_snoop_answer_1 !== dump_snoop_answer_1) begin $fdisplay(dump_fd, "%0d A1 %h", dump_cycle, dump_snoop_answer_1); dump_lines = dump_lines + 1; end
            if (dump_first || last_snoop_answer_2 !== dump_snoop_answer_2) begin $fdisplay(dump_fd, "%0d A2 %h", dump_cycle, dump_snoop_answer_2); dump_lines = dump_lines + 1; end
            if (dump_first || last_snoop_answer_3 !== dump_snoop_answer_3) begin $fdisplay(dump_fd, "%0d A3 %h", dump_cycle, dump_snoop_answer_3); dump_lines = dump_lines + 1; end
        end
        dump_first          = 1'b0;
        last_flags          = dump_flags;
        last_answer_0       = dump_answer_0;
        last_answer_1       = dump_answer_1;
        last_answer_2       = dump_answer_2;
        last_answer_3       = dump_answer_3;
        last_request_0      = dump_request_0;
        last_request_1      = dump_request_1;
        last_request_2      = dump_request_2;
        last_request_3      = dump_request_3;
        last_snoop_answer_0 = dump_snoop_answer_0;
        last_snoop_answer_1 = dump_snoop_answer_1;
        last_snoop_answer_2 = dump_snoop_answer_2;
        last_snoop_answer_3 = dump_snoop_answer_3;
        dump_cycle          = dump_cycle + 1;
    end
    initial begin
        rot = 0; mstate = 0; mcnt = 0; mop = 0; n_flush = 0; n_clean = 0; n_ecc_data = 0; n_ecc_tag = 0; quiet = 1'b0;
        init_tb;
        next_maint = cyc + MAINT_MIN;
        snp_en = 1'b1;
        $display("tb_nc_free_equiv: %0s build, seed %0d, pf_enable %0d, %0d cycles, snoops %0d %%, shared %0d %%, ECC flips %0d per 1000 cycles, vector port %0d",
`ifdef NCF_REF
                 "REFERENCE (with NC support)",
`else
                 "NEW (no NC support)",
`endif
                 SEED0, PF_ON_TB, RUN_LIMIT, SNP_PCT, MEM_SHARED_PCT, ECC_PER_MILLE, HAS_VPU_TB);
        while (cyc < RUN_LIMIT) begin
            tick;
            for (pp = 0; pp < PORTS; pp = pp + 1) read_enable[pp] = (({$random(seed)} % 100) < 80);
            vread_enable = (({$random(seed)} % 100) < 80);
            if (!quiet) drive_cycle(55);
            if (!quiet && ECC_PER_MILLE != 0 && ({$random(seed)} % 1000) < ECC_PER_MILLE) inject_ecc;
            maint_step;
            if ((cyc % 20000) == 0) $display("progress: cycle %0d, %0d requests sent, %0d answered", cyc, issued, answered);
        end
        t_wait = 0;
        while (mstate != 0 && t_wait < 400000) begin tick; maint_step; t_wait = t_wait + 1; end
        quiet = 1'b1;
        read_enable  = {PORTS{1'b1}};
        vread_enable = 1'b1;
        snoops_off;
        wait_drained(0);
        pulse_and_wait(1'b1);
        check_memory("final flush");
        repeat (20) tick;
        $display("coverage: %0d L2 requests, %0d flushes + %0d cleans with the CPU silent, %0d snoops taken (%0d sent, %0d invalidate, %0d present, %0d dirty answers), ECC flips %0d data + %0d tag, %0d correctable pulses",
                 n_l2_req, n_flush, n_clean, n_snp_taken, u_snp.n_sent, u_snp.n_inv, u_snp.n_present, u_snp.n_dirty,
                 n_ecc_data, n_ecc_tag, n_ecc_pulse);
        if (dump_on) begin
            dump_on = 1'b0;
            $fclose(dump_fd);
        end
        $display("EQUIV-DUMP: %0d lines over %0d cycles", dump_lines, dump_cycle);
        finish_tb("tb_nc_free_equiv");
    end
endmodule
