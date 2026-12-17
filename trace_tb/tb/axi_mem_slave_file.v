// ============================================================================
// axi_mem_slave_file.v - AXI4 slave main memory for the trace testbench, loaded from a MEM text file
// ============================================================================
// IN SIMPLE WORDS
//   This plays the main memory (DRAM) behind the cache. Picture a big shelf of
//   64-byte boxes (memory lines), each with its address written on it. At the
//   start the shelf is filled from the MEM file (one box per text line). Then:
//     - the cache asks for a line (AXI read): the memory waits READ LATENCY
//       cycles and hands the line back in beats of 16 bytes;
//     - the cache writes a dirty line back (AXI write): the memory puts the new
//       bytes in the box (only the bytes whose strobe is 1) and says "done" (B);
//     - a non-cacheable (NC) access is one beat of the same memory; an NC store
//       to the UART address is ALSO written as a character to uart_out.txt.
//   A box that the MEM file did not give and no write has made yet reads as
//   zeros (like Spike, whose memory starts at zero). Such a read is counted and
//   the first ones are printed as warnings ("unknown line"); it is not an error
//   unless the testbench is run with +STRICT_MEM.
//
// STAGE / CYCLE   : testbench model, not a cache stage. AR taken in cycle t ->
//                   first R beat shown from cycle t + read latency (>= 1), then
//                   one beat per cycle while RREADY. AW taken -> WREADY from the
//                   next cycle -> B shown write latency (>= 1) cycles after the
//                   last W beat.
// INSTANTIATED BY : tb_trace_axi (instance u_axi_memory), 1 copy.
// SIMULATION ONLY : file I/O, $display, behavioural memory. Never synthesised.
//
// MEMORY TABLE (sparse, no associative array: plain Verilog that Icarus,
//   Vivado xsim and Verilator all accept)
//   MEM_LINES slots (a power of two). Slot = hash of the line number (line
//   address / 64), linear probing on a collision; each slot keeps its line
//   number (tag), a used flag and the 512-bit data. A write to a line not in
//   the table takes a new slot. A full table stops the run with an error
//   (raise MEM_LINES). Lookup time grows only when the table is nearly full.
//
// AXI RULES KEPT
//   - every output is a register (no combinational path from an input);
//   - RVALID / BVALID and their payload stay until RREADY / BREADY;
//   - reads are answered in AR order (legal for any ids), up to
//     READ_QUEUE_DEPTH bursts accepted ahead;
//   - writes are taken ONE AT A TIME: AW, then its W beats, then B; the next
//     AW is taken after that B. W offered before its AW is simply not taken
//     yet (WREADY = 0 until the AW is taken), which is legal;
//   - INCR bursts; beat n of a burst is at align(addr, size) + n * 2**size; the
//     data lanes are those of the 16-byte block holding that address (narrow
//     NC beats: the byte lanes of the address, as the bridge expects).
//   Watch-dogs (counted in protocol_error_count, printed): burst type not
//   INCR, size wider than the bus and WLAST not on the last beat.
//
// PARAMETERS (name, default, unit, meaning)
//   ADDR_WIDTH            64     bits    AXI address
//   DATA_WIDTH            128    bits    AXI data (16 bytes per beat)
//   READ_ID_WIDTH         6      bits    ARID / RID
//   WRITE_ID_WIDTH        9      bits    AWID / BID
//   LINE_BYTES            64     bytes   memory line (= cache line)
//   MEM_LINES             65536  lines   slots of the memory table (4 MiB)
//   READ_QUEUE_DEPTH      64     bursts  AR accepted ahead of their R beats
//   READ_LATENCY_DEFAULT  1      cycles  AR taken -> first R beat (+MEM_READ_LATENCY=)
//   WRITE_LATENCY_DEFAULT 1      cycles  last W beat -> B (+MEM_WRITE_LATENCY=)
//   UART_ADDR_DEFAULT     64'h10001000   byte address printed as UART (+UART_ADDR=)
//
// PLUSARGS (run time): +MEM_FILE=<name> (default mem.txt), +MEM_READ_LATENCY=<n>,
//   +MEM_WRITE_LATENCY=<n>, +UART_ADDR=<hex>, +UART_FILE=<name> (uart_out.txt),
//   +MEM_WARN_LIMIT=<n> (unknown-line warnings printed, default 10)
//
// PORTS (direction, width at the defaults, meaning)
//   clk, rst               in   1      clock; synchronous reset, active high
//                                      (the MEM file is read during reset)
//   s_axi_ar* / s_axi_r*   AXI4 read address / data (id 6, data 128)
//   s_axi_aw* / s_axi_w* / s_axi_b*   AXI4 write address / data / response
//                                      (id 9; no WID in AXI4)
//   summary_request        in   1      high for one cycle: print the summary
//   load_done              out  1      the MEM file has been read
//   unknown_read_count     out  32     read bursts that touched a line not in
//                                      the MEM file and never written
//   protocol_error_count   out  32     watch-dog hits (see AXI RULES KEPT)
//   file_error_count       out  32     malformed MEM lines / missing file
//
// WORKED EXAMPLE (defaults, read latency 1): MEM file line
//   "80001000 <128 digits ending in ...0000002a>" -> byte 0x80001000 = 0x2a.
//   t   : AR id 3, addr 0x80001000, len 3, size 4 taken
//   t+1 : R id 3 beat 0 = bytes 0x80001000..0f (byte 0x80001000 in bits 7:0)
//   t+4 : R beat 3, RLAST (if RREADY was 1 every cycle)
//   A write-back of the same line (AW len 3, 4 W beats, strobes all ones)
//   replaces the 64 bytes; B one cycle after the 4th beat; a later read gets
//   the new bytes.
//
// ASSUMPTIONS (V-9.2): one beat never crosses a line (checked); bursts are
//   INCR (checked); a beat is one 16-byte block, so it never
//   crosses a line; the MEM file fits in MEM_LINES slots (checked: fatal).
// CODING NOTE: a behavioural model: one clocked block keeps the table and the
//   queues with blocking assignments (only this block touches them); every
//   signal the DUT sees is a register written with non-blocking assignments.
// ============================================================================
`ifndef AXI_MEM_SLAVE_FILE_V
`define AXI_MEM_SLAVE_FILE_V
`default_nettype none

module axi_mem_slave_file #(
    // ---- parameters first, each with its default value (V-7.10) ----
    parameter ADDR_WIDTH            = 64,           // default 64: AXI address bits
    parameter DATA_WIDTH            = 128,          // default 128: AXI data bits
    parameter READ_ID_WIDTH         = 6,            // default 6: ARID / RID bits
    parameter WRITE_ID_WIDTH        = 9,            // default 9: AWID / BID bits
    parameter LINE_BYTES            = 64,           // default 64: bytes per memory line
    parameter MEM_LINES             = 65536,        // default 65536: table slots (power of two)
    parameter READ_QUEUE_DEPTH      = 64,           // default 64: AR bursts accepted ahead
    parameter READ_LATENCY_DEFAULT  = 1,            // default 1: cycles AR -> first R beat
    parameter WRITE_LATENCY_DEFAULT = 1,            // default 1: cycles last W -> B
    parameter [63:0] UART_ADDR_DEFAULT = 64'h0000_0000_1000_1000 // default 0x10001000: UART byte
) (
    // ---- clock and reset ----
    input  wire                      clk,                  // clock, rising edge
    input  wire                      rst,                  // synchronous reset, high
    // ---- read address (AR) ----
    input  wire [READ_ID_WIDTH-1:0]  s_axi_arid,           // READ_ID_WIDTH = 6 bits
    input  wire [ADDR_WIDTH-1:0]     s_axi_araddr,         // ADDR_WIDTH = 64 bits
    input  wire [7:0]                s_axi_arlen,          // AXI4 AxLEN: beats - 1
    input  wire [2:0]                s_axi_arsize,         // AXI4 AxSIZE: log2 bytes
    input  wire [1:0]                s_axi_arburst,        // AXI4 AxBURST (1 = INCR)
    input  wire                      s_axi_arvalid,        // high: AR offered
    output reg                       s_axi_arready,        // high: AR taken (register)
    // ---- read data (R) ----
    output reg  [READ_ID_WIDTH-1:0]  s_axi_rid,            // 6 bits: id of the burst
    output reg  [DATA_WIDTH-1:0]     s_axi_rdata,          // DATA_WIDTH = 128 bits
    output reg  [1:0]                s_axi_rresp,          // always 0 (OKAY)
    output reg                       s_axi_rlast,          // high: last beat
    output reg                       s_axi_rvalid,         // high: R beat shown
    input  wire                      s_axi_rready,         // high: master takes it
    // ---- write address (AW) ----
    input  wire [WRITE_ID_WIDTH-1:0] s_axi_awid,           // WRITE_ID_WIDTH = 9 bits
    input  wire [ADDR_WIDTH-1:0]     s_axi_awaddr,         // 64 bits
    input  wire [7:0]                s_axi_awlen,          // AXI4 AxLEN
    input  wire [2:0]                s_axi_awsize,         // AXI4 AxSIZE
    input  wire [1:0]                s_axi_awburst,        // AXI4 AxBURST
    input  wire                      s_axi_awvalid,        // high: AW offered
    output reg                       s_axi_awready,        // high: AW taken (register)
    // ---- write data (W) ----
    input  wire [DATA_WIDTH-1:0]     s_axi_wdata,          // 128 bits
    input  wire [DATA_WIDTH/8-1:0]   s_axi_wstrb,          // DATA_WIDTH/8 = 16 bits
    input  wire                      s_axi_wlast,          // high: last beat
    input  wire                      s_axi_wvalid,         // high: W beat offered
    output reg                       s_axi_wready,         // high: W taken (register)
    // ---- write response (B) ----
    output reg  [WRITE_ID_WIDTH-1:0] s_axi_bid,            // 9 bits: AW id
    output reg  [1:0]                s_axi_bresp,          // always 0 (OKAY)
    output reg                       s_axi_bvalid,         // high: B shown
    input  wire                      s_axi_bready,         // high: master takes it
    // ---- testbench side ----
    input  wire                      summary_request,      // high: print the summary
    output reg                       load_done,            // high: MEM file read
    output reg  [31:0]               unknown_read_count,   // read bursts of unknown lines
    output reg  [31:0]               protocol_error_count, // watch-dog hits
    output reg  [31:0]               file_error_count      // MEM file problems
);
    // ---- local constants (value at the default) ----
    localparam STROBE_BYTES     = DATA_WIDTH / 8;                 // 16 bytes per beat
    localparam STROBE_BITS      = $clog2(STROBE_BYTES);           // 4: AxSIZE of a full beat
    localparam LINE_BITS        = LINE_BYTES * 8;                 // 512 bits per line
    localparam OFFSET_BITS      = $clog2(LINE_BYTES);             // 6: byte offset in a line
    localparam LINE_NUMBER_WIDTH = ADDR_WIDTH - OFFSET_BITS;      // 58: line number bits
    localparam SLOT_WIDTH       = $clog2(MEM_LINES);              // 16: slot index bits
    localparam QUEUE_PTR_WIDTH  = $clog2(READ_QUEUE_DEPTH);       // 6: read queue pointer
    localparam [2:0] FULL_BEAT_SIZE = STROBE_BITS;                // 4: AxSIZE of 16 bytes, 3 bits
    localparam MAX_WARNINGS     = 10;                             // default warning prints
    localparam [1:0] BURST_INCR = 2'b01;                          // AXI4 INCR burst
    localparam [1:0] RESP_OKAY  = 2'b00;                          // AXI4 OKAY response
    localparam [1:0] WRITE_IDLE      = 2'd0;                      // waiting for an AW
    localparam [1:0] WRITE_DATA      = 2'd1;                      // taking W beats
    localparam [1:0] WRITE_RESP_WAIT = 2'd2;                      // write latency running
    localparam [1:0] WRITE_RESP      = 2'd3;                      // B shown until BREADY
    localparam CHAR_NEWLINE     = 10;                             // '\n'
    localparam CHAR_RETURN      = 13;                             // '\r'
    localparam CHAR_SPACE       = 32;                             // ' '
    localparam CHAR_TAB         = 9;                              // '\t'
    localparam CHAR_HASH        = 35;                             // '#'
    localparam END_OF_FILE      = -1;                             // $fgetc at the end

    // ---- the memory table: MEM_LINES slots ----
    reg [LINE_BITS-1:0]         line_data [0:MEM_LINES-1];        // 65536 x 512 bits: data
    reg [LINE_NUMBER_WIDTH-1:0] line_tag  [0:MEM_LINES-1];        // 65536 x 58 bits: line number
    reg                         line_used [0:MEM_LINES-1];        // 65536 x 1: slot holds a line
    reg                         line_from_file [0:MEM_LINES-1];   // 1: line given by the MEM file
    integer                     lines_used;                       // slots in use
    integer                     lines_from_file;                  // lines read from the MEM file
    integer                     lines_made_by_write;              // lines first made by a write

    // ---- the read queue (AR bursts in order) ----
    reg [READ_ID_WIDTH-1:0]     queue_id    [0:READ_QUEUE_DEPTH-1]; // 64 x 6 bits: ARID
    reg [ADDR_WIDTH-1:0]        queue_addr  [0:READ_QUEUE_DEPTH-1]; // 64 x 64 bits: ARADDR
    reg [7:0]                   queue_len   [0:READ_QUEUE_DEPTH-1]; // 64 x 8 bits: ARLEN
    reg [2:0]                   queue_size  [0:READ_QUEUE_DEPTH-1]; // 64 x 3 bits: ARSIZE
    reg [63:0]                  queue_ready_cycle [0:READ_QUEUE_DEPTH-1]; // first beat allowed
    reg [QUEUE_PTR_WIDTH-1:0]   queue_head;                       // 6 bits: oldest burst
    reg [QUEUE_PTR_WIDTH-1:0]   queue_tail;                       // 6 bits: next free entry
    integer                     queue_count;                      // bursts in the queue
    integer                     read_beat_index;                  // beat of the head burst
    reg                         read_burst_unknown;               // head burst hit an unknown line

    // ---- the write in progress (one at a time) ----
    reg [1:0]                   write_state;                      // WRITE_IDLE .. WRITE_RESP
    reg [WRITE_ID_WIDTH-1:0]    write_id;                         // 9 bits: AWID
    reg [ADDR_WIDTH-1:0]        write_addr;                       // 64 bits: AWADDR
    reg [7:0]                   write_len;                        // AWLEN
    reg [2:0]                   write_size;                       // AWSIZE
    integer                     write_beat_index;                 // next W beat number
    reg [63:0]                  write_resp_cycle;                 // B allowed from this cycle

    // ---- run-time settings (plusargs) ----
    reg [8*256-1:0]             mem_file_name;                    // +MEM_FILE (256 characters)
    reg [8*256-1:0]             uart_file_name;                   // +UART_FILE
    integer                     read_latency;                     // +MEM_READ_LATENCY, >= 1
    integer                     write_latency;                    // +MEM_WRITE_LATENCY, >= 1
    reg [63:0]                  uart_addr;                        // +UART_ADDR
    integer                     warning_limit;                    // +MEM_WARN_LIMIT

    // ---- counters for the summary ----
    reg [63:0]                  cycle_count;                      // cycles after reset
    integer                     read_bursts;                      // AR taken
    integer                     read_line_bursts;                 // AR with len > 0
    integer                     read_beats;                       // R beats sent
    reg [63:0]                  read_bytes;                       // bytes of the R beats (2**size)
    integer                     write_bursts;                     // AW taken
    integer                     write_line_bursts;                // AW with len > 0
    integer                     write_beats;                      // W beats taken
    reg [63:0]                  write_bytes;                      // bytes with strobe 1
    integer                     uart_chars;                       // characters to the UART file
    integer                     uart_fd;                          // UART output file

    // ---- work variables of the clocked block (blocking, this block only) ----
    integer                     mem_fd;                           // MEM file handle
    integer                     char_code;                        // character from $fgetc
    reg [ADDR_WIDTH-1:0]        file_addr;                        // address field of a MEM line
    reg [LINE_BITS-1:0]         file_data;                        // data field of a MEM line
    integer                     file_line_number;                 // text line of the MEM file
    integer                     addr_digits;                      // hex digits of the address field read
    integer                     data_digits;                      // hex digits of the data field read
    integer                     slot_index;                       // slot found / made, -1 none
    integer                     probe_slot;                       // slot being probed
    integer                     probe_count;                      // probes so far
    reg                         probe_done;                       // search finished
    reg [LINE_NUMBER_WIDTH-1:0] wanted_line;                      // line number searched
    reg [LINE_BITS-1:0]         line_buffer;                      // one line being read / changed
    reg [ADDR_WIDTH-1:0]        beat_addr;                        // byte address of a beat
    integer                     block_offset;                     // byte offset of the beat block
    integer                     lane_idx;                         // byte lane of a beat
    integer                     slot_clear_idx;                   // slot being cleared
    reg                         beat_loaded;                      // an R beat was put out
    reg                         head_last_beat;                   // the beat put out is the last
    integer                     unknown_lines_reported;           // warnings printed
    integer                     protocol_errors;                  // watch-dog hits (blocking count)
    integer                     unknown_reads;                    // unknown-line read bursts
    integer                     file_errors;                      // MEM file problems

    // ======================================================================
    // run-time settings from plusargs (read once at time 0)
    // ======================================================================
    initial begin : plusarg_proc
        if (!$value$plusargs("MEM_FILE=%s", mem_file_name)) mem_file_name = "mem.txt";
        if (!$value$plusargs("UART_FILE=%s", uart_file_name)) uart_file_name = "uart_out.txt";
        if (!$value$plusargs("MEM_READ_LATENCY=%d", read_latency)) read_latency = READ_LATENCY_DEFAULT;
        if (!$value$plusargs("MEM_WRITE_LATENCY=%d", write_latency)) write_latency = WRITE_LATENCY_DEFAULT;
        if (!$value$plusargs("UART_ADDR=%h", uart_addr)) uart_addr = UART_ADDR_DEFAULT;
        if (!$value$plusargs("MEM_WARN_LIMIT=%d", warning_limit)) warning_limit = MAX_WARNINGS;
        if (read_latency < 1) read_latency = 1;                   // 0 would need a comb. path
        if (write_latency < 1) write_latency = 1;
    end // initial plusarg_proc

    // ======================================================================
    // hash of a line number -> first slot to probe (XOR of 16-bit pieces)
    // ======================================================================
    function [SLOT_WIDTH-1:0] line_hash;
        input [LINE_NUMBER_WIDTH-1:0] line_number;                // 58 bits
        reg   [LINE_NUMBER_WIDTH-1:0] folded;                     // 58 bits being folded
        integer                       fold_idx;                   // piece number
        begin
            folded    = line_number;
            line_hash = {SLOT_WIDTH{1'b0}};
            for (fold_idx = 0; fold_idx * SLOT_WIDTH < LINE_NUMBER_WIDTH; fold_idx = fold_idx + 1) begin
                line_hash = line_hash ^ folded[SLOT_WIDTH-1:0];
                folded    = folded >> SLOT_WIDTH;
            end // for (fold_idx)
        end
    endfunction

    // ======================================================================
    // find the slot of the line holding byte_address; make it (zeros) when
    // make_new = 1 and it is not there. slot_index = -1: not there.
    // ======================================================================
    task find_line;
        input [ADDR_WIDTH-1:0] byte_address;                      // any byte of the line
        input                  make_new;                          // 1 = make a missing line
        begin
            wanted_line = byte_address[ADDR_WIDTH-1:OFFSET_BITS];
            probe_slot  = line_hash(wanted_line);
            probe_count = 0;
            probe_done  = 1'b0;
            slot_index  = -1;
            while (!probe_done) begin
                if (!line_used[probe_slot]) begin
                    if (make_new) begin                           // free slot: the line goes here
                        line_used[probe_slot]      = 1'b1;
                        line_tag[probe_slot]       = wanted_line;
                        line_data[probe_slot]      = {LINE_BITS{1'b0}};
                        line_from_file[probe_slot] = 1'b0;
                        lines_used                 = lines_used + 1;
                        slot_index                 = probe_slot;
                    end // if (make_new)
                    probe_done = 1'b1;
                end else if (line_tag[probe_slot] == wanted_line) begin
                    slot_index = probe_slot;
                    probe_done = 1'b1;
                end else begin                                    // taken by another line: next
                    probe_slot  = (probe_slot + 1) % MEM_LINES;
                    probe_count = probe_count + 1;
                    if (probe_count >= MEM_LINES) begin
                        probe_done = 1'b1;
                        if (make_new) begin
                            $display("TEST FAILED: AXI memory table full (MEM_LINES = %0d lines); compile with a larger MEM_LINES",
                                     MEM_LINES);
                            $finish;
                        end // if (make_new)
                    end // if (probe_count)
                end
            end // while (!probe_done)
        end
    endtask

    // ======================================================================
    // hex digit of a character: 0..15, or -1 when the character is not a hex digit (MEM file parser)
    // ======================================================================
    function integer hex_value;
        input integer character;                                  // character code from $fgetc
        begin
            if (character >= 48 && character <= 57)       hex_value = character - 48;        // '0'..'9'
            else if (character >= 97 && character <= 102) hex_value = character - 97 + 10;   // 'a'..'f'
            else if (character >= 65 && character <= 70)  hex_value = character - 65 + 10;   // 'A'..'F'
            else                                          hex_value = -1;
        end
    endfunction

    // the same as 4 bits (only called for a hex digit)
    function [3:0] hex_nibble;
        input integer character;                                  // character code from $fgetc
        integer       value;                                      // 0..15
        begin
            value      = hex_value(character);
            hex_nibble = value[3:0];
        end
    endfunction

    // ======================================================================
    // skip the rest of the current text line of a file
    // ======================================================================
    task skip_to_line_end;
        input integer file_handle;                                // file being read
        begin
            char_code = $fgetc(file_handle);
            while (char_code != CHAR_NEWLINE && char_code != END_OF_FILE) begin
                char_code = $fgetc(file_handle);
            end // while
        end
    endtask

    // ======================================================================
    // read the MEM file into the table (called once, during reset)
    // ======================================================================
    task load_mem_file;
        reg read_done;                                            // end of file reached
        begin
            for (slot_clear_idx = 0; slot_clear_idx < MEM_LINES; slot_clear_idx = slot_clear_idx + 1) begin
                line_used[slot_clear_idx]      = 1'b0;
                line_from_file[slot_clear_idx] = 1'b0;
            end // for (slot_clear_idx)
            lines_used       = 0;
            lines_from_file  = 0;
            file_errors      = 0;
            file_line_number = 0;
            mem_fd = $fopen(mem_file_name, "r");
            if (mem_fd == 0) begin
                $display("ERROR MEM FILE: cannot open '%0s' (+MEM_FILE=<name>)", mem_file_name);
                file_errors = file_errors + 1;
            end else begin
                read_done = 1'b0;
                while (!read_done) begin
                    char_code = $fgetc(mem_fd);
                    if (char_code == END_OF_FILE) begin
                        read_done = 1'b1;
                    end else if (char_code == CHAR_NEWLINE) begin
                        file_line_number = file_line_number + 1;
                    end else if (char_code == CHAR_SPACE || char_code == CHAR_TAB || char_code == CHAR_RETURN) begin
                        // white space between lines: nothing to do
                    end else if (char_code == CHAR_HASH) begin    // comment line
                        skip_to_line_end(mem_fd);
                        file_line_number = file_line_number + 1;
                    end else begin                                // "<addr> <data>"
                        // Parsed one character at a time with $fgetc only (2026-12-17). The earlier $ungetc +
                        // $fscanf("%h %h") into the 512-bit file_data worked in Icarus but is not portable: Vivado
                        // xsim can lose the pushed-back character or cut a 128-digit %h field. char_code holds the
                        // first address digit here.
                        file_addr   = {ADDR_WIDTH{1'b0}};
                        file_data   = {LINE_BITS{1'b0}};
                        addr_digits = 0;
                        data_digits = 0;
                        while (hex_value(char_code) >= 0) begin  // address digits
                            file_addr   = {file_addr[ADDR_WIDTH-5:0], hex_nibble(char_code)};
                            addr_digits = addr_digits + 1;
                            char_code   = $fgetc(mem_fd);
                        end // while (address)
                        while (char_code == CHAR_SPACE || char_code == CHAR_TAB) begin
                            char_code = $fgetc(mem_fd);
                        end // while (blanks)
                        while (hex_value(char_code) >= 0) begin  // data digits, most significant first
                            file_data   = {file_data[LINE_BITS-5:0], hex_nibble(char_code)};
                            data_digits = data_digits + 1;
                            char_code   = $fgetc(mem_fd);
                        end // while (data)
                        file_line_number = file_line_number + 1;
                        if (addr_digits == 0 || data_digits == 0 || addr_digits > ADDR_WIDTH/4 || data_digits > LINE_BITS/4) begin
                            $display("ERROR MEM FILE: %0s line %0d is not '<address hex> <data hex>' (%0d address digits, %0d data digits, at most %0d / %0d)",
                                     mem_file_name, file_line_number, addr_digits, data_digits, ADDR_WIDTH/4, LINE_BITS/4);
                            file_errors = file_errors + 1;
                        end else begin
                            if (file_addr[OFFSET_BITS-1:0] != {OFFSET_BITS{1'b0}})
                                $display("WARNING MEM FILE: %0s line %0d address 0x%0h not line aligned (used as its line)",
                                         mem_file_name, file_line_number, file_addr);
                            find_line(file_addr, 1'b1);
                            line_data[slot_index] = file_data;
                            if (!line_from_file[slot_index]) lines_from_file = lines_from_file + 1;
                            line_from_file[slot_index] = 1'b1;
                        end
                        // rest of the line (CR, trailing comment); the newline itself ends it
                        if (char_code == END_OF_FILE)        read_done = 1'b1;
                        else if (char_code != CHAR_NEWLINE)  skip_to_line_end(mem_fd);
                    end
                end // while (!read_done)
                $fclose(mem_fd);
                $display("AXI memory: %0d lines read from %0s (%0d slots, read latency %0d, write latency %0d)",
                         lines_from_file, mem_file_name, MEM_LINES, read_latency, write_latency);
            end
        end
    endtask

    // ======================================================================
    // the summary (on summary_request)
    // ======================================================================
    task print_summary;
        begin
            $display("AXI memory summary:");
            $display("  reads : %0d bursts (%0d line bursts, %0d single beats), %0d beats, %0d bytes",
                     read_bursts, read_line_bursts, read_bursts - read_line_bursts, read_beats, read_bytes);
            $display("  writes: %0d bursts (%0d line bursts, %0d single beats), %0d beats, %0d bytes with strobe",
                     write_bursts, write_line_bursts, write_bursts - write_line_bursts, write_beats, write_bytes);
            $display("  lines : %0d from the MEM file, %0d made by writes, %0d slots used of %0d",
                     lines_from_file, lines_made_by_write, lines_used, MEM_LINES);
            $display("  unknown-line read bursts (answered with zeros): %0d", unknown_reads);
            $display("  UART characters written to %0s: %0d", uart_file_name, uart_chars);
            $display("  protocol watch-dog hits: %0d, MEM file errors: %0d", protocol_errors, file_errors);
        end
    endtask

    // ======================================================================
    // the clocked model: load, AR queue, R beats, AW / W / B
    // ======================================================================
    always @(posedge clk) begin : memory_proc
        if (rst) begin
            if (!load_done) begin                                 // first reset cycle only
                load_mem_file;
                lines_made_by_write    = 0;
                unknown_lines_reported = 0;
                uart_fd = $fopen(uart_file_name, "w");
                load_done <= 1'b1;
            end // if (!load_done)
            queue_head         = {QUEUE_PTR_WIDTH{1'b0}};
            queue_tail         = {QUEUE_PTR_WIDTH{1'b0}};
            queue_count        = 0;
            read_beat_index    = 0;
            read_burst_unknown = 1'b0;
            write_state        = WRITE_IDLE;
            write_beat_index   = 0;
            cycle_count        = 64'd0;
            read_bursts = 0; read_line_bursts = 0; read_beats = 0; read_bytes = 64'd0;
            write_bursts = 0; write_line_bursts = 0; write_beats = 0; write_bytes = 64'd0;
            uart_chars = 0;
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rlast   <= 1'b0;
            s_axi_rid     <= {READ_ID_WIDTH{1'b0}};
            s_axi_rdata   <= {DATA_WIDTH{1'b0}};
            s_axi_rresp   <= RESP_OKAY;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bid     <= {WRITE_ID_WIDTH{1'b0}};
            s_axi_bresp   <= RESP_OKAY;
            unknown_reads   = 0;
            protocol_errors = 0;
        end else begin
            cycle_count = cycle_count + 64'd1;

            // ---- R: the beat shown is taken, or the next beat is put out ----
            beat_loaded = 1'b0;
            if (!s_axi_rvalid || s_axi_rready) begin             // R register free this edge
                if (queue_count > 0 && cycle_count >= queue_ready_cycle[queue_head]) begin
                    // beat address: first beat = ARADDR, then aligned + n * 2**size
                    if (read_beat_index == 0)
                        beat_addr = queue_addr[queue_head];
                    else
                        beat_addr = ((queue_addr[queue_head] >> queue_size[queue_head]) << queue_size[queue_head])
                                    + (read_beat_index << queue_size[queue_head]);
                    find_line(beat_addr, 1'b0);
                    block_offset = beat_addr[OFFSET_BITS-1:0] & ~(STROBE_BYTES - 1);
                    if (slot_index < 0) begin
                        line_buffer = {LINE_BITS{1'b0}};
                        if (!read_burst_unknown) begin            // count once per burst
                            unknown_reads = unknown_reads + 1;
                            if (unknown_lines_reported < warning_limit) begin
                                $display("WARNING AXI MEMORY: read of line 0x%0h (not in the MEM file, never written) at cycle %0d: zeros returned",
                                         {beat_addr[ADDR_WIDTH-1:OFFSET_BITS], {OFFSET_BITS{1'b0}}}, cycle_count);
                                unknown_lines_reported = unknown_lines_reported + 1;
                            end // if (unknown_lines_reported)
                        end // if (!read_burst_unknown)
                        read_burst_unknown = 1'b1;
                    end else begin
                        line_buffer = line_data[slot_index];
                    end
                    head_last_beat = (read_beat_index == queue_len[queue_head]);
                    s_axi_rvalid <= 1'b1;
                    s_axi_rid    <= queue_id[queue_head];
                    s_axi_rdata  <= line_buffer[block_offset*8 +: DATA_WIDTH];
                    s_axi_rresp  <= RESP_OKAY;
                    s_axi_rlast  <= head_last_beat;
                    read_beats   = read_beats + 1;
                    read_bytes   = read_bytes + (64'd1 << queue_size[queue_head]);
                    beat_loaded  = 1'b1;
                    if (head_last_beat) begin                     // burst done: pop it
                        queue_head         = queue_head + 1'b1;
                        queue_count        = queue_count - 1;
                        read_beat_index    = 0;
                        read_burst_unknown = 1'b0;
                    end else begin
                        read_beat_index = read_beat_index + 1;
                    end
                end // if (queue_count > 0 ...)
                if (!beat_loaded) s_axi_rvalid <= 1'b0;           // shown beat taken, none next
            end // if (R register free)

            // ---- AR: take a burst into the queue (ARREADY was shown) ----
            if (s_axi_arvalid && s_axi_arready) begin
                if (s_axi_arburst != BURST_INCR) begin
                    $display("ERROR AXI PROTOCOL: AR id %0d addr 0x%0h burst type %0d (only INCR expected)",
                             s_axi_arid, s_axi_araddr, s_axi_arburst);
                    protocol_errors = protocol_errors + 1;
                end // if (arburst)
                if (s_axi_arsize > STROBE_BITS) begin
                    $display("ERROR AXI PROTOCOL: AR id %0d addr 0x%0h size %0d wider than the bus", s_axi_arid, s_axi_araddr, s_axi_arsize);
                    protocol_errors = protocol_errors + 1;
                end // if (arsize)
                queue_id[queue_tail]          = s_axi_arid;
                queue_addr[queue_tail]        = s_axi_araddr;
                queue_len[queue_tail]         = s_axi_arlen;
                queue_size[queue_tail]        = (s_axi_arsize > STROBE_BITS) ? FULL_BEAT_SIZE : s_axi_arsize;
                queue_ready_cycle[queue_tail] = cycle_count + read_latency;
                queue_tail                    = queue_tail + 1'b1;
                queue_count                   = queue_count + 1;
                read_bursts = read_bursts + 1;
                if (s_axi_arlen != 8'd0) read_line_bursts = read_line_bursts + 1;
            end // if (AR handshake)

            // ---- write: AW, then W beats, then B (one write at a time) ----
            case (write_state)
                WRITE_IDLE: begin
                    if (s_axi_awvalid && s_axi_awready) begin
                        if (s_axi_awburst != BURST_INCR) begin
                            $display("ERROR AXI PROTOCOL: AW id %0d addr 0x%0h burst type %0d (only INCR expected)",
                                     s_axi_awid, s_axi_awaddr, s_axi_awburst);
                            protocol_errors = protocol_errors + 1;
                        end // if (awburst)
                        if (s_axi_awsize > STROBE_BITS) begin
                            $display("ERROR AXI PROTOCOL: AW id %0d addr 0x%0h size %0d wider than the bus",
                                     s_axi_awid, s_axi_awaddr, s_axi_awsize);
                            protocol_errors = protocol_errors + 1;
                        end // if (awsize)
                        write_id         = s_axi_awid;
                        write_addr       = s_axi_awaddr;
                        write_len        = s_axi_awlen;
                        write_size       = (s_axi_awsize > STROBE_BITS) ? FULL_BEAT_SIZE : s_axi_awsize;
                        write_beat_index = 0;
                        write_state      = WRITE_DATA;
                        write_bursts     = write_bursts + 1;
                        if (s_axi_awlen != 8'd0) write_line_bursts = write_line_bursts + 1;
                    end // if (AW handshake)
                end
                WRITE_DATA: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        if (write_beat_index == 0)
                            beat_addr = write_addr;
                        else
                            beat_addr = ((write_addr >> write_size) << write_size) + (write_beat_index << write_size);
                        block_offset = beat_addr[OFFSET_BITS-1:0] & ~(STROBE_BYTES - 1);
                        if (s_axi_wstrb != {STROBE_BYTES{1'b0}}) begin
                            find_line(beat_addr, 1'b0);
                            if (slot_index < 0) begin             // new line made by this write
                                find_line(beat_addr, 1'b1);
                                lines_made_by_write = lines_made_by_write + 1;
                            end // if (slot_index < 0)
                            line_buffer = line_data[slot_index];
                            for (lane_idx = 0; lane_idx < STROBE_BYTES; lane_idx = lane_idx + 1) begin
                                if (s_axi_wstrb[lane_idx]) begin
                                    line_buffer[(block_offset + lane_idx)*8 +: 8] = s_axi_wdata[lane_idx*8 +: 8];
                                    write_bytes = write_bytes + 64'd1;
                                end // if (wstrb)
                            end // for (lane_idx)
                            line_data[slot_index] = line_buffer;
                            // UART: the strobed byte at the UART address becomes a character
                            if ((beat_addr >> STROBE_BITS) == (uart_addr >> STROBE_BITS)
                                && s_axi_wstrb[uart_addr[STROBE_BITS-1:0]]) begin
                                if (uart_fd != 0)
                                    $fwrite(uart_fd, "%c", s_axi_wdata[uart_addr[STROBE_BITS-1:0]*8 +: 8]);
                                uart_chars = uart_chars + 1;
                            end // if (UART byte)
                        end // if (any strobe)
                        write_beats = write_beats + 1;
                        if (s_axi_wlast != (write_beat_index == write_len)) begin
                            $display("ERROR AXI PROTOCOL: write id %0d addr 0x%0h beat %0d of len %0d has WLAST %0d",
                                     write_id, write_addr, write_beat_index, write_len, s_axi_wlast);
                            protocol_errors = protocol_errors + 1;
                        end // if (wlast check)
                        if (s_axi_wlast || write_beat_index == write_len) begin
                            write_state      = WRITE_RESP_WAIT;
                            write_resp_cycle = cycle_count + write_latency;
                        end else begin
                            write_beat_index = write_beat_index + 1;
                        end
                    end // if (W handshake)
                end
                WRITE_RESP_WAIT: begin
                    if (cycle_count >= write_resp_cycle) begin
                        s_axi_bvalid <= 1'b1;
                        s_axi_bid    <= write_id;
                        s_axi_bresp  <= RESP_OKAY;
                        write_state  = WRITE_RESP;
                    end // if (latency over)
                end
                default: begin                                    // WRITE_RESP
                    if (s_axi_bvalid && s_axi_bready) begin
                        s_axi_bvalid <= 1'b0;
                        write_state  = WRITE_IDLE;
                    end // if (B handshake)
                end
            endcase

            // ---- ready registers for the next cycle (from the new state) ----
            s_axi_arready <= (queue_count < READ_QUEUE_DEPTH);
            s_axi_awready <= (write_state == WRITE_IDLE);
            s_axi_wready  <= (write_state == WRITE_DATA);
        end // else (rst)

        // ---- counters to the testbench (one register each, written once per edge) ----
        unknown_read_count   <= unknown_reads;
        protocol_error_count <= protocol_errors;
        file_error_count     <= file_errors;

        if (summary_request) begin
            print_summary;
            if (uart_fd != 0) $fflush(uart_fd);
        end // if (summary_request)
    end // always memory_proc

    initial begin : start_values_proc                              // before the first clock edge
        load_done            <= 1'b0;                     // <=: also written by memory_proc
        file_error_count     <= 32'd0;
        unknown_read_count   <= 32'd0;
        protocol_error_count <= 32'd0;
        unknown_reads        = 0;
        protocol_errors      = 0;
        file_errors          = 0;
        uart_fd              = 0;
    end // initial start_values_proc

endmodule // axi_mem_slave_file

`default_nettype wire
`endif // AXI_MEM_SLAVE_FILE_V
