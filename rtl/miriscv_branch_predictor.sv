module miriscv_branch_predictor
  import miriscv_pkg::XLEN;
  import miriscv_opcodes_pkg::*;
(
  input  logic            clk_i,
  input  logic            arstn_i,
  input  logic            cu_stall_f_i,
  input  logic [XLEN-1:0] instr_i,
  input  logic [XLEN-1:0] previous_pc_i,
  input  logic            fetch_rvalid_i,
  input  logic [XLEN-1:0] current_pc_i,
  input  logic            e_valid_i,
  input  logic            e_branch_i,
  input  logic            e_br_j_taken_i,
  input  logic            e_prediction_i,
  input  logic [XLEN-1:0] e_target_pc_i,
  input  logic [XLEN-1:0] e_current_pc_i,
  output logic [XLEN-1:0] b_target_pc_o,
  output logic            b_predicion_o
);

  ////////////////////////
  // Local declarations //
  ////////////////////////

  logic            bht_wr_en;
  logic            bht_wr_en_ff;
  logic            e_br_j_taken_ff;
  logic            cu_stall_f_ff;
  logic [XLEN-1:0] e_current_pc_ff;
  logic [1:0]      bht_e_current_pc_ff;
  logic            bht_b_current_pc_ff;


  localparam NUM_WORDS = 2**12;

  (* ram_style="block" *)
  logic [2:0] bht [NUM_WORDS]; // branch history table

  initial begin
    $readmemb("rtl/include/bht_mem_init.mem", bht);
  end

  //////////////////////////////
  // Dynamic branch predictor //
  //////////////////////////////

  assign bht_wr_en = e_valid_i & e_branch_i;

  always_ff @ ( posedge clk_i or negedge arstn_i ) begin
    if ( ~arstn_i )
      cu_stall_f_ff <= '0;
    else
      cu_stall_f_ff <= cu_stall_f_i;
  end

  always_ff @ ( posedge clk_i )
    if ( ~cu_stall_f_i )
      bht_e_current_pc_ff <= bht[e_current_pc_i[11:0]][2:1];

  always_ff @ ( posedge clk_i ) begin
    if ( ~cu_stall_f_i ) begin
      bht_wr_en_ff       <= bht_wr_en;
      e_current_pc_ff    <= e_current_pc_i;
      e_br_j_taken_ff    <= e_br_j_taken_i;
    end
  end

  always_ff @ ( posedge clk_i ) begin
    if ( bht_wr_en_ff && e_br_j_taken_ff && ( bht_e_current_pc_ff != 2'b11 ) )
      bht[e_current_pc_ff[11:0]][2:1] <= bht_e_current_pc_ff + 2'd1;
    else if ( bht_wr_en_ff && ~e_br_j_taken_ff && ( bht_e_current_pc_ff != 2'b00 ) )
      bht[e_current_pc_ff[11:0]][2:1] <= bht_e_current_pc_ff - 2'd1;
  end

  always_ff @ ( posedge clk_i )
    if ( ~cu_stall_f_i )
      bht_b_current_pc_ff <= bht[previous_pc_i[11:0]][2];

  assign b_predicion_o = ( fetch_rvalid_i && ( instr_i[6:2] == S_OPCODE_BRANCH ) && bht_b_current_pc_ff );

endmodule