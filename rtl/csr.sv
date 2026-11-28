module csr_controller(

  input  logic        clk_i,
  input  logic        rst_i,
  input  logic        trap_i,

  input  logic [ 2:0] opcode_i,

  input  logic [11:0] addr_i,
  input  logic [31:0] pc_i,
  input  logic [31:0] mcause_i,
  input  logic [31:0] rs1_data_i,
  input  logic [31:0] imm_data_i,
  input  logic        write_enable_i,

  output logic [31:0] read_data_o,
  output logic [31:0] mie_o,
  output logic [31:0] mepc_o,
  output logic [31:0] mtvec_o
);

import csr_pkg::*;

logic [31:0] r_data;
logic        mie_e;
logic [31:0] mie_ff;
logic        mtvec_e;
logic [31:0] mtvec_ff;
logic        mscratch_e;
logic [31:0] mscratch_ff;
logic        mepc_e;
logic [31:0] mepc_ff;
logic        mcause_e;
logic [31:0] mcause_ff;

always_comb begin
  mie_o   = mie_ff;
  mtvec_o = mtvec_ff;
  mepc_o  = mepc_ff;
  mie_e      = '0;
  mtvec_e    = '0;
  mscratch_e = '0;
  mepc_e     = '0;
  mcause_e   = '0;
  r_data     = '0;

  case ( addr_i )
    MIE_ADDR:      read_data_o = mie_ff;
    MTVEC_ADDR:    read_data_o = mtvec_ff;
    MSCRATCH_ADDR: read_data_o = mscratch_ff;
    MEPC_ADDR:     read_data_o = mepc_ff;
    MCAUSE_ADDR:   read_data_o = mcause_ff;
    default: read_data_o = '0;
  endcase

  case ( opcode_i )
    CSR_RW:  r_data = rs1_data_i;
    CSR_RS:  r_data = rs1_data_i | read_data_o;
    CSR_RC:  r_data = ( ~rs1_data_i ) & read_data_o;
    CSR_RWI: r_data = imm_data_i;
    CSR_RSI: r_data = imm_data_i | read_data_o;
    CSR_RCI: r_data = ( ~imm_data_i ) & read_data_o;
    default: r_data = '0;
  endcase

  case ( addr_i )
    MIE_ADDR:      mie_e = write_enable_i;
    MTVEC_ADDR:    mtvec_e = write_enable_i;
    MSCRATCH_ADDR: mscratch_e = write_enable_i;
    MEPC_ADDR:     mepc_e = write_enable_i;
    MCAUSE_ADDR:   mcause_e = write_enable_i;
    default: mie_e = 1'b0;
  endcase

end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    mie_ff <= '0;
  else
    mie_ff <= mie_e ? r_data : mie_ff;
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    mtvec_ff <= '0;
  else
    mtvec_ff <= mtvec_e ? r_data : mtvec_ff;
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    mscratch_ff <= '0;
  else
    mscratch_ff <= mscratch_e ? r_data : mscratch_ff;
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    mepc_ff <= '0;
  else begin
    if ( mepc_e | trap_i )
      mepc_ff <= trap_i ? pc_i : r_data;
    else
      mepc_ff <= mepc_ff;
  end
end

always_ff @(posedge clk_i or posedge rst_i) begin
  if ( rst_i )
    mcause_ff <= '0;
  else begin
    if ( mcause_e | trap_i )
      mcause_ff <= trap_i ? mcause_i : r_data;
    else
      mcause_ff <= mcause_ff;
  end
end

endmodule