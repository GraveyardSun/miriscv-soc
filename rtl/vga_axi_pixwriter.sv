`timescale 1ns/1ps
// Frame-writer running in the pixel/wr_clk domain (39.941 MHz).
// Drains the async FIFO (address+colour) and writes into fb_ram on the frame
// page selected by alloc_page. alloc_page is latched once when a frame begins
// and only refreshed after a completed commit, so the writer never races the
// vga_ctrl page swap mid-frame.
//
// Frame protocol:
//   - Pixel beats push {off,px}; the current in-flight frame must receive exactly
//     FRAME_WORDS (64000) pixels. A beat writing at offset >= page capacity is
//     dropped (pathological master).
//   - A COMMIT is signalled by commit_req (2FF handshake):
//       * count == FULL   -> frame_done pulse (frame_ready to vga_ctrl), swap
//         alloc_page, clear count, clear busy.
//       * count != FULL   -> partial frame: discard (clear count), do NOT swap
//         and do NOT emit frame_done, so a truncated page is never displayed.
// Exposes alloc_page/busy/count/frame_done raw to the AXI slave (synced there).
module vga_axi_pixwriter #(
  parameter FRAME_WORDS = 64000,
  parameter ADDR_W      = 16,
  parameter PIX_W       = 8
)(
  input  wire             wr_clk   ,
  input  wire             wr_rst_n ,

  // from async FIFO (read side)
  output wire             fifo_rd_en,
  input  wire [15:0]      fifo_off  ,
  input  wire [PIX_W-1:0] fifo_px   ,
  input  wire             fifo_empty,

  // commit handshake (from AXI slave)
  input  wire             commit_req,
  output wire             commit_ack,

  // display-side page feedback (from vga_ctrl, wr_clk domain; unused here since
  // we keep our own alloc_page, but kept for diagnostics symmetry)
  input  wire             vga_wr_page,

  // to fb_ram write port (wr_clk domain)
  output reg              fb_wr_en  ,
  output reg  [ADDR_W-1:0] fb_wr_addr,
  output reg  [PIX_W-1:0] fb_wr_data,

  // diagnostics/status to AXI slave (raw)
  output reg              frame_done,   // pulse: full frame committed
  output reg              busy      ,   // a frame is (partially) in progress
  output reg  [15:0]      count     ,   // pixels written to current page so far
  output reg              alloc_page    // page currently being written
);

  localparam FULL = FRAME_WORDS[15:0];

  reg [15:0] cnt;
  reg        alloc_r;
  reg        busy_l;

  // ---- commit req/ack handshake (2FF on req into wr_clk) ----
  reg req_s0, req_s1, ack_r;
  always_ff @( posedge wr_clk or negedge wr_rst_n ) begin
    if ( !wr_rst_n ) begin
      req_s0 <= 0; req_s1 <= 0; ack_r <= 0;
    end
    else begin
      req_s0 <= commit_req;
      req_s1 <= req_s0;
      ack_r  <= req_s1;   // ack pulses following the (2FF) commit
    end
  end
  assign commit_ack = ack_r;
  wire ctrl_commit = req_s1;         // commit accepted in this domain

  // always drain the FIFO (frames are contiguous; overflow is pathological)
  assign fifo_rd_en = !fifo_empty;

  always_ff @( posedge wr_clk or negedge wr_rst_n ) begin
    if ( !wr_rst_n ) begin
      cnt      <= 16'd0;
      alloc_r  <= 1'b1;   // vga_ctrl resets read_page=0 -> its free page is 1
      fb_wr_en <= 1'b0;
      fb_wr_addr <= {ADDR_W{1'b0}};
      fb_wr_data <= {PIX_W{1'b0}};
      frame_done <= 1'b0;
      busy_l     <= 1'b0;
    end
    else begin
      frame_done <= 1'b0;

      // ---- frame write beats ----
      if ( fifo_rd_en ) begin
        if ( cnt < FULL ) begin
          fb_wr_en   <= 1'b1;
          fb_wr_addr <= { alloc_r, fifo_off };
          fb_wr_data <= fifo_px;
          cnt        <= cnt + 1'b1;
        end
        else begin
          fb_wr_en <= 1'b0;   // beyond a page: drop (pathological)
        end
        if ( cnt + 1'b1 != 16'd0 )  // non-zero
          busy_l <= 1'b1;
      end
      else begin
        fb_wr_en <= 1'b0;
      end

      // ---- commit ----
      if ( ctrl_commit ) begin
        if ( cnt == FULL ) begin
          frame_done <= 1'b1;       // full frame -> display swap
          alloc_r    <= ~alloc_r;   // next frame into the other page
          cnt        <= 16'd0;
          busy_l     <= 1'b0;
        end
        else begin
          cnt        <= 16'd0;      // partial frame discarded, no swap
          busy_l     <= 1'b0;
        end
      end
    end
  end

  assign count      = cnt;
  assign alloc_page = alloc_r;
  assign busy       = busy_l;

endmodule