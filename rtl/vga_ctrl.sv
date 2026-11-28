`timescale 1ns/1ps
// VGA controller 800x600@60 + double-buffered page swap.
// Timing processes and parameters are written verbatim from src/rtl/display_ctrl.sv
// (h_period=1055, v_period=627, h_sync in [839,967), v_sync in [600,604),
// polarity '+', registered disp_enbl). Swap-logic: frame_ready is 2FF-synced into
// pixel_clk, swap happens on v_sync (v_count in [600,604)) at most once per frame;
// output is black before the first frame_ready. The VGA out register is a direct
// copy of the "VGA reg" block in src/top/audio_nexys_a7.sv.
module vga_ctrl #(
  parameter h_pixels   = 800    ,
  parameter h_fp       = 40     ,
  parameter h_pulse    = 128    ,
  parameter h_bp       = 88     ,
  parameter h_pol      = 1'b1   ,
  parameter v_pixels   = 600    ,
  parameter v_fp       = 1      ,
  parameter v_pulse    = 4      ,
  parameter v_bp       = 23     ,
  parameter v_pol      = 1'b1
)(
  // ---- renderer write side (wr_clk may be asynchronous to pixel_clk) ----
  input  wire               wr_clk    ,
  input  wire               wr_rst_n  ,
  input  wire [15:0]        wr_addr   ,
  input  wire [11:0]        wr_data   ,
  input  wire               wr_en     ,
  input  wire               frame_ready,  // 1-cycle wr_clk pulse: page done
  output wire               wr_page   ,    // page writable for the next frame

  // ---- display side (pixel_clk) ----
  input  wire               pixel_clk ,
  input  wire               rst_n     ,    // synchronous, active low
  input  wire [11:0]        rgb       ,    // pixel {R,G,B} from upscaler
  output wire [3:0]         VGA_R     ,
  output wire [3:0]         VGA_G     ,
  output wire [3:0]         VGA_B     ,
  output wire               VGA_HS    ,
  output wire               VGA_VS    ,
  output wire               disp_enbl ,
  output reg                read_page ,    // page currently displayed
  output wire [10:0]        h_coord   ,
  output wire [ 9:0]        v_coord
);

  //----------- Get total number of row and column pixel clocks -----------//
  localparam h_period = h_pulse + h_bp + (h_pixels-1) + h_fp;
  localparam v_period = v_pulse + v_bp + (v_pixels-1) + v_fp;
  //----------- Full range counters  -------------------------------------//
  reg [10:0] h_count;
  reg [ 9:0] v_count;

  //----------- Page accounting  -----------------------------------------//
  reg        pending;        // frame_ready latched in pixel_clk domain
  reg [1:0]  fr_sync;        // 2FF synchronizer for frame_ready
  reg        got_frame;      // a frame has been swapped in (black before that)

  assign wr_page = ~read_page;

  assign h_coord = h_count;
  assign v_coord = v_count;

  always_ff @( posedge pixel_clk ) begin
    if ( !rst_n ) begin
      h_count   <= 0;
      v_count   <= 0;
      read_page <= 0;
      pending   <= 0;
      fr_sync   <= 0;
      got_frame <= 0;
    end
    else begin
      // Pixel counters (verbatim from display_ctrl)
      if (h_count < h_period) begin
        h_count <= h_count + 1;
      end
      else begin
        h_count <= 0;
        if (v_count < v_period) begin
          v_count <= v_count + 1;
        end
        else begin
          v_count <= 0;
        end
      end

      // 2FF synchronizer for frame_ready (frame_ready is a wr_clk pulse)
      fr_sync <= { fr_sync[0], frame_ready };
      if ( fr_sync[1] )
        pending <= 1'b1;

      // Swap on v_sync, at most once per frame
      if ( (v_count >= (v_pixels-1) + v_fp) && (v_count < (v_pixels-1) + v_fp + v_pulse) ) begin
        if ( pending ) begin
          read_page <= ~read_page;
          pending   <= 0;
          got_frame <= 1;
        end
      end
    end
  end

  //----------- h_sync & v_sync (verbatim from display_ctrl; registered) -----------//
  reg h_sync_r, v_sync_r;
  always @( posedge pixel_clk ) begin
    if ( !rst_n ) begin
      h_sync_r <= ~h_pol;
      v_sync_r <= ~v_pol;
    end
    else begin
      if ( (h_count >= (h_pixels-1) + h_fp) && (h_count < (h_pixels-1) + h_fp + h_pulse) )
        h_sync_r <= h_pol;
      else
        h_sync_r <= ~h_pol;
      if ( (v_count >= (v_pixels-1) + v_fp) && (v_count < (v_pixels-1) + v_fp + v_pulse) )
        v_sync_r <= v_pol;
      else
        v_sync_r <= ~v_pol;
    end
  end
  assign VGA_HS = h_sync_r;
  assign VGA_VS = v_sync_r;

  //----------- Display enable (verbatim from display_ctrl; registered) -----------//
  reg disp_enbl_r;
  always @( posedge pixel_clk ) begin
    if ( !rst_n )
      disp_enbl_r <= 1'b1;
    else begin
      if   ( h_count < (h_pixels-1) && v_count < v_pixels )
        disp_enbl_r <= 1'b1;
      else if (h_count == h_period && (v_count < (v_pixels-1) || (v_count == v_period)))
        disp_enbl_r <= 1'b1;
      else
        disp_enbl_r <= 1'b0;
    end
  end
  assign disp_enbl = disp_enbl_r;

  //----------- VGA out register (verbatim from audio_nexys_a7.sv) -----------//
  reg [3:0] VGA_R_r, VGA_G_r, VGA_B_r;
  always_ff @(posedge pixel_clk) begin
    if (!got_frame) begin
      VGA_R_r <= 4'd0;
      VGA_G_r <= 4'd0;
      VGA_B_r <= 4'd0;
    end
    else if (disp_enbl_r == 1'b1) begin
      // framebuffer stores {R,G,B} as bits [11:8]=R,[7:4]=G,[3:0]=B
      VGA_R_r <= rgb[11:8];
      VGA_G_r <= rgb[7:4];
      VGA_B_r <= rgb[3:0];
    end
    else begin
      VGA_R_r <= 4'd0;
      VGA_B_r <= 4'd0;
      VGA_G_r <= 4'd0;
    end
  end
  assign VGA_R = VGA_R_r;
  assign VGA_G = VGA_G_r;
  assign VGA_B = VGA_B_r;

endmodule