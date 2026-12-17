`ifndef NCF_NC_AXI_BYPASS_V
`define NCF_NC_AXI_BYPASS_V
`timescale 1ns/1ps
`default_nettype none
module ncf_nc_axi_bypass #(
    parameter ADDR_WIDTH      = 64,
    parameter DATA_WIDTH      = 64,
    parameter SIZE_WIDTH      = 2,
    parameter MASTER_ID_WIDTH = 2,
    parameter IDX_WIDTH       = 3,
    parameter DEPTH           = 8,
    parameter AXI_DATA_WIDTH  = 128,
    parameter AXI_ID_WIDTH    = 6,
    parameter AXI_ID          = 0
) (
    input  wire                          clk,
    input  wire                          rst,
    input  wire                          request_valid,
    input  wire                          request_is_write,
    input  wire [SIZE_WIDTH-1:0]         request_size,
    input  wire [MASTER_ID_WIDTH-1:0]    request_master_id,
    input  wire [IDX_WIDTH-1:0]          request_idx,
    input  wire [ADDR_WIDTH-1:0]         request_addr,
    input  wire [DATA_WIDTH-1:0]         request_data,
    input  wire                          cacheable_sent,
    input  wire [IDX_WIDTH-1:0]          cacheable_sent_idx,
    input  wire                          cacheable_answered,
    input  wire [IDX_WIDTH-1:0]          cacheable_answered_idx,
    output wire                          answer_valid,
    input  wire                          answer_ready,
    output wire                          answer_is_write_ack,
    output wire [SIZE_WIDTH-1:0]         answer_size,
    output wire [MASTER_ID_WIDTH-1:0]    answer_master_id,
    output wire [IDX_WIDTH-1:0]          answer_idx,
    output wire [DATA_WIDTH-1:0]         answer_data,
    output wire                          queue_full,
    output wire [AXI_ID_WIDTH-1:0]       m_axi_arid,
    output wire [ADDR_WIDTH-1:0]         m_axi_araddr,
    output wire [7:0]                    m_axi_arlen,
    output wire [2:0]                    m_axi_arsize,
    output wire [1:0]                    m_axi_arburst,
    output wire [3:0]                    m_axi_arcache,
    output wire [2:0]                    m_axi_arprot,
    output wire                          m_axi_arvalid,
    input  wire                          m_axi_arready,
    input  wire [AXI_ID_WIDTH-1:0]       m_axi_rid,
    input  wire [AXI_DATA_WIDTH-1:0]     m_axi_rdata,
    input  wire [1:0]                    m_axi_rresp,
    input  wire                          m_axi_rlast,
    input  wire                          m_axi_rvalid,
    output wire                          m_axi_rready,
    output wire [AXI_ID_WIDTH-1:0]       m_axi_awid,
    output wire [ADDR_WIDTH-1:0]         m_axi_awaddr,
    output wire [7:0]                    m_axi_awlen,
    output wire [2:0]                    m_axi_awsize,
    output wire [1:0]                    m_axi_awburst,
    output wire [3:0]                    m_axi_awcache,
    output wire [2:0]                    m_axi_awprot,
    output wire                          m_axi_awvalid,
    input  wire                          m_axi_awready,
    output wire [AXI_DATA_WIDTH-1:0]     m_axi_wdata,
    output wire [AXI_DATA_WIDTH/8-1:0]   m_axi_wstrb,
    output wire                          m_axi_wlast,
    output wire                          m_axi_wvalid,
    input  wire                          m_axi_wready,
    input  wire [AXI_ID_WIDTH-1:0]       m_axi_bid,
    input  wire [1:0]                    m_axi_bresp,
    input  wire                          m_axi_bvalid,
    output wire                          m_axi_bready
);
    localparam IDX_COUNT   = 1 << IDX_WIDTH;
    localparam POINTER_W   = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam COUNT_W     = $clog2(DEPTH + 1);
    localparam LANES       = AXI_DATA_WIDTH / 8;
    localparam LANE_BITS   = $clog2(LANES);
    localparam DATA_BYTES  = DATA_WIDTH / 8;
    localparam STATE_IDLE  = 3'd0;
    localparam STATE_READ  = 3'd1;
    localparam STATE_WRITE = 3'd2;
    localparam STATE_SHOW  = 3'd3;
    reg                        entry_is_write [0:DEPTH-1];
    reg  [SIZE_WIDTH-1:0]      entry_size     [0:DEPTH-1];
    reg  [MASTER_ID_WIDTH-1:0] entry_master   [0:DEPTH-1];
    reg  [IDX_WIDTH-1:0]       entry_idx      [0:DEPTH-1];
    reg  [ADDR_WIDTH-1:0]      entry_addr     [0:DEPTH-1];
    reg  [DATA_WIDTH-1:0]      entry_data     [0:DEPTH-1];
    reg  [IDX_COUNT-1:0]       entry_wait     [0:DEPTH-1];
    reg  [POINTER_W-1:0]       head_pointer;
    reg  [POINTER_W-1:0]       tail_pointer;
    reg  [COUNT_W-1:0]         fill_count;
    reg  [IDX_COUNT-1:0]       pending_cacheable;
    reg  [2:0]                 state;
    reg                        address_sent;
    reg                        data_sent;
    reg  [ADDR_WIDTH-1:0]      open_addr;
    reg  [SIZE_WIDTH-1:0]      open_size;
    reg  [DATA_WIDTH-1:0]      open_data;
    reg                        open_is_write;
    reg  [MASTER_ID_WIDTH-1:0] open_master;
    reg  [IDX_WIDTH-1:0]       open_idx;
    reg  [DATA_WIDTH-1:0]      load_value;
    reg  [DATA_WIDTH-1:0]      shown_data;
    reg  [IDX_COUNT-1:0]       answered_bit;
    reg  [IDX_COUNT-1:0]       sent_bit;
    reg  [DATA_WIDTH-1:0]      lane_value;
    integer                    entry_i;
    integer                    byte_i;
    wire [LANE_BITS-1:0] open_lane  = open_addr[LANE_BITS-1:0];
    wire                 head_ready = (fill_count != {COUNT_W{1'b0}}) && (entry_wait[head_pointer] == {IDX_COUNT{1'b0}});
    wire                 start      = (state == STATE_IDLE) && head_ready;
    wire                 shown_taken = (state == STATE_SHOW) && answer_ready;
    wire [LANES-1:0] open_strobes = ((({{(LANES-1){1'b0}}, 1'b1} << (1 << open_size)) - 1'b1) << open_lane);
    always @(posedge clk) begin
        if (rst) begin
            head_pointer      <= {POINTER_W{1'b0}};
            tail_pointer      <= {POINTER_W{1'b0}};
            fill_count        <= {COUNT_W{1'b0}};
            pending_cacheable <= {IDX_COUNT{1'b0}};
            state             <= STATE_IDLE;
            address_sent      <= 1'b0;
            data_sent         <= 1'b0;
        end else begin
            answered_bit = cacheable_answered ? ({{(IDX_COUNT-1){1'b0}}, 1'b1} << cacheable_answered_idx) : {IDX_COUNT{1'b0}};
            sent_bit     = cacheable_sent     ? ({{(IDX_COUNT-1){1'b0}}, 1'b1} << cacheable_sent_idx)     : {IDX_COUNT{1'b0}};
            pending_cacheable <= (pending_cacheable & ~answered_bit) | sent_bit;
            for (entry_i = 0; entry_i < DEPTH; entry_i = entry_i + 1)
                entry_wait[entry_i] <= entry_wait[entry_i] & ~answered_bit;
            case (state)
                STATE_IDLE: if (start) begin
                    open_addr     <= entry_addr[head_pointer];
                    open_size     <= entry_size[head_pointer];
                    open_data     <= entry_data[head_pointer];
                    open_is_write <= entry_is_write[head_pointer];
                    open_master   <= entry_master[head_pointer];
                    open_idx      <= entry_idx[head_pointer];
                    address_sent  <= 1'b0;
                    data_sent     <= 1'b0;
                    state         <= entry_is_write[head_pointer] ? STATE_WRITE : STATE_READ;
                    head_pointer  <= (head_pointer == DEPTH - 1) ? {POINTER_W{1'b0}} : head_pointer + 1'b1;
                end
                STATE_READ: begin
                    if (m_axi_arvalid && m_axi_arready) address_sent <= 1'b1;
                    if (m_axi_rvalid && m_axi_rready) begin
                        lane_value = m_axi_rdata >> (open_lane * 8);
                        load_value = {DATA_WIDTH{1'b0}};
                        for (byte_i = 0; byte_i < DATA_BYTES; byte_i = byte_i + 1)
                            if (byte_i < (1 << open_size)) load_value[byte_i*8 +: 8] = lane_value[byte_i*8 +: 8];
                        if (m_axi_rresp != 2'b00)
                            $display("[%0t] ERROR ncf_nc_axi_bypass: NC load 0x%h answered with RRESP %0d", $time, open_addr, m_axi_rresp);
                        if (!m_axi_rlast)
                            $display("[%0t] ERROR ncf_nc_axi_bypass: NC load 0x%h: R beat without RLAST (len 0 was sent)", $time, open_addr);
                        shown_data <= load_value;
                        state <= STATE_SHOW;
                    end
                end
                STATE_WRITE: begin
                    if (m_axi_awvalid && m_axi_awready) address_sent <= 1'b1;
                    if (m_axi_wvalid && m_axi_wready)   data_sent    <= 1'b1;
                    if (m_axi_bvalid && m_axi_bready) begin
                        if (m_axi_bresp != 2'b00)
                            $display("[%0t] ERROR ncf_nc_axi_bypass: NC store 0x%h answered with BRESP %0d", $time, open_addr, m_axi_bresp);
                        shown_data <= {DATA_WIDTH{1'b0}};
                        state      <= STATE_SHOW;
                    end
                end
                STATE_SHOW: if (answer_ready) state <= STATE_IDLE;
                default:    state <= STATE_IDLE;
            endcase
            if (request_valid) begin
                entry_is_write[tail_pointer] <= request_is_write;
                entry_size[tail_pointer]     <= request_size;
                entry_master[tail_pointer]   <= request_master_id;
                entry_idx[tail_pointer]      <= request_idx;
                entry_addr[tail_pointer]     <= request_addr;
                entry_data[tail_pointer]     <= request_data;
                entry_wait[tail_pointer]     <= pending_cacheable & ~answered_bit;
                tail_pointer                 <= (tail_pointer == DEPTH - 1) ? {POINTER_W{1'b0}} : tail_pointer + 1'b1;
                if (fill_count == DEPTH)
                    $display("[%0t] ERROR ncf_nc_axi_bypass: an NC access arrived while the queue is full", $time);
            end
            fill_count <= fill_count + (request_valid ? 1'b1 : 1'b0) - (start ? 1'b1 : 1'b0);
        end
    end
    assign m_axi_arid    = AXI_ID;
    assign m_axi_araddr  = open_addr;
    assign m_axi_arlen   = 8'd0;
    assign m_axi_arsize  = {{(3-SIZE_WIDTH){1'b0}}, open_size};
    assign m_axi_arburst = 2'b01;
    assign m_axi_arcache = 4'd0;
    assign m_axi_arprot  = 3'd0;
    assign m_axi_arvalid = (state == STATE_READ) && !address_sent;
    assign m_axi_rready  = (state == STATE_READ);
    assign m_axi_awid    = AXI_ID;
    assign m_axi_awaddr  = open_addr;
    assign m_axi_awlen   = 8'd0;
    assign m_axi_awsize  = {{(3-SIZE_WIDTH){1'b0}}, open_size};
    assign m_axi_awburst = 2'b01;
    assign m_axi_awcache = 4'd0;
    assign m_axi_awprot  = 3'd0;
    assign m_axi_awvalid = (state == STATE_WRITE) && !address_sent;
    assign m_axi_wdata   = {{(AXI_DATA_WIDTH-DATA_WIDTH){1'b0}}, open_data} << (open_lane * 8);
    assign m_axi_wstrb   = open_strobes;
    assign m_axi_wlast   = 1'b1;
    assign m_axi_wvalid  = (state == STATE_WRITE) && !data_sent;
    assign m_axi_bready  = (state == STATE_WRITE);
    assign answer_valid        = (state == STATE_SHOW);
    assign answer_is_write_ack = open_is_write;
    assign answer_size         = open_size;
    assign answer_master_id    = open_master;
    assign answer_idx          = open_idx;
    assign answer_data         = shown_data;
    assign queue_full          = (fill_count == DEPTH);
    wire unused_ok = &{1'b0, m_axi_rid, m_axi_bid, shown_taken};
endmodule
`default_nettype wire
`endif
