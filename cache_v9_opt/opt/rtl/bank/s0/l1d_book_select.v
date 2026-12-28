`ifndef L1D_BOOK_SELECT_V
`define L1D_BOOK_SELECT_V
`default_nettype none
`include "l1d_defines.vh"
module l1d_book_select #(
    parameter REFILL_SKIP_CYCLES = 3,
    parameter REFILL_SNP_LOSS_MAX  = 8,
    parameter BOOK_KIND_WIDTH = 5
) (
    input  wire                   clk,
    input  wire                   rst,
    input  wire                   snoop_offer_valid,
    input  wire                   snoop_credit_ok,
    input  wire                   refill_token_valid,
    input  wire                   maintenance_token_valid,
    input  wire                   entry_ready_valid,
    input  wire                   fresh_issue,
    input  wire                   entry_credit_ok_no_fresh,
    input  wire                   entry_credit_ok_fresh,
    input  wire                   arrival_offer_no_fresh,
    input  wire                   arrival_offer_fresh,
    input  wire                   prefetch_valid,
    input  wire                   amo_issued_no_fresh,
    input  wire                   amo_issued_fresh,
    input  wire                   store_in_flight_next,
    input  wire                   amo_write_next,
    output reg                    book_valid_q,
    output reg  [BOOK_KIND_WIDTH-1:0] book_kind_onehot_q,
    output reg                    fresh_allowed_q,
    output wire                   book_now_snoop,
    output wire                   book_now_refill,
    output wire                   book_now_maintenance,
    output wire                   book_now_entry,
    output wire                   book_now_prefetch,
    output wire                   book_arrival_allowed_no_fresh,
    output wire                   book_arrival_allowed_fresh
);
    localparam SKIP_CNT_WIDTH   = (REFILL_SKIP_CYCLES > 0) ? $clog2(REFILL_SKIP_CYCLES + 1) : 1;
    localparam STARVE_CNT_WIDTH = $clog2(REFILL_SNP_LOSS_MAX + 1);
    localparam [SKIP_CNT_WIDTH-1:0]   SKIP_CNT_LOAD   = REFILL_SKIP_CYCLES;
    localparam [STARVE_CNT_WIDTH-1:0] STARVE_CNT_MAX = REFILL_SNP_LOSS_MAX;
    localparam BOOK_SNOOP_BIT  = 0;
    localparam BOOK_REFILL_BIT = 1;
    localparam BOOK_MAINTENANCE_BIT  = 2;
    localparam BOOK_ENTRY_BIT  = 3;
    localparam BOOK_PF_BIT     = 4;
    reg  [SKIP_CNT_WIDTH-1:0]   skip_cnt_q;
    reg                 skip_open_q;
    reg  [STARVE_CNT_WIDTH-1:0] starve_cnt_q;
    reg                 starve_reached_q;
    wire door_open_next;
    wire snoop_wants_go;
    wire snoop_ok;
    wire snoop_waits;
    wire refill_ok;
    wire maintenance_ok;
    wire cpu_go_base;
    wire cpu_go_no_fresh;
    wire cpu_go_fresh;
    assign door_open_next = skip_open_q && !(fresh_issue ? amo_issued_fresh : amo_issued_no_fresh);
    assign snoop_wants_go  = snoop_offer_valid && snoop_credit_ok && !(starve_reached_q && refill_token_valid);
    assign snoop_ok       = snoop_wants_go && !store_in_flight_next;
    assign snoop_waits    = snoop_wants_go && store_in_flight_next;
    assign refill_ok      = refill_token_valid && !snoop_ok && !store_in_flight_next;
    assign maintenance_ok       = maintenance_token_valid && !snoop_ok && !refill_token_valid && !store_in_flight_next;
    assign cpu_go_base     = skip_open_q && !snoop_wants_go && !refill_token_valid && !maintenance_token_valid && !amo_write_next;
    assign cpu_go_no_fresh = cpu_go_base && !amo_issued_no_fresh;
    assign cpu_go_fresh    = cpu_go_base && !amo_issued_fresh;
    assign book_now_snoop    = door_open_next && snoop_ok;
    assign book_now_refill   = door_open_next && refill_ok;
    assign book_now_maintenance    = door_open_next && maintenance_ok;
    wire entry_offer_no_fresh;
    wire entry_offer_fresh;
    assign entry_offer_no_fresh = entry_ready_valid && entry_credit_ok_no_fresh;
    assign entry_offer_fresh    = entry_ready_valid && entry_credit_ok_fresh;
    assign book_now_entry    = fresh_issue ? (cpu_go_fresh && entry_offer_fresh) : (cpu_go_no_fresh && entry_offer_no_fresh);
    assign book_arrival_allowed_no_fresh = cpu_go_no_fresh && !entry_offer_no_fresh;
    assign book_arrival_allowed_fresh    = cpu_go_fresh    && !entry_offer_fresh;
    wire cpu_booked_no_fresh;
    wire cpu_booked_fresh;
    wire idle_no_fresh;
    wire idle_fresh;
    wire book_now_cpu;
    wire book_now_idle;
    assign cpu_booked_no_fresh = cpu_go_no_fresh &&  (entry_offer_no_fresh || arrival_offer_no_fresh);
    assign cpu_booked_fresh    = cpu_go_fresh    &&  (entry_offer_fresh    || arrival_offer_fresh);
    assign idle_no_fresh       = cpu_go_no_fresh && !(entry_offer_no_fresh || arrival_offer_no_fresh);
    assign idle_fresh          = cpu_go_fresh    && !(entry_offer_fresh    || arrival_offer_fresh);
    assign book_now_cpu  = fresh_issue ? cpu_booked_fresh : cpu_booked_no_fresh;
    assign book_now_idle = fresh_issue ? idle_fresh       : idle_no_fresh;
    assign book_now_prefetch = book_now_idle && prefetch_valid;
    wire book_now_any;
    assign book_now_any = book_now_snoop || book_now_refill || book_now_maintenance || book_now_cpu || book_now_prefetch;
    always @(posedge clk) begin : book_proc
        if (rst) begin
            book_valid_q    <= 1'b0;
            book_kind_onehot_q     <= {BOOK_KIND_WIDTH{1'b0}};
            fresh_allowed_q <= 1'b1;
        end else begin
            book_valid_q                <= book_now_any;
            book_kind_onehot_q[BOOK_SNOOP_BIT]   <= book_now_snoop;
            book_kind_onehot_q[BOOK_REFILL_BIT]  <= book_now_refill;
            book_kind_onehot_q[BOOK_MAINTENANCE_BIT]   <= book_now_maintenance;
            book_kind_onehot_q[BOOK_ENTRY_BIT]   <= book_now_cpu;
            book_kind_onehot_q[BOOK_PF_BIT]      <= book_now_prefetch;
            fresh_allowed_q             <= book_now_idle && !prefetch_valid;
        end
    end
    always @(posedge clk) begin : skip_proc
        if (rst) begin
            skip_cnt_q      <= {SKIP_CNT_WIDTH{1'b0}};
            skip_open_q <= 1'b1;
        end else if (book_now_refill) begin
            skip_cnt_q      <= SKIP_CNT_LOAD;
            skip_open_q <= (REFILL_SKIP_CYCLES == 0);
        end else if (!skip_open_q) begin
            skip_cnt_q      <= skip_cnt_q - 1'b1;
            skip_open_q <= (skip_cnt_q == {{(SKIP_CNT_WIDTH-1){1'b0}}, 1'b1});
        end
    end
    always @(posedge clk) begin : starve_proc
        if (rst || book_now_refill || !refill_token_valid) begin
            starve_cnt_q <= {STARVE_CNT_WIDTH{1'b0}};
            starve_reached_q     <= 1'b0;
        end else if (book_now_snoop && !starve_reached_q) begin
            starve_cnt_q <= starve_cnt_q + 1'b1;
            starve_reached_q     <= (starve_cnt_q == STARVE_CNT_MAX - 1'b1);
        end
    end
endmodule
`default_nettype wire
`endif
