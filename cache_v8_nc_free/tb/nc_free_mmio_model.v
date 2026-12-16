`timescale 1ns/1ps
`default_nettype none
module nc_free_mmio_model #(
    parameter ADDR_WIDTH      = 64,
    parameter DATA_WIDTH      = 64,
    parameter SIZE_WIDTH      = 2,
    parameter MASTER_ID_WIDTH = 2,
    parameter IDX_WIDTH       = 3,
    parameter DEPTH           = 8,
    parameter LATENCY         = 8,
    parameter WINDOW_BITS     = 12
) (
    input  wire                        clk,
    input  wire                        rst,
    input  wire                        request_valid,
    input  wire                        request_is_write,
    input  wire [SIZE_WIDTH-1:0]       request_size,
    input  wire [MASTER_ID_WIDTH-1:0]  request_master_id,
    input  wire [IDX_WIDTH-1:0]        request_idx,
    input  wire [ADDR_WIDTH-1:0]       request_addr,
    input  wire [DATA_WIDTH-1:0]       request_data,
    input  wire                        cacheable_sent,
    input  wire [IDX_WIDTH-1:0]        cacheable_sent_idx,
    input  wire                        cacheable_answered,
    input  wire [IDX_WIDTH-1:0]        cacheable_answered_idx,
    output wire                        answer_valid,
    input  wire                        answer_ready,
    output wire                        answer_is_write_ack,
    output wire [SIZE_WIDTH-1:0]       answer_size,
    output wire [MASTER_ID_WIDTH-1:0]  answer_master_id,
    output wire [IDX_WIDTH-1:0]        answer_idx,
    output wire [DATA_WIDTH-1:0]       answer_data,
    output wire                        queue_full
);
    localparam IDX_COUNT    = 1 << IDX_WIDTH;
    localparam POINTER_W    = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam COUNT_W      = $clog2(DEPTH + 1);
    localparam WINDOW_BYTES = 1 << WINDOW_BITS;
    localparam DATA_BYTES   = DATA_WIDTH / 8;
    localparam TIMER_W      = $clog2(LATENCY + 1) + 1;
    reg  [7:0]                 device_bytes   [0:WINDOW_BYTES-1];
    reg                        entry_is_write [0:DEPTH-1];
    reg  [SIZE_WIDTH-1:0]      entry_size     [0:DEPTH-1];
    reg  [MASTER_ID_WIDTH-1:0] entry_master   [0:DEPTH-1];
    reg  [IDX_WIDTH-1:0]       entry_idx      [0:DEPTH-1];
    reg  [ADDR_WIDTH-1:0]      entry_addr     [0:DEPTH-1];
    reg  [DATA_WIDTH-1:0]      entry_data     [0:DEPTH-1];
    reg  [IDX_COUNT-1:0]       entry_wait     [0:DEPTH-1];
    reg  [TIMER_W-1:0]         entry_timer    [0:DEPTH-1];
    reg  [POINTER_W-1:0]       head_pointer, tail_pointer;
    reg  [COUNT_W-1:0]         fill_count;
    reg  [IDX_COUNT-1:0]       pending_cacheable;
    reg                        shown_valid;
    reg                        shown_is_write;
    reg  [SIZE_WIDTH-1:0]      shown_size;
    reg  [MASTER_ID_WIDTH-1:0] shown_master;
    reg  [IDX_WIDTH-1:0]       shown_idx;
    reg  [DATA_WIDTH-1:0]      shown_data;
    integer                    entry_i, byte_i, init_i;
    reg  [IDX_COUNT-1:0]       answered_bit;
    reg  [DATA_WIDTH-1:0]      load_value;
    reg  [WINDOW_BITS-1:0]     byte_addr;
    initial for (init_i = 0; init_i < WINDOW_BYTES; init_i = init_i + 1) device_bytes[init_i] = 8'd0;
    wire head_ready = (fill_count != 0) && (entry_wait[head_pointer] == {IDX_COUNT{1'b0}}) &&
                      (entry_timer[head_pointer] == {TIMER_W{1'b0}}) && (!shown_valid || answer_ready);
    always @(posedge clk) begin
        if (rst) begin
            head_pointer      <= {POINTER_W{1'b0}};
            tail_pointer      <= {POINTER_W{1'b0}};
            fill_count        <= {COUNT_W{1'b0}};
            pending_cacheable <= {IDX_COUNT{1'b0}};
            shown_valid       <= 1'b0;
        end else begin
            answered_bit = cacheable_answered ? ({{(IDX_COUNT-1){1'b0}}, 1'b1} << cacheable_answered_idx) : {IDX_COUNT{1'b0}};
            pending_cacheable <= (pending_cacheable & ~answered_bit) |
                                 (cacheable_sent ? ({{(IDX_COUNT-1){1'b0}}, 1'b1} << cacheable_sent_idx) : {IDX_COUNT{1'b0}});
            for (entry_i = 0; entry_i < DEPTH; entry_i = entry_i + 1) begin
                entry_wait[entry_i] <= entry_wait[entry_i] & ~answered_bit;
                if (entry_timer[entry_i] != {TIMER_W{1'b0}}) entry_timer[entry_i] <= entry_timer[entry_i] - 1'b1;
            end
            if (shown_valid && answer_ready) shown_valid <= 1'b0;
            if (head_ready) begin
                load_value = {DATA_WIDTH{1'b0}};
                for (byte_i = 0; byte_i < DATA_BYTES; byte_i = byte_i + 1) begin
                    byte_addr = entry_addr[head_pointer][WINDOW_BITS-1:0] + byte_i;
                    if (byte_i < (1 << entry_size[head_pointer])) begin
                        if (entry_is_write[head_pointer]) device_bytes[byte_addr] <= entry_data[head_pointer][byte_i*8 +: 8];
                        else                              load_value[byte_i*8 +: 8] = device_bytes[byte_addr];
                    end
                end
                shown_valid    <= 1'b1;
                shown_is_write <= entry_is_write[head_pointer];
                shown_size     <= entry_size[head_pointer];
                shown_master   <= entry_master[head_pointer];
                shown_idx      <= entry_idx[head_pointer];
                shown_data     <= entry_is_write[head_pointer] ? {DATA_WIDTH{1'b0}} : load_value;
                head_pointer   <= (head_pointer == DEPTH - 1) ? {POINTER_W{1'b0}} : head_pointer + 1'b1;
            end
            if (request_valid) begin
                entry_is_write[tail_pointer] <= request_is_write;
                entry_size[tail_pointer]     <= request_size;
                entry_master[tail_pointer]   <= request_master_id;
                entry_idx[tail_pointer]      <= request_idx;
                entry_addr[tail_pointer]     <= request_addr;
                entry_data[tail_pointer]     <= request_data;
                entry_wait[tail_pointer]     <= pending_cacheable & ~answered_bit;
                entry_timer[tail_pointer]    <= LATENCY - 1;
                tail_pointer                 <= (tail_pointer == DEPTH - 1) ? {POINTER_W{1'b0}} : tail_pointer + 1'b1;
                if (fill_count == DEPTH)
                    $display("[%0t] ERROR nc_free_mmio_model: an NC access arrived while the queue is full", $time);
            end
            fill_count <= fill_count + (request_valid ? 1'b1 : 1'b0) - (head_ready ? 1'b1 : 1'b0);
        end
    end
    assign answer_valid        = shown_valid;
    assign answer_is_write_ack = shown_is_write;
    assign answer_size         = shown_size;
    assign answer_master_id    = shown_master;
    assign answer_idx          = shown_idx;
    assign answer_data         = shown_data;
    assign queue_full          = (fill_count == DEPTH);
endmodule
`default_nettype wire
