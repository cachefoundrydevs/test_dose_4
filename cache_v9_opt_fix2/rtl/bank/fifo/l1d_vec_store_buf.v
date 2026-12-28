`ifndef L1D_VEC_STORE_BUF_V
`define L1D_VEC_STORE_BUF_V
`default_nettype none
`include "l1d_defines.vh"
module l1d_vec_store_buf #(
    `L1D_PARAMS,
    parameter BANK_ID = 0
) (
    clk, rst,
    write_valid, write_line_data, slot_available, write_slot,
    slot_line_flat,
    release_valid, release_slot
);
    `include "l1d_encodings.vh"
    `include "l1d_fields.vh"
    input  wire                   clk;
    input  wire                   rst;
    input  wire                   write_valid;
    input  wire [LINE_WIDTH-1:0]      write_line_data;
    output wire                   slot_available;
    output reg  [VECTOR_SLOT_IDX_WIDTH-1:0]  write_slot;
    output wire [VECTOR_STORE_SLOTS*LINE_WIDTH-1:0] slot_line_flat;
    input  wire                   release_valid;
    input  wire [VECTOR_SLOT_IDX_WIDTH-1:0]  release_slot;
    reg [VECTOR_STORE_SLOTS-1:0] slot_used;
    reg [LINE_WIDTH-1:0]    slot_line [0:VECTOR_STORE_SLOTS-1];
    integer free_scan_idx;
    always @* begin
        write_slot = {VECTOR_SLOT_IDX_WIDTH{1'b0}};
        for (free_scan_idx = VECTOR_STORE_SLOTS - 1; free_scan_idx >= 0; free_scan_idx = free_scan_idx - 1)
            if (!slot_used[free_scan_idx]) write_slot = free_scan_idx[VECTOR_SLOT_IDX_WIDTH-1:0];
    end
    reg  [VECTOR_STORE_SLOTS-1:0] slot_used_next;
    reg                           slot_available_q;
    always @* begin
        slot_used_next = slot_used;
        if (release_valid) slot_used_next[release_slot] = 1'b0;
        if (write_valid)   slot_used_next[write_slot]   = 1'b1;
    end
    always @(posedge clk) begin
        if (rst) begin
            slot_used        <= {VECTOR_STORE_SLOTS{1'b0}};
            slot_available_q <= 1'b1;
        end else begin
            slot_used        <= slot_used_next;
            slot_available_q <= ~&slot_used_next;
        end
    end
    assign slot_available = slot_available_q;
    always @(posedge clk) begin
        if (write_valid) slot_line[write_slot] <= write_line_data;
    end
    genvar flat_slot_idx;
    generate
        for (flat_slot_idx = 0; flat_slot_idx < VECTOR_STORE_SLOTS; flat_slot_idx = flat_slot_idx + 1) begin : g_slot_flat
            assign slot_line_flat[flat_slot_idx*LINE_WIDTH +: LINE_WIDTH] = slot_line[flat_slot_idx];
        end
    endgenerate
endmodule
`default_nettype wire
`endif
