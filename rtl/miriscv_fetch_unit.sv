/***********************************************************************************
 * Copyright (C) 2023 National Research University of Electronic Technology (MIET),
 * Institute of Microdevices and Control Systems.
 * See LICENSE file for licensing details.
 *
 * This file is a part of miriscv core.
 *
 ***********************************************************************************/

module miriscv_fetch_unit
  import miriscv_pkg::XLEN;
  import miriscv_pkg::ILEN;
  import miriscv_opcodes_pkg::*;
(
  // Clock, reset
  input  logic            clk_i,
  input  logic            arstn_i,

  // Instruction memory interface
  input  logic            instr_rvalid_i,
  input  logic [XLEN-1:0] instr_rdata_i,
  output logic            instr_req_o,
  output logic [XLEN-1:0] instr_addr_o,

  // Core pipeline signals
  input  logic            cu_stall_f_i,
  input  logic            cu_force_f_i,
  input  logic [XLEN-1:0] cu_force_pc_i,

  output logic [XLEN-1:0] fetched_pc_addr_o,
  output logic [XLEN-1:0] fetched_pc_next_addr_o,
  output logic [ILEN-1:0] instr_o,
  output logic            fetch_rvalid_o,
  output logic            f_prediction_o
);


  ////////////////////////
  // Local declarations //
  ////////////////////////
  logic [XLEN-1:0] pc_ff;
  logic [XLEN-1:0] pc_next;
  logic [XLEN-1:0] pc_plus_inc;
  logic            fetch_en;
  logic            bypass_en_ff;
  logic            bypass_en_ff2;

  logic [XLEN-1:0] fetched_pc_addr_ff;
  logic [XLEN-1:0] fetched_pc_next_addr_ff;

  logic [XLEN-1:0] catch_buf_pc_addr_ff;
  logic [XLEN-1:0] catch_buf_pc_next_addr_ff;
  logic [XLEN-1:0] catch_buf_instr_ff;
  logic            catch_buf_valid_ff;

  logic            branch;
  logic            jal;
  logic            jalr;
  logic            f_jb_next;
  logic            f_jb_ff;
  logic            f_jb_en;
  logic [XLEN-1:0] f_target_pc;
  logic [XLEN-1:0] imm_j;
  logic [XLEN-1:0] imm_b;
  logic [2:0]      funct3;



  //////////////////
  // Fetch logics //
  //////////////////

  assign fetch_en = ~cu_stall_f_i;

  assign pc_plus_inc = pc_ff + 'd4;

  assign pc_next     = cu_force_f_i ? cu_force_pc_i
                                    : f_jb_en ? f_target_pc
                                               : pc_plus_inc;

  always_ff @(posedge clk_i or negedge arstn_i) begin
    if (~arstn_i) begin
      pc_ff <= {XLEN{1'b0}};
    end
    else if (fetch_en) begin
      pc_ff <= pc_next;
    end
  end

  always_ff @( posedge clk_i ) begin
    fetched_pc_addr_ff      <= pc_ff;
    fetched_pc_next_addr_ff <= pc_plus_inc;
  end

  always_ff @ ( posedge clk_i or negedge arstn_i ) begin
    if ( ~arstn_i ) begin
      bypass_en_ff  <= '0;
      bypass_en_ff2 <= '0;
    end else if ( ( ~bypass_en_ff && cu_stall_f_i ) || ( bypass_en_ff && ~cu_stall_f_i ) )
      bypass_en_ff  <= cu_stall_f_i;
    else
      bypass_en_ff2 <= bypass_en_ff;
  end

  always_ff @ ( posedge clk_i ) begin
      if ( instr_rvalid_i ) begin
      catch_buf_pc_addr_ff       <= fetched_pc_addr_ff;
      catch_buf_pc_next_addr_ff  <= fetched_pc_next_addr_ff;
      catch_buf_instr_ff         <= instr_rdata_i;
      catch_buf_valid_ff         <= instr_rvalid_i;
      end
  end

  assign instr_req_o  = ~cu_stall_f_i & ~cu_force_f_i;
  assign instr_addr_o = pc_ff;

  assign fetched_pc_addr_o       =   bypass_en_ff ? catch_buf_pc_addr_ff      : fetched_pc_addr_ff;
  assign fetched_pc_next_addr_o  =   bypass_en_ff ? catch_buf_pc_next_addr_ff : fetched_pc_next_addr_ff;
  assign instr_o                 =   bypass_en_ff ? catch_buf_instr_ff        : instr_rdata_i;
  assign fetch_rvalid_o          = ( bypass_en_ff ? ( catch_buf_valid_ff & ~f_jb_ff )
                                                  : ( instr_rvalid_i & ~f_jb_ff ) ) & ~cu_force_f_i & ~cu_stall_f_i;

  ///////////////////////
  // J and B predictor //
  ///////////////////////

  miriscv_signextend
  #(
    .IN_WIDTH  ( 21   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_j
  (
    .data_i ( {instr_o[31], instr_o[19:12], instr_o[20], instr_o[30:21], 1'b0} ),
    .data_o ( imm_j                                                            )
  );

  miriscv_signextend
  #(
    .IN_WIDTH  ( 13   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_b
  (
    .data_i ( {instr_o[31], instr_o[7], instr_o[30:25], instr_o[11:8], 1'b0} ),
    .data_o ( imm_b                                                          )
  );

  assign funct3 = instr_o[14:12];

  always_ff @ ( posedge clk_i) begin
    if ( ~cu_stall_f_i ) begin
      if ( f_jb_next && ( f_jb_ff == '0 ) )
        f_jb_ff <= '1;
      else
        f_jb_ff <= '0;
    end
  end

  assign f_prediction_o = f_jb_ff;

  always_comb begin
    jal         = '0;
    jalr        = '0;
    branch      = '0;
    f_target_pc = '0;

    if ( fetch_rvalid_o && ( instr_o[6:2] == S_OPCODE_JAL ) ) begin
      jal        = '1;
      f_target_pc  = fetched_pc_addr_o + imm_j;
    end

    if ( fetch_rvalid_o && ( instr_o[6:2] == S_OPCODE_JALR ) ) begin
      jalr       = '1;
    end

    if ( fetch_rvalid_o && ( instr_o[6:2] == S_OPCODE_BRANCH ) ) begin
      f_target_pc  = fetched_pc_addr_o + imm_b;
      case ( funct3 )
        3'b000: branch = '0; // ALU_EQ
        3'b001: branch = '1; // ALU_NE
        3'b100: branch = '0; // ALU_LT
        3'b101: branch = '0; // ALU_GE
        3'b110: branch = '1; // ALU_LTU
        3'b111: branch = '0; // ALU_GEU
      endcase
    end
  end

  assign f_jb_next = jal | jalr | branch;

  assign f_jb_en = f_jb_next & ~jalr & ~f_jb_ff & ( ( ~bypass_en_ff & ~bypass_en_ff2 ) |
                                                    (  bypass_en_ff & ~bypass_en_ff2 ) |
                                                    (  bypass_en_ff &  bypass_en_ff2 ) |
                                                    ( ~bypass_en_ff &  bypass_en_ff2 ) );

endmodule