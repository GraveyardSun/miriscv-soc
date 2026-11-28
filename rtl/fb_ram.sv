`timescale 1ns/1ps
// Inferred Simple-Dual-Port RAM: 128000 x 12-bit framebuffer, two 64000-pixel pages.
// Write port (wr_clk) and read port (pixel_clk) are asynchronous; the demo ties
// wr_clk = pixel_clk. Page is the MSB of the address (bit 16): write side drives
// wr_page from swap logic, read side drives read_page.
module fb_ram #(
  parameter ADDR_W = 17,   // 128000 words -> 17 bits
  parameter DATA_W = 12
)(
  input  wire             wr_clk   ,
  input  wire             wr_en    ,
  input  wire [ADDR_W-1:0] wr_addr ,
  input  wire [DATA_W-1:0] wr_data ,
  input  wire             pixel_clk,
  input  wire [ADDR_W-1:0] rd_addr ,
  output reg  [DATA_W-1:0] rd_data
);

  logic [DATA_W-1:0] mem [0:2**ADDR_W - 1];

  always_ff @( posedge wr_clk ) begin
    if ( wr_en )
      mem[wr_addr] <= wr_data;
  end

  always_ff @( posedge pixel_clk ) begin
    rd_data <= mem[rd_addr];
  end

endmodule