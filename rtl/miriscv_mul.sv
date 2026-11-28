/***********************************************************************************
 * Copyright (C) 2023 National Research University of Electronic Technology (MIET),
 * Institute of Microdevices and Control Systems.
 * See LICENSE file for licensing details.
 *
 * This file is a part of miriscv core.
 *
 ***********************************************************************************/

module miriscv_mult
  import miriscv_pkg::XLEN;
  import miriscv_mdu_pkg::*;
(
  // Clock, reset
  input  logic                 clk_i,
  input  logic                 arstn_i,

  // Mult control
  input  logic                 mult_start_i,
  input  logic signed [XLEN:0] mul_operand_a_i,
  input  logic signed [XLEN:0] mul_operand_b_i,
  input  logic                 kill_i,
  input  logic                 keep_i,

  // Mult results
  output logic [2*XLEN-1:0]    mult_result_o,
  output logic                 mult_stall_req_o
);

  ////////////////////////
  // Local declarations //
  ////////////////////////

  enum logic [2:0] {MULT_IDLE, MULT_STAGE1, MULT_STAGE2, MULT_STAGE3, MULT_FINISH} m_state_ff, m_next_state;

  logic signed [XLEN:0]       a_reg;
  logic signed [XLEN:0]       b_reg;

  (* use_dsp = "yes" *) logic signed [2*XLEN+1:0] mult_reg_1;
  logic signed [2*XLEN+1:0]   mult_reg_2;

  logic                       mult_done;


  assign mult_done = ( m_state_ff == MULT_FINISH );
  assign mult_stall_req_o = ( mult_start_i && !mult_done );


  /////////////////////////
  // Next state decision //
  /////////////////////////

  always_ff @ ( posedge clk_i ) begin
    if ( ~arstn_i ) begin
      m_state_ff <= MULT_IDLE;
    end
    else begin
      if ( kill_i )
        m_state_ff <= MULT_IDLE;
      else
        m_state_ff <= m_next_state;
    end
  end

  always_comb begin
    case ( m_state_ff )

      MULT_IDLE: begin
        if ( mult_start_i )
          m_next_state = MULT_STAGE1;
        else
          m_next_state = MULT_IDLE;
      end

      MULT_STAGE1: m_next_state = MULT_STAGE2;
      MULT_STAGE2: m_next_state = MULT_STAGE3;
      MULT_STAGE3: m_next_state = MULT_FINISH;

      MULT_FINISH: begin
        if ( ~keep_i )
          m_next_state = MULT_IDLE;
        else
          m_next_state = MULT_FINISH;
      end

      default: begin
        m_next_state = MULT_IDLE;
      end

    endcase
  end


  ///////////////////////////////
  // Multiplication Datapath   //
  ///////////////////////////////

  always_ff @ ( posedge clk_i ) begin
    if ( ~arstn_i ) begin
      a_reg      <= '0;
      b_reg      <= '0;
      mult_reg_1 <= '0;
      mult_reg_2 <= '0;
    end
    else begin
      if ( m_state_ff == MULT_IDLE && mult_start_i ) begin
        a_reg <= mul_operand_a_i;
        b_reg <= mul_operand_b_i;
      end

      if ( m_state_ff == MULT_STAGE1 ) begin
        mult_reg_1 <= a_reg * b_reg;
      end

      if ( m_state_ff == MULT_STAGE2 ) begin
        mult_reg_2 <= mult_reg_1;
      end
    end
  end

  assign mult_result_o = mult_reg_2[2*XLEN-1:0];

endmodule