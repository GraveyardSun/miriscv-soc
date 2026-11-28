`timescale 1ns/1ps
// Top for the AXI4-driven VGA subsystem (feature 002).
// Reuses fb_ram / upscaler / vga_ctrl / reset_sync verbatim. The AXI4 slave runs
// in aclk (100 MHz), the frame writer + display run in pixel_clk (39.941 MHz).
//
// Domain A: aclk      -> vga_axi_slave (registers + frame window)
// Domain B: pixel_clk -> axi_async_fifo read side, vga_axi_pixwriter,
//                        fb_ram write+read, upscaler, vga_ctrl.
// areset_n is the AXI reset. pix_rst_n is generated in the pixel domain
// (see note: for a standalone top we accept an externally provided pixel reset;
// in the synthesis top reset_sync is instantiated on pixel_clk).
module vga_axi_top #(
  parameter logic [31:0] VERSION = 32'h0000_0002
)(
  input  wire        aclk      ,
  input  wire        areset_n  ,
  input  wire        pixel_clk ,
  input  wire        pix_rst_n ,

  // AXI4 slave
  input  wire [31:0] s_axi_awaddr ,
  input  wire [ 2:0] s_axi_awsize ,
  input  wire [ 7:0] s_axi_awlen  ,
  input  wire [ 1:0] s_axi_awburst,
  input  wire        s_axi_awvalid,
  output wire        s_axi_awready,
  input  wire [31:0] s_axi_wdata  ,
  input  wire [ 3:0] s_axi_wstrb  ,
  input  wire        s_axi_wlast  ,
  input  wire        s_axi_wvalid ,
  output wire        s_axi_wready ,
  output wire [ 1:0] s_axi_bresp  ,
  output wire        s_axi_bvalid ,
  input  wire        s_axi_bready ,
  input  wire [31:0] s_axi_araddr ,
  input  wire [ 2:0] s_axi_arsize ,
  input  wire        s_axi_arvalid,
  output wire        s_axi_arready,
  output wire [31:0] s_axi_rdata  ,
  output wire [ 1:0] s_axi_rresp  ,
  output wire        s_axi_rvalid ,
  input  wire        s_axi_rready ,

  // VGA output
  output wire [3:0] VGA_R,
  output wire [3:0] VGA_G,
  output wire [3:0] VGA_B,
  output wire       VGA_HS,
  output wire       VGA_VS,
  output wire       disp_enbl,
  output wire       read_page,
  output wire       frame_ready   // display-frame ready pulse (diag)
);

  // ---- internal nets ----
  wire [15:0] fifo_off;   wire [ 7:0] fifo_px;   wire fifo_wen, fifo_full;
  wire [15:0] fifo_rd_off;wire [ 7:0] fifo_rd_px;wire fifo_rd_en, fifo_empty;
  wire        commit_req, commit_ack;
  wire        fr_done, busy; wire [15:0] cnt; wire alloc_page;

  wire [15:0] fb_wr_addr; wire [ 7:0] fb_wr_data; wire fb_wr_en;
  wire        vc_wr_page;    // vga_ctrl write page
  wire [15:0] up_off;        wire [ 7:0] ram_rd;  wire [11:0] rgb;
  wire        rp;            // vga_ctrl read page
  wire [10:0] h_coord;       wire [9:0] v_coord;

  // ---- AXI slave ----
  vga_axi_slave #( .VERSION ( VERSION ) ) u_slave (
    .aclk        ( aclk        ), .areset_n ( areset_n ),
    .s_axi_awaddr (s_axi_awaddr), .s_axi_awsize (s_axi_awsize),
    .s_axi_awlen  (s_axi_awlen ), .s_axi_awburst(s_axi_awburst),
    .s_axi_awvalid(s_axi_awvalid),.s_axi_awready(s_axi_awready),
    .s_axi_wdata  (s_axi_wdata ), .s_axi_wstrb (s_axi_wstrb),
    .s_axi_wlast  (s_axi_wlast ), .s_axi_wvalid (s_axi_wvalid),
    .s_axi_wready (s_axi_wready), .s_axi_bresp  (s_axi_bresp),
    .s_axi_bvalid (s_axi_bvalid), .s_axi_bready (s_axi_bready),
    .s_axi_araddr (s_axi_araddr), .s_axi_arsize (s_axi_arsize),
    .s_axi_arvalid(s_axi_arvalid),.s_axi_arready(s_axi_arready),
    .s_axi_rdata  (s_axi_rdata ), .s_axi_rresp (s_axi_rresp),
    .s_axi_rvalid (s_axi_rvalid), .s_axi_rready (s_axi_rready),
    .fifo_off(fifo_off), .fifo_px(fifo_px), .fifo_wen(fifo_wen), .fifo_full(fifo_full),
    .commit_req(commit_req), .commit_ack(commit_ack),
    .frame_ready_i(fr_done), .busy_i(busy), .count_i(cnt),
    .alloc_page_i(alloc_page), .read_page_i(rp)
  );

  // ---- async FIFO (ACLK -> pixel_clk) ----
  axi_async_fifo #( .DATA_W(24), .DEPTH(1024), .ADDR_W(10) ) u_fifo (
    .wr_clk   ( aclk        ), .wr_rst_n ( areset_n ),
    .wr_data  ( {fifo_off, fifo_px} ),
    .wr_en    ( fifo_wen    ), .full    ( fifo_full ),
    .rd_clk   ( pixel_clk   ), .rd_rst_n( pix_rst_n ),
    .rd_data  ( {fifo_rd_off, fifo_rd_px} ),
    .rd_en    ( fifo_rd_en  ), .empty  ( fifo_empty )
  );

  // ---- pixel-domain frame writer ----
  vga_axi_pixwriter #( .FRAME_WORDS(64000), .ADDR_W(16), .PIX_W(8) ) u_pixwriter (
    .wr_clk    ( pixel_clk  ), .wr_rst_n ( pix_rst_n ),
    .fifo_rd_en( fifo_rd_en ), .fifo_off ( fifo_rd_off ),
    .fifo_px   ( fifo_rd_px ), .fifo_empty(fifo_empty),
    .commit_req( commit_req ), .commit_ack( commit_ack ),
    .vga_wr_page( vc_wr_page ),
    .fb_wr_en  ( fb_wr_en   ), .fb_wr_addr( fb_wr_addr ),
    .fb_wr_data( fb_wr_data ),
    .frame_done( fr_done ), .busy(busy), .count(cnt), .alloc_page(alloc_page)
  );

  // ---- framebuffer (two pages) ----
  fb_ram #( .ADDR_W(17), .DATA_W(8) ) u_fb (
    .wr_clk    ( pixel_clk  ), .wr_en    ( fb_wr_en ),
    .wr_addr   ( { alloc_page, fb_wr_addr } ),
    .wr_data   ( fb_wr_data ),
    .pixel_clk ( pixel_clk  ), .rd_addr ( { rp, up_off } ),
    .rd_data   ( ram_rd )
  );

  // ---- expand 8-bit pixel {R4,G2,B2} -> 12-bit {R4,G4,B4} for upscaler/vga_ctrl
  //      (keep R full width; G/B 2-bit in the high half of the DUT channel) ----
  wire [11:0] rgb12 = { ram_rd[7:4], 2'b00, ram_rd[3:2], 2'b00, ram_rd[1:0], 2'b00 };

  // ---- upscaler + vga_ctrl ----
  upscaler #(
    .H_SRC(320), .V_SRC(200), .H_STRIDE(320), .H_TOTAL(1055),
    .V_LINES(627), .V_PIXELS(600), .V_LAST(599)
  ) u_us (
    .h_coord ( h_coord ), .v_coord( v_coord ), .rd_data( rgb12 ),
    .rst_n   ( pix_rst_n ), .pixel_clk( pixel_clk ),
    .rd_off  ( up_off ), .rgb( rgb )
  );

  vga_ctrl u_vga (
    .wr_clk    ( pixel_clk  ), .wr_rst_n ( pix_rst_n ),
    .wr_addr   ( fb_wr_addr ), .wr_data ( fb_wr_data ),
    .wr_en     ( 1'b0       ),      // fb writes already done by pixwriter
    .frame_ready( fr_done   ), .wr_page( vc_wr_page ),
    .pixel_clk ( pixel_clk  ), .rst_n  ( pix_rst_n ),
    .rgb       ( rgb        ),
    .VGA_R     ( VGA_R      ), .VGA_G ( VGA_G ), .VGA_B ( VGA_B ),
    .VGA_HS    ( VGA_HS     ), .VGA_VS( VGA_VS ),
    .disp_enbl ( disp_enbl  ), .read_page( rp ),
    .h_coord   ( h_coord    ), .v_coord( v_coord )
  );

  assign read_page   = rp;
  assign frame_ready = fr_done;

endmodule