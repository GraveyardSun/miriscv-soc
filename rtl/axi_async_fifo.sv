`timescale 1ns/1ps
// Asynchronous FIFO (fully independent read/write clocks) with binary-grey
// pointer encoding, 2-stage synchronizers on the opposite-domain pointers.
// Used only for courier of the frame-write stream (AXI domain -> pixel domain).
// Standard "gray counters + 2FF" structure; ram is true dual-port read-first.
module axi_async_fifo #(
  parameter DATA_W = 28,
  parameter DEPTH   = 16,      // depth of the FIFO in words
  parameter ADDR_W  = 4        // $clog2(DEPTH)
)(
  input  wire              wr_clk,
  input  wire              wr_rst_n,
  input  wire [DATA_W-1:0] wr_data,
  input  wire              wr_en,
  output wire              full,

  input  wire              rd_clk,
  input  wire              rd_rst_n,
  output wire [DATA_W-1:0] rd_data,
  input  wire              rd_en,
  output wire              empty
);

  // Memory
  reg [DATA_W-1:0] mem [0:DEPTH-1];

  // Binary pointers (one bit wider than ADDR_W, MSbit distinguishes halves).
  reg [ADDR_W:0] wr_ptr_bin, rd_ptr_bin;
  wire[ADDR_W:0] wr_nxt = wr_ptr_bin + 1'b1;
  wire[ADDR_W:0] rd_nxt = rd_ptr_bin + 1'b1;

  // Grey versions
  reg [ADDR_W:0] wr_ptr_gray, rd_ptr_gray;
  wire[ADDR_W:0] wr_nxt_gray = (wr_nxt >> 1) ^ wr_nxt;
  wire[ADDR_W:0] rd_nxt_gray = (rd_nxt >> 1) ^ rd_nxt;

  // Synchronizers (grey, into the opposite domain)
  reg [ADDR_W:0] wr_ptr_rd_sync[1:0];   // wr grey -> rd domain
  reg [ADDR_W:0] rd_ptr_wr_sync[1:0];   // rd grey -> wr domain
  reg [ADDR_W:0] wr_ptr_rd_s;
  reg [ADDR_W:0] rd_ptr_wr_s;

  // Flags (grey pointer comparison; two MSBs compared to encode wrap)
  assign full  = ( wr_ptr_gray  == { ~rd_ptr_wr_s[ADDR_W], ~rd_ptr_wr_s[ADDR_W-1],
                                     rd_ptr_wr_s[ADDR_W-2:0] } );
  assign empty = ( rd_ptr_gray  == wr_ptr_rd_s );

  // Write domain
  always_ff @( posedge wr_clk or negedge wr_rst_n ) begin
    if ( !wr_rst_n ) begin
      wr_ptr_bin  <= 0;
      wr_ptr_gray <= 0;
    end
    else if ( wr_en && !full ) begin
      mem[wr_ptr_bin[ADDR_W-1:0]] <= wr_data;
      wr_ptr_bin  <= wr_nxt;
      wr_ptr_gray <= wr_nxt_gray;
    end
  end

  // Read domain
  always_ff @( posedge rd_clk or negedge rd_rst_n ) begin
    if ( !rd_rst_n ) begin
      rd_ptr_bin  <= 0;
      rd_ptr_gray <= 0;
    end
    else if ( rd_en && !empty ) begin
      rd_ptr_bin  <= rd_nxt;
      rd_ptr_gray <= rd_nxt_gray;
    end
  end

  // Synchronize grey pointers into the opposite domain (2FF)
  always_ff @( posedge rd_clk or negedge rd_rst_n ) begin
    if ( !rd_rst_n ) begin
      wr_ptr_rd_sync[0] <= 0;
      wr_ptr_rd_sync[1] <= 0;
      wr_ptr_rd_s      <= 0;
    end
    else begin
      wr_ptr_rd_sync[0] <= wr_ptr_gray;
      wr_ptr_rd_sync[1] <= wr_ptr_rd_sync[0];
      wr_ptr_rd_s      <= wr_ptr_rd_sync[1];
    end
  end

  always_ff @( posedge wr_clk or negedge wr_rst_n ) begin
    if ( !wr_rst_n ) begin
      rd_ptr_wr_sync[0] <= 0;
      rd_ptr_wr_sync[1] <= 0;
      rd_ptr_wr_s      <= 0;
    end
    else begin
      rd_ptr_wr_sync[0] <= rd_ptr_gray;
      rd_ptr_wr_sync[1] <= rd_ptr_wr_sync[0];
      rd_ptr_wr_s      <= rd_ptr_wr_sync[1];
    end
  end

  // Read data (read-first for the RAM, independent of rd_ptr update edge)
  assign rd_data = mem[rd_ptr_bin[ADDR_W-1:0]];

endmodule