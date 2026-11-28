`timescale 1ns/1ps
// Pure nearest-neighbour upscaler: 320x200 -> 800x600, full screen.
// Horizontal x2.5 (column-width pattern 3,2,3,2,...; 160*(3+2)=800),
// vertical x3 (each source row repeated 3 times; 3*200=600).
// Combinational phase counters -> one-pixel-per-clock; no multipliers or dividers.
//
// BRAM read latency is 1 pixel_clk (rd_data <= mem[rd_addr]). Colour data flows
// rd_off(reg) -> fb_ram(reg) -> rgb(combinational = rd_data). To deliver the
// pixel for output position d at rgb exactly at edge d, rd_off must hold the
// offset of output position d during the *previous* cycle:
//   1) inside a line: normally rd_off tracks the CURRENT source column
//      (v_src*stride + h_src). When h_left==1 (last pixel of the column) the next
//      position belongs to column h_src+1, so rd_off = (v_src, h_src+1);
//   2) line wrap: when h_coord==1054 the first pixel of the next line lies in
//      column 0 of row v_next = v_src + (vmod==2), so rd_off = (v_next, 0);
//      on h_coord==0 rd_off is NOT overwritten, so that wrap address stays
//      valid and the first displayed pixel of the line is delivered at dcol 0;
//   3) frame end: when h_coord==1054 && v_coord==599 force v_next = 0.
// Garbage addresses in the right/back porch (h_coord 800..1053) are legal and
// masked by disp_enbl in the output register.
module upscaler #(
  parameter H_SRC    = 320,
  parameter V_SRC    = 200,
  parameter H_STRIDE = 320,   // source row stride == H_SRC
  parameter H_TOTAL  = 1055,  // display_ctrl h_period (counter reaches this tick)
  parameter V_LINES  = 627,   // display_ctrl last v line of the frame (reach this tick)
  parameter V_PIXELS = 600,   // active VGA lines
  parameter V_LAST   = 599    // display_ctrl last active VGA line
)(
  input  wire [10:0] h_coord ,  // 0..1054
  input  wire [ 9:0] v_coord ,  // 0..626
  input  wire [11:0] rd_data ,  // pixel {R,G,B} from fb_ram (1 clk latency)
  input  wire        rst_n   ,
  input  wire        pixel_clk,
  output reg  [15:0] rd_off  ,  // offset 0..63999 within the page
  output wire [11:0] rgb        // current pixel colour (combinational from rd_data)
);

  // Source column counters
  reg  [8:0] h_src      ;  // 0..319 current source column
  reg  [1:0] h_left     ;  // output pixels left in the current column
  reg        h_narrow   ;  // whether the next column is narrow(2) or wide(3)
  // Source row counters
  reg  [7:0] v_src      ;  // 0..199
  reg  [1:0] vmod       ;  // 0,1,2

  wire [16:0] col_off  = v_src * H_STRIDE + h_src;          // (v_src, h_src)
  wire [16:0] col_next = v_src * H_STRIDE + (h_src + 1);    // (v_src, h_src+1)
  // The last line of the frame is v_coord==V_LINES (the v counter overflows to
  // 0 the following line), and the last active line is v_coord==V_LAST; both
  // wrap the source row back to 0 so the next frame starts from src row 0.
  wire [7:0]  v_next   = ( (v_coord == V_LINES || v_coord == V_LAST) &&
                          (h_coord == H_TOTAL) )? 8'd0
                        : (v_src + (vmod == 2));
  wire [16:0] row_next = v_next * H_STRIDE;                 // (v_next, 0)

  assign rgb = rd_data;

  // Horizontal phase: reset once per display line, advance on every pixel.
  always_ff @( posedge pixel_clk ) begin
    if ( !rst_n ) begin
      h_src    <= 0;
      h_left   <= 0;
    end
    else if ( h_coord == 0 ) begin
      h_src    <= 0;
      h_left   <= 2'd3;       // first column is wide
      h_narrow <= 1'b1;       // ...and the following is narrow
    end
    else if ( h_left == 2'd1 ) begin
      h_src    <= h_src + 1;
      h_left   <= h_narrow ? 2'd2 : 2'd3;
      h_narrow <= !h_narrow;
    end
    else begin
      h_left <= h_left - 1;
    end
  end

  // Vertical phase: update only on the left edge (h_coord==0) and only during
  // active rows, so the porch cannot drift the source-row counters.
  always_ff @( posedge pixel_clk ) begin
    if ( !rst_n ) begin
      v_src <= 0;
      vmod  <= 0;
    end
    else if ( h_coord == 0 && v_coord < V_PIXELS ) begin
      if ( v_coord == 0 ) begin
        v_src <= 0;
        vmod  <= 0;
      end
      else if ( vmod == 2 ) begin
        v_src <= v_src + 1;
        vmod  <= 0;
      end
      else begin
        vmod <= vmod + 1;
      end
    end
  end

// Prefetch address: provides the next pixel's word one cycle before it is
// consumed (compensates fb_ram 1-cycle read latency).
  always_ff @( posedge pixel_clk ) begin
    if ( !rst_n ) begin
      rd_off <= 0;
    end
    else if ( h_coord == H_TOTAL ) begin
      rd_off <= row_next[15:0];          // line/frame wrap: (v_next, 0)
    end
    else if ( h_coord == 0 ) begin
      ;                                  // keep the wrap address loaded for the
    end                                  // first displayed pixel of this line
    else if ( h_left == 2'd1 ) begin
      rd_off <= col_next[15:0];          // last pixel of a column: next column
    end
    else begin
      rd_off <= col_off[15:0];           // mid-line: hold current source column
    end
  end

endmodule