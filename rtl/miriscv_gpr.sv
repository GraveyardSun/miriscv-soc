/***********************************************************************************
 * Copyright (C) 2023 National Research University of Electronic Technology (MIET),
 * Institute of Microdevices and Control Systems.
 * See LICENSE file for licensing details.
 *
 * This file is a part of miriscv core.
 *
 ***********************************************************************************/

 module miriscv_gpr
  import miriscv_pkg::XLEN;
  import miriscv_gpr_pkg::*;
(
  // Clock, reset
  input  logic                  clk_i,
  input  logic                  arstn_i,

  // Write port
  input  logic                  wr_en_i,
  input  logic [GPR_ADDR_W-1:0] wr_addr_i,
  input  logic [XLEN-1:0]       wr_data_i,

  // Read port 1
  input  logic [GPR_ADDR_W-1:0] r1_addr_i,
  output logic [XLEN-1:0]       r1_data_o,

  // Read port 2
  input  logic [GPR_ADDR_W-1:0] r2_addr_i,
  output logic [XLEN-1:0]       r2_data_o
  );


  ////////////////////////
  // Local declarations //
  ////////////////////////

  localparam NUM_WORDS = 2**GPR_ADDR_W;

  (* ram_style="distributed" *)
  logic [XLEN-1:0] lutram [NUM_WORDS];

  initial begin
    $readmemh("rtl/include/gpr_mem_init.mem", lutram);
  end

  always_ff @ ( posedge clk_i ) begin
    if ( wr_en_i & ( wr_addr_i != '0 ) )
      lutram[wr_addr_i] <= wr_data_i;
  end

  assign r1_data_o = lutram[r1_addr_i];
  assign r2_data_o = lutram[r2_addr_i];

endmodule: miriscv_gpr
