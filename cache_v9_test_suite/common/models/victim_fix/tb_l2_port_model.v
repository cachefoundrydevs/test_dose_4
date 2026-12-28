`timescale 1ns/1ps
`default_nettype none
module tb_l2_port_model #(
    parameter BANK_ID          = 0,
    parameter REQ_PACKET_WIDTH = 588,
    parameter RSP_PACKET_WIDTH = 522,
    parameter LINE_WIDTH       = 512,
    parameter QUEUE_DEPTH      = 16,
    parameter MEMORY_LINES     = 4096
) (
    input  wire                        clk,
    input  wire                        rst,
    input  wire [31:0]                 latency_cycles,
    input  wire                        request_valid,
    input  wire [REQ_PACKET_WIDTH-1:0] request_packet,
    input  wire                        request_nc,
    output wire                        request_ready,
    output wire                        response_valid,
    output wire [RSP_PACKET_WIDTH-1:0] response_packet,
    input  wire                        response_ready,
    input  wire [63:0]                 probe_line_addr,
    output wire [LINE_WIDTH-1:0]       probe_line_data,
    output reg                         model_error,
    output reg  [31:0]                 read_count,
    output reg  [31:0]                 write_count
);
    localparam REQ_ADDR_LSB   = REQ_PACKET_WIDTH - 64;
    localparam REQ_RW_BIT     = REQ_ADDR_LSB - 1;
    localparam REQ_TRID_LSB   = REQ_RW_BIT - 2 - 6;
    localparam REQ_DATA_LSB   = 3;
    localparam TRID_WIDTH     = 6;
    localparam WORDS_PER_LINE = LINE_WIDTH / 64;
    localparam MEMORY_INDEX_WIDTH = $clog2(MEMORY_LINES);
    localparam QUEUE_INDEX_WIDTH  = $clog2(QUEUE_DEPTH);
    localparam MEMORY_INDEX_LSB   = 8;
    localparam TAG_LSB            = MEMORY_INDEX_LSB + MEMORY_INDEX_WIDTH;
    localparam TAG_WIDTH          = 64 - TAG_LSB;
    function [LINE_WIDTH-1:0] initial_line;
        input [63:0] line_byte_addr;
        integer word_idx;
        begin
            for (word_idx = 0; word_idx < WORDS_PER_LINE; word_idx = word_idx + 1)
                initial_line[word_idx*64 +: 64] = {16'hC0DE, word_idx[7:0], line_byte_addr[39:6], 6'd0};
        end
    endfunction
    reg [LINE_WIDTH-1:0] memory_line    [0:MEMORY_LINES-1];
    reg [TAG_WIDTH-1:0]  memory_tag     [0:MEMORY_LINES-1];
    reg [MEMORY_LINES-1:0] memory_written;
    reg                     queue_is_write [0:QUEUE_DEPTH-1];
    reg [TRID_WIDTH-1:0]    queue_trid     [0:QUEUE_DEPTH-1];
    reg [LINE_WIDTH-1:0]    queue_data     [0:QUEUE_DEPTH-1];
    reg [31:0]              queue_due      [0:QUEUE_DEPTH-1];
    reg [QUEUE_INDEX_WIDTH-1:0] queue_head;
    reg [QUEUE_INDEX_WIDTH-1:0] queue_tail;
    reg [QUEUE_INDEX_WIDTH:0]   queue_count;
    reg [31:0]              cycle_count;
    wire [63:0]                   request_addr     = request_packet[REQ_ADDR_LSB +: 64];
    wire                          request_is_write = request_packet[REQ_RW_BIT];
    wire [TRID_WIDTH-1:0]         request_trid     = request_packet[REQ_TRID_LSB +: TRID_WIDTH];
    wire [LINE_WIDTH-1:0]         request_data     = request_packet[REQ_DATA_LSB +: LINE_WIDTH];
    wire [MEMORY_INDEX_WIDTH-1:0] request_index    = request_addr[MEMORY_INDEX_LSB +: MEMORY_INDEX_WIDTH];
    wire [TAG_WIDTH-1:0]          request_tag      = request_addr[TAG_LSB +: TAG_WIDTH];
    wire                          request_take     = request_valid && request_ready;
    assign request_ready = (queue_count < QUEUE_DEPTH);
    assign response_valid  = (queue_count != 0) && (cycle_count >= queue_due[queue_head]);
    assign response_packet = {2'b01, queue_trid[queue_head], queue_data[queue_head], 1'b0, 1'b0};
    wire response_take = response_valid && response_ready;
    wire [MEMORY_INDEX_WIDTH-1:0] probe_index = probe_line_addr[MEMORY_INDEX_LSB +: MEMORY_INDEX_WIDTH];
    assign probe_line_data = (memory_written[probe_index] && (memory_tag[probe_index] == probe_line_addr[TAG_LSB +: TAG_WIDTH])) ?
                             memory_line[probe_index] : initial_line(probe_line_addr);
    always @(posedge clk) begin
        if (rst) begin
            queue_head     <= {QUEUE_INDEX_WIDTH{1'b0}};
            queue_tail     <= {QUEUE_INDEX_WIDTH{1'b0}};
            queue_count    <= {(QUEUE_INDEX_WIDTH+1){1'b0}};
            cycle_count    <= 32'd0;
            memory_written <= {MEMORY_LINES{1'b0}};
            model_error    <= 1'b0;
            read_count     <= 32'd0;
            write_count    <= 32'd0;
        end else begin
            cycle_count <= cycle_count + 1'b1;
            if (request_take) begin
                if (request_nc) begin
                    $display("tb_l2_port_model %0d: ERROR non-cacheable request (not expected in this test)", BANK_ID);
                    model_error <= 1'b1;
                end
                if (memory_written[request_index] && (memory_tag[request_index] != request_tag)) begin
                    $display("tb_l2_port_model %0d: ERROR memory alias at address %h", BANK_ID, request_addr);
                    model_error <= 1'b1;
                end
                queue_is_write[queue_tail] <= request_is_write;
                queue_trid[queue_tail]     <= request_trid;
                queue_due[queue_tail]      <= cycle_count + latency_cycles;
                if (request_is_write) begin
                    memory_line[request_index]    <= request_data;
                    memory_tag[request_index]     <= request_tag;
                    memory_written[request_index] <= 1'b1;
                    queue_data[queue_tail]        <= {LINE_WIDTH{1'b0}};
                    write_count                   <= write_count + 1'b1;
                end else begin
                    queue_data[queue_tail] <= (memory_written[request_index] && (memory_tag[request_index] == request_tag)) ?
                                              memory_line[request_index] : initial_line(request_addr);
                    read_count             <= read_count + 1'b1;
                end
                queue_tail <= queue_tail + 1'b1;
            end
            if (response_take) queue_head <= queue_head + 1'b1;
            queue_count <= queue_count + (request_take ? 1'b1 : 1'b0) - (response_take ? 1'b1 : 1'b0);
        end
    end
endmodule
`default_nettype wire
