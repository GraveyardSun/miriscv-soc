/***********************************************************************************
 * Copyright (C) 2023 National Research University of Electronic Technology (MIET),
 * Institute of Microdevices and Control Systems.
 * See LICENSE file for licensing details.
 *
 * This file is a part of miriscv core.
 *
 ***********************************************************************************/

module miriscv_decode_stage
  import miriscv_pkg::XLEN;
  import miriscv_pkg::ILEN;
  import miriscv_pkg::RV32M;
  import miriscv_gpr_pkg::GPR_ADDR_W;
  import miriscv_alu_pkg::*;
  import miriscv_mdu_pkg::*;
  import miriscv_lsu_pkg::*;
  import miriscv_decode_pkg::*;
  import miriscv_opcodes_pkg::*;
  import csr_pkg::*;
#(
  parameter bit RVFI = 1'b0
) (
  // Clock, reset
  input  logic                    clk_i,
  input  logic                    arstn_i,

  // Control unit
  input  logic                    cu_kill_d_i,
  input  logic                    cu_stall_d_i,
  input  logic                    cu_stall_f_i,
  output logic                    d_stall_req_o,

  input  logic                    cu_e_bypass_op1_i,
  input  logic                    cu_e_bypass_op2_i,

  input  logic                    cu_m_bypass_op1_i,
  input  logic                    cu_m_bypass_op2_i,

  input  logic [XLEN-1:0]         e_d_alu_result_i,

  // From Fetch
  input  logic [ILEN-1:0]         f_instr_i,
  input  logic [XLEN-1:0]         f_current_pc_i,
  input  logic [XLEN-1:0]         f_next_pc_i,
  input  logic                    f_valid_i,
  input  logic                    f_prediction_i,
  input  logic [XLEN-1:0]         m_bypass_data_i,

  input  logic                    m_gpr_wr_en_i,
  input  logic [XLEN-1:0]         m_gpr_wr_data_i,
  input  logic [GPR_ADDR_W-1:0]   m_gpr_wr_addr_i,
  input  logic [WB_SRC_W-1:0]     e_gpr_src_sel_i,

  // Force fetch
  output logic                    d_force_f_o,
  output logic [XLEN-1:0]         d_force_pc_o,

  output logic                    d_valid_o,

  output logic [XLEN-1:0]         d_op1_o,
  output logic [XLEN-1:0]         d_op2_o,

  output logic [ALU_OP_W-1:0]     d_alu_operation_o,
  output logic                    d_mdu_req_o,
  output logic [MDU_OP_W-1:0]     d_mdu_operation_o,

  output logic                    d_mem_req_o,

  output logic                    d_mem_we_o,
  output logic [MEM_ACCESS_W-1:0] d_mem_size_o,
  output logic [XLEN-1:0]         d_mem_addr_o,
  output logic [XLEN-1:0]         d_mem_data_o,

  output logic                    d_gpr_wr_en_o,
  output logic [GPR_ADDR_W-1:0]   d_gpr_wr_addr_o,
  output logic [WB_SRC_W-1:0]     d_gpr_src_sel_o,

  output logic                    d_branch_o,
  output logic                    d_jal_o,
  output logic                    d_jalr_o,
  output logic [XLEN-1:0]         d_target_pc_o,
  output logic [XLEN-1:0]         d_current_pc_o,
  output logic [XLEN-1:0]         d_next_pc_o,
  output logic                    d_prediction_o,
  output logic                    d_br_j_taken_o,

  // CSR & Trap outputs to Execute stage
  output logic                    d_csr_we_o,
  output logic [2:0]              d_csr_op_o,
  output logic [11:0]             d_csr_addr_o,
  output logic [XLEN-1:0]         d_csr_imm_o,
  output logic                    d_mret_o,
  output logic                    d_exception_o,
  output logic [XLEN-1:0]         d_ecause_o,

  output logic [GPR_ADDR_W-1:0]   f_cu_rs1_addr_o,
  output logic                    f_cu_rs1_req_o,
  output logic [GPR_ADDR_W-1:0]   f_cu_rs2_addr_o,
  output logic                    f_cu_rs2_req_o,

  output logic                    f_cu_m_bps_deny_o,
  output logic                    d_cu_e_bps_deny_o,

  // RVFI
  output logic                    d_rvfi_wb_we_o,
  output logic [GPR_ADDR_W-1:0]   d_rvfi_wb_rd_addr_o,
  output logic [ILEN-1:0]         d_rvfi_instr_o,
  output logic [GPR_ADDR_W-1:0]   d_rvfi_rs1_addr_o,
  output logic [GPR_ADDR_W-1:0]   d_rvfi_rs2_addr_o,
  output logic                    d_rvfi_op1_gpr_o,
  output logic                    d_rvfi_op2_gpr_o,
  output logic [XLEN-1:0]         d_rvfi_rs1_rdata_o,
  output logic [XLEN-1:0]         d_rvfi_rs2_rdata_o,
  output logic [XLEN-1:0]         d_rvfi_current_pc_o,
  output logic [XLEN-1:0]         d_rvfi_next_pc_o,
  output logic                    d_rvfi_valid_o,
  output logic                    d_rvfi_trap_o,
  output logic                    d_rvfi_intr_o,
  output logic                    d_rvfi_mem_req_o,
  output logic                    d_rvfi_mem_we_o,
  output logic [MEM_ACCESS_W-1:0] d_rvfi_mem_size_o,
  output logic [XLEN-1:0]         d_rvfi_mem_addr_o,
  output logic [XLEN-1:0]         d_rvfi_mem_wdata_o
);


  ////////////////////////
  // Local declarations //
  ////////////////////////

  logic                    decode_rs1_re;
  logic                    decode_rs2_re;

  logic [OP1_SEL_W-1:0]    decode_ex_op1_sel;
  logic [OP2_SEL_W-1:0]    decode_ex_op2_sel;

  logic [ALU_OP_W-1:0]     decode_alu_operation;
  logic [MDU_OP_W-1:0]     decode_mdu_operation;

  logic                    decode_ex_mdu_req;
  logic                    decode_ex_result_sel;

  logic                    decode_mem_we;
  logic [MEM_ACCESS_W-1:0] decode_mem_size;
  logic                    decode_mem_req;

  logic [WB_SRC_W-1:0]     decode_wb_src_sel;
  logic                    decode_wb_we;

  logic [XLEN-1:0]         decode_mem_addr_imm;
  logic [XLEN-1:0]         decode_mem_addr;
  logic [XLEN-1:0]         decode_mem_data;
  logic                    decode_load;
  logic                    decode_fence;

  logic                    d_illegal_instr;

  logic                    d_ebreak;
  logic                    d_ecall;
  logic                    d_mret;
  logic                    d_fence;
  logic                    d_branch;
  logic                    d_jal;
  logic                    d_jalr;

  logic                    decode_csr_en;
  logic [2:0]              decode_csr_op;
  logic [11:0]             decode_csr_addr;
  logic [XLEN-1:0]         decode_csr_imm;
  logic                    decode_exception;
  logic [XLEN-1:0]         decode_ecause;

  logic [GPR_ADDR_W-1:0]   r1_addr;
  logic [XLEN-1:0]         r1_data;
  logic [GPR_ADDR_W-1:0]   r2_addr;
  logic [XLEN-1:0]         r2_data;
  logic [GPR_ADDR_W-1:0]   rd_addr;

  logic                    gpr_wr_en;
  logic [GPR_ADDR_W-1:0]   gpr_wr_addr;
  logic [XLEN-1:0]         gpr_wr_data;

  logic [XLEN-1:0]         imm_i;
  logic [XLEN-1:0]         imm_u;
  logic [XLEN-1:0]         imm_s;
  logic [XLEN-1:0]         imm_b;
  logic [XLEN-1:0]         imm_j;

  logic [XLEN-1:0]         op1;
  logic [XLEN-1:0]         op2;
  logic [XLEN-1:0]         pre_op1;
  logic [XLEN-1:0]         pre_op2;

  logic [XLEN-1:0]         jalr_pc;
  logic [XLEN-1:0]         branch_pc;
  logic [XLEN-1:0]         jal_pc;

  logic [XLEN-1:0]         d_target_pc;
  logic                    f_handshake;

  logic                    d_valid_ff;

  logic [XLEN-1:0]         d_op1_ff;
  logic [XLEN-1:0]         d_op2_ff;

  logic [ALU_OP_W-1:0]     d_alu_operation_ff;
  logic                    d_mdu_req_ff;
  logic [MDU_OP_W-1:0]     d_mdu_operation_ff;

  logic                    d_mem_req_ff;

  logic                    d_mem_we_ff;
  logic [MEM_ACCESS_W-1:0] d_mem_size_ff;
  logic [XLEN-1:0]         d_mem_addr_ff;
  logic [XLEN-1:0]         d_mem_data_ff;

  logic                    d_gpr_wr_en_ff;
  logic [GPR_ADDR_W-1:0]   d_gpr_wr_addr_ff;
  logic [WB_SRC_W-1:0]     d_gpr_src_sel_ff;

  logic                    d_branch_ff;
  logic                    d_jal_ff;
  logic                    d_jalr_ff;
  logic [XLEN-1:0]         d_target_pc_ff;
  logic [XLEN-1:0]         d_current_pc_ff;
  logic [XLEN-1:0]         d_next_pc_ff;
  logic                    d_prediction_ff;
  logic                    d_br_j_taken_ff;

  logic                    d_csr_we_ff;
  logic [2:0]              d_csr_op_ff;
  logic [11:0]             d_csr_addr_ff;
  logic [XLEN-1:0]         d_csr_imm_ff;
  logic                    d_mret_ff;
  logic                    d_exception_ff;
  logic [XLEN-1:0]         d_ecause_ff;

  logic                    d_force_f_ff;
  logic [XLEN-1:0]         d_force_pc_ff;

  logic                    d_cu_e_bps_deny_ff;
  logic                    d_cu_e_bps_deny_next;

  logic [6:0] funct7;
  logic [4:0] opcode;
  logic [2:0] funct3;

  logic [ALU_OP_W-1:0] alu_op;
  logic [ALU_OP_W-1:0] log_opcode;
  logic [ALU_OP_W-1:0] branch_opcode;


  logic       ill_fence;
  logic       ill_op;
  logic       ill_opimm;
  logic       ill_load;
  logic       ill_store;
  logic       ill_branch;
  logic       ill_system;
  logic       ill_opcode;
  logic       ill_op_mul;
  logic       ill_op_s;
  logic       ill_op_others;
  logic       ill_last_bits;

  /////////////
  // Decoder //
  /////////////

  assign opcode = f_instr_i[6:2];
  assign funct3 = f_instr_i[14:12];
  assign funct7 = f_instr_i[31:25];

  assign d_mret            = (opcode == S_OPCODE_SYSTEM) && (funct3 == 3'b000) &&
                             (f_instr_i[31:20] == 12'h302) && (r1_addr == 5'd0) && (rd_addr == 5'd0) && !ill_last_bits;
  assign d_ecall           = (opcode == S_OPCODE_SYSTEM) && (funct3 == 3'b000) &&
                             (f_instr_i[31:20] == 12'h000) && (r1_addr == 5'd0) && (rd_addr == 5'd0) && !ill_last_bits;
  assign d_ebreak          = (opcode == S_OPCODE_SYSTEM) && (funct3 == 3'b000) &&
                             (f_instr_i[31:20] == 12'h001) && (r1_addr == 5'd0) && (rd_addr == 5'd0) && !ill_last_bits;

  assign decode_csr_en     = (opcode == S_OPCODE_SYSTEM) && (funct3[1:0] != 2'b00) && !d_illegal_instr;
  assign decode_csr_op     = funct3;
  assign decode_csr_addr   = f_instr_i[31:20];
  assign decode_csr_imm    = {{(XLEN-5){1'b0}}, f_instr_i[19:15]};

  assign decode_exception  = d_illegal_instr | d_ecall | d_ebreak;
  assign decode_ecause     = d_illegal_instr ? 32'h0000_0002 :
                             d_ecall         ? 32'h0000_000B :
                             d_ebreak        ? 32'h0000_0003 : 32'h0000_0000;

  assign decode_rs1_re     = (decode_ex_op1_sel == RS1_DATA) && !d_illegal_instr;
  assign decode_rs2_re     = (decode_ex_op2_sel == RS2_DATA) && !d_illegal_instr;
  assign decode_ex_mdu_req = (opcode == S_OPCODE_OP) && (funct7 == 1'b1) && !decode_exception;
  assign decode_wb_we      = !((opcode == S_OPCODE_FENCE) || decode_exception ||
                               (opcode[3:0] == 4'b1000)   || // STORE or BRANCH
                               ((opcode == S_OPCODE_SYSTEM) && (funct3 == 3'b000)));

  assign decode_mem_req    = ((opcode == S_OPCODE_LOAD) || (opcode == S_OPCODE_STORE)) &&
                             !decode_exception;

  assign decode_mem_we     = (opcode == S_OPCODE_STORE) && !decode_exception;


  assign decode_load       = (opcode == S_OPCODE_LOAD) && !decode_exception;

  assign d_illegal_instr   = ill_fence || ill_op || ill_opimm ||
                             ill_load || ill_store || ill_branch ||
                             ill_system || ill_opcode || ill_last_bits;

  assign decode_fence      = (opcode == S_OPCODE_FENCE) && !(ill_fence || ill_last_bits);

  assign ill_last_bits     = (f_instr_i[1:0] != 2'b11);

  assign log_opcode = ( (funct3 == 3'b101) && (funct7[5] == 1'b0) ) ? ALU_SRL
                       : ( (funct3 == 3'b101) && (funct7[5] == 1'b1) ) ? ALU_SRA
                       : (funct3 == 3'b010) ? ALU_SLT
                       : (funct3 == 3'b011) ? ALU_SLTU
                       : (funct3 == 3'b100) ? ALU_XOR
                       : (funct3 == 3'b111) ? ALU_AND
                       : (funct3 == 3'b110) ? ALU_OR
                       : (funct3 == 3'b001) ? ALU_SLL
                                            : ALU_ADD;

  assign branch_opcode = (funct3 == 3'b000) ? ALU_EQ
                          : (funct3 == 3'b001) ? ALU_NE
                          : (funct3 == 3'b100) ? ALU_LT
                          : (funct3 == 3'b101) ? ALU_GE
                          : (funct3 == 3'b110) ? ALU_LTU
                          : (funct3 == 3'b111) ? ALU_GEU
                                               : ALU_ADD;

  assign alu_op = ( (opcode == S_OPCODE_OP) && (funct3 == 3'b000) && (funct7[5] == 1'b1) ) ? ALU_SUB
                   : ( (opcode == S_OPCODE_JALR) || (opcode == S_OPCODE_JAL) ) ? ALU_JAL
                   : ( (opcode[4] == 1'b0) && (opcode[2:0] == 3'b100)        ) ? log_opcode
                   : (  opcode == S_OPCODE_BRANCH                            ) ? branch_opcode
                                                                               : ALU_ADD;

  assign decode_alu_operation = decode_ex_mdu_req ? ALU_ADD : alu_op;

  always_comb begin
    ill_fence     = 1'b0;
    ill_op        = 1'b0;
    ill_opimm     = 1'b0;
    ill_load      = 1'b0;
    ill_store     = 1'b0;
    ill_branch    = 1'b0;
    ill_system    = 1'b0;
    ill_op_mul    = 1'b0;
    ill_op_s      = 1'b0;
    ill_op_others = 1'b0;

    if(opcode == S_OPCODE_FENCE || opcode == S_OPCODE_JALR) begin
      if(funct3 != 3'b0) begin
        ill_fence = 1'b1;
      end
    end

    if(funct7 != 7'd0 && funct7 != 7'b010_0000 && funct7 != 3'd1) begin
      ill_op_others = 1'b1;
    end

    if(funct7 == 7'b010_0000 && funct3 != 3'b000 && funct3 != 3'b101) begin
      ill_op_s = 1'b1;
    end

    if(funct7 == 7'd1 && !RV32M) begin
      ill_op_mul = 1'b1;
    end

    if(opcode == S_OPCODE_OP) begin
      ill_op = ill_op_others || ill_op_s || ill_op_mul;
    end

    if(opcode == S_OPCODE_OPIMM) begin
      if((funct3[1:0] == 2'b01 && {funct7[6], funct7[4:0]} != 6'd0) ||
         (funct3 == 3'b001 && funct7[5] == 1'b1)) begin
        ill_opimm = 1'b1;
      end
    end

    if(opcode == S_OPCODE_LOAD) begin
      if(funct3 == 3 || funct3 > 5) begin
        ill_load = 1'b1;
      end
    end

    if(opcode == S_OPCODE_STORE) begin
      if(funct3 > 2) begin
          ill_store = 1'b1;
      end
    end

    if(opcode == S_OPCODE_BRANCH) begin
      if(funct3 == 3'b010 || funct3 == 3'b011) begin
        ill_branch = 1'b1;
      end
    end

    if(opcode == S_OPCODE_SYSTEM) begin
      if(funct3 == 3'b000) begin
        if(!(d_mret || d_ecall || d_ebreak)) begin
          ill_system = 1'b1;
        end
      end
      else if(funct3 == 3'b100) begin
        ill_system = 1'b1;
      end
    end

    case(opcode)
      S_OPCODE_FENCE:  ill_opcode = 1'b0;
      S_OPCODE_OP:     ill_opcode = 1'b0;
      S_OPCODE_OPIMM:  ill_opcode = 1'b0;
      S_OPCODE_LOAD:   ill_opcode = 1'b0;
      S_OPCODE_STORE:  ill_opcode = 1'b0;
      S_OPCODE_BRANCH: ill_opcode = 1'b0;
      S_OPCODE_JAL:    ill_opcode = 1'b0;
      S_OPCODE_JALR:   ill_opcode = 1'b0;
      S_OPCODE_AUIPC:  ill_opcode = 1'b0;
      S_OPCODE_LUI:    ill_opcode = 1'b0;
      S_OPCODE_SYSTEM: ill_opcode = 1'b0;
      default:         ill_opcode = 1'b1;
    endcase
  end

  assign decode_wb_src_sel = decode_csr_en             ? CSR_DATA :
                             (opcode == S_OPCODE_LOAD) ? LSU_DATA :
                             (opcode == S_OPCODE_SYSTEM) ? CSR_DATA :
                             decode_ex_mdu_req         ? MDU_DATA :
                                                         ALU_DATA;

  always_comb begin
    d_jal    = 1'b0;
    d_jalr   = 1'b0;
    d_branch = 1'b0;

    unique case(opcode)
      S_OPCODE_LUI:    decode_ex_op1_sel = ZERO;
      S_OPCODE_AUIPC:  decode_ex_op1_sel = CURRENT_PC;
      S_OPCODE_JAL:    decode_ex_op1_sel = ZERO;
      S_OPCODE_FENCE:  decode_ex_op1_sel = ZERO;
      S_OPCODE_SYSTEM: decode_ex_op1_sel = (funct3[2] == 1'b0 && funct3[1:0] != 2'b00) ? RS1_DATA : ZERO;
      default:         decode_ex_op1_sel = RS1_DATA;
    endcase

    unique case(opcode)
      S_OPCODE_OP,
      S_OPCODE_BRANCH,
      S_OPCODE_STORE:   decode_ex_op2_sel = RS2_DATA;
      S_OPCODE_AUIPC,
      S_OPCODE_LUI:     decode_ex_op2_sel = IMM_U;
      S_OPCODE_JAL,
      S_OPCODE_JALR:    decode_ex_op2_sel = NEXT_PC;
      default:          decode_ex_op2_sel = IMM_I;
    endcase

    unique case(funct3)
      3'b000:  decode_mem_size = MEM_ACCESS_BYTE;
      3'b001:  decode_mem_size = MEM_ACCESS_HALF;
      3'b100:  decode_mem_size = MEM_ACCESS_UBYTE;
      3'b101:  decode_mem_size = MEM_ACCESS_UHALF;
      default: decode_mem_size = MEM_ACCESS_WORD;
    endcase

    unique case(funct3)
      3'b000:  decode_mdu_operation = MDU_MUL;
      3'b001:  decode_mdu_operation = MDU_MULH;
      3'b010:  decode_mdu_operation = MDU_MULHSU;
      3'b011:  decode_mdu_operation = MDU_MULHU;
      3'b100:  decode_mdu_operation = MDU_DIV;
      3'b101:  decode_mdu_operation = MDU_DIVU;
      3'b110:  decode_mdu_operation = MDU_REM;
      default: decode_mdu_operation = MDU_REMU;
    endcase

    if(opcode[4:2] == 3'b110) begin
      case(opcode[1:0])
        2'b01:    d_jalr   = !(ill_last_bits || ill_fence);
        2'b11:    d_jal    = !(ill_last_bits);
        default:  d_branch = !(ill_last_bits || ill_branch);
      endcase
    end

  end


  ///////////////////
  // Register File //
  ///////////////////

  assign gpr_wr_en   = m_gpr_wr_en_i;
  assign gpr_wr_addr = m_gpr_wr_addr_i;
  assign gpr_wr_data = m_gpr_wr_data_i;

  assign r1_addr = f_instr_i[19:15];
  assign r2_addr = f_instr_i[24:20];
  assign rd_addr = f_instr_i[11:7];


  miriscv_gpr
  i_gpr
  (
    .clk_i      ( clk_i       ),
    .arstn_i    ( arstn_i     ),

    .wr_en_i    ( gpr_wr_en   ),
    .wr_addr_i  ( gpr_wr_addr ),
    .wr_data_i  ( gpr_wr_data ),

    .r1_addr_i  ( r1_addr     ),
    .r1_data_o  ( r1_data     ),
    .r2_addr_i  ( r2_addr     ),
    .r2_data_o  ( r2_data     )
  );


  //////////////////////////////
  // Immediate and signextend //
  //////////////////////////////

  miriscv_signextend
  #(
    .IN_WIDTH  ( 12   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_i
  (
    .data_i ( f_instr_i[31:20] ),
    .data_o ( imm_i            )
  );

  assign imm_u = {f_instr_i[31:12], 12'd0};

  miriscv_signextend
  #(
    .IN_WIDTH  ( 12   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_s
  (
    .data_i ( {f_instr_i[31:25], f_instr_i[11:7]} ),
    .data_o ( imm_s                               )
  );

  miriscv_signextend
  #(
    .IN_WIDTH  ( 13   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_b
  (
    .data_i ( {f_instr_i[31], f_instr_i[7], f_instr_i[30:25], f_instr_i[11:8], 1'b0} ),
    .data_o ( imm_b                                                                  )
  );

  miriscv_signextend
  #(
    .IN_WIDTH  ( 21   ),
    .OUT_WIDTH ( XLEN )
  )
  extend_imm_j
  (
    .data_i ( {f_instr_i[31], f_instr_i[19:12], f_instr_i[20], f_instr_i[30:21], 1'b0} ),
    .data_o ( imm_j                                                                    )
  );


  //////////////
  // Datapath //
  //////////////

  assign pre_op1 = ( decode_ex_op1_sel == ZERO )       ? {XLEN{1'b0}}
                 : ( decode_ex_op1_sel == CURRENT_PC ) ? f_current_pc_i
                                                       : r1_data;

  assign pre_op2 = ( ( opcode == S_OPCODE_OP ) || ( opcode == S_OPCODE_BRANCH ) || ( opcode == S_OPCODE_STORE ) ) ? r2_data
                    : ( ( opcode == S_OPCODE_AUIPC ) || ( opcode == S_OPCODE_LUI ) ) ? imm_u
                    : ( ( opcode == S_OPCODE_JAL ) || ( opcode == S_OPCODE_JALR ) )  ? f_next_pc_i
                                                                                     : imm_i;

  assign op1 = cu_m_bypass_op1_i ? m_bypass_data_i
                                 : cu_e_bypass_op1_i ? e_d_alu_result_i
                                                     : pre_op1;
  assign op2 = cu_m_bypass_op2_i ? m_bypass_data_i
                                 : cu_e_bypass_op2_i ? e_d_alu_result_i
                                                     : pre_op2;

  assign decode_mem_data     = op2;
  assign decode_mem_addr_imm = (opcode == S_OPCODE_STORE) ? imm_s : imm_i;
  assign decode_mem_addr     = op1 + decode_mem_addr_imm;


  // precompute PC values in case of jump
  assign jalr_pc   = {decode_mem_addr[XLEN-1:1], 1'b0};
  assign branch_pc = f_current_pc_i + imm_b;
  assign jal_pc    = f_current_pc_i + imm_j;

  assign d_target_pc = d_jalr ? jalr_pc : branch_pc;

  // Deny E-stage bypass for MUL, LOAD, and CSR instructions (CSR is read in stage M)
  assign d_cu_e_bps_deny_next = ( (opcode == S_OPCODE_OP) && (funct7 == 7'd1) && !funct3[2] )
                             || (opcode == S_OPCODE_LOAD)
                             || decode_csr_en;

  assign f_cu_m_bps_deny_o = ( e_gpr_src_sel_i == LSU_DATA );

  ///////////////////////
  // Pipeline register //
  ///////////////////////

  assign f_handshake = f_valid_i & ~cu_stall_f_i;

  always_ff @(posedge clk_i or negedge arstn_i) begin
    if (~arstn_i) begin
      d_valid_ff     <= '0;
      d_csr_we_ff    <= '0;
      d_mret_ff      <= '0;
      d_exception_ff <= '0;
    end
    else if (cu_kill_d_i) begin
      d_valid_ff     <= '0;
      d_csr_we_ff    <= '0;
      d_mret_ff      <= '0;
      d_exception_ff <= '0;
    end
    else if (~cu_stall_d_i) begin
      d_valid_ff     <= f_handshake;
      if (f_handshake) begin
        d_csr_we_ff    <= decode_csr_en;
        d_mret_ff      <= d_mret;
        d_exception_ff <= decode_exception;
      end
    end
  end


  always_ff @(posedge clk_i) begin
    if (f_handshake & ~cu_stall_d_i) begin
      d_op1_ff           <= op1;
      d_op2_ff           <= op2;

      d_alu_operation_ff <= decode_alu_operation;
      d_mdu_req_ff       <= decode_ex_mdu_req;
      d_mdu_operation_ff <= decode_mdu_operation;

      d_mem_req_ff       <= decode_mem_req;
      d_mem_we_ff        <= decode_mem_we;
      d_mem_size_ff      <= decode_mem_size;
      d_mem_addr_ff      <= decode_mem_addr;
      d_mem_data_ff      <= decode_mem_data;

      d_gpr_wr_en_ff     <= decode_wb_we;
      d_gpr_wr_addr_ff   <= rd_addr;
      d_gpr_src_sel_ff   <= decode_wb_src_sel;

      d_branch_ff        <= d_branch;
      d_jal_ff           <= d_jal;
      d_jalr_ff          <= d_jalr;
      d_target_pc_ff     <= d_target_pc;
      d_current_pc_ff    <= f_current_pc_i;
      d_next_pc_ff       <= f_next_pc_i;
      d_prediction_ff    <= f_prediction_i | d_jal | d_jalr; // All instructions are "predicted" as not taken
      d_br_j_taken_ff    <= d_jal | d_jalr;

      d_csr_op_ff        <= decode_csr_op;
      d_csr_addr_ff      <= decode_csr_addr;
      d_csr_imm_ff       <= decode_csr_imm;
      d_ecause_ff        <= decode_ecause;

      d_cu_e_bps_deny_ff <= d_cu_e_bps_deny_next;

    end
  end

  assign d_force_f_o       = d_jalr_ff & d_valid_ff;
  assign d_force_pc_o      = d_target_pc_ff;

  assign d_valid_o         = d_valid_ff;

  assign d_op1_o           = d_op1_ff;
  assign d_op2_o           = d_op2_ff;

  assign d_alu_operation_o = d_alu_operation_ff;
  assign d_mdu_req_o       = d_mdu_req_ff;
  assign d_mdu_operation_o = d_mdu_operation_ff;

  assign d_mem_req_o       = d_mem_req_ff;
  assign d_mem_we_o        = d_mem_we_ff;
  assign d_mem_size_o      = d_mem_size_ff;
  assign d_mem_addr_o      = d_mem_addr_ff;
  assign d_mem_data_o      = d_mem_data_ff;

  assign d_gpr_wr_en_o     = d_gpr_wr_en_ff;
  assign d_gpr_wr_addr_o   = d_gpr_wr_addr_ff;
  assign d_gpr_src_sel_o   = d_gpr_src_sel_ff;

  assign d_branch_o        = d_branch_ff;
  assign d_jal_o           = d_jal_ff;
  assign d_jalr_o          = d_jalr_ff;
  assign d_target_pc_o     = d_target_pc_ff;
  assign d_current_pc_o    = d_current_pc_ff;
  assign d_next_pc_o       = d_next_pc_ff;
  assign d_prediction_o    = d_prediction_ff;
  assign d_br_j_taken_o    = d_br_j_taken_ff;

  assign d_csr_we_o        = d_csr_we_ff;
  assign d_csr_op_o        = d_csr_op_ff;
  assign d_csr_addr_o      = d_csr_addr_ff;
  assign d_csr_imm_o       = d_csr_imm_ff;
  assign d_mret_o          = d_mret_ff;
  assign d_exception_o     = d_exception_ff;
  assign d_ecause_o        = d_ecause_ff;

  assign d_stall_req_o     = '0;

  assign f_cu_rs1_addr_o   = r1_addr;
  assign f_cu_rs1_req_o    = decode_rs1_re;

  assign f_cu_rs2_addr_o   = r2_addr;
  assign f_cu_rs2_req_o    = decode_rs2_re;

  assign d_cu_e_bps_deny_o = d_cu_e_bps_deny_ff;


  ////////////////////
  // RVFI interface //
  ////////////////////

  if (RVFI) begin
    always_ff @(posedge clk_i or negedge arstn_i) begin
      if(~arstn_i) begin
        d_rvfi_wb_we_o          <= '0;
        d_rvfi_wb_rd_addr_o     <= '0;
        d_rvfi_instr_o          <= '0;
        d_rvfi_rs1_addr_o       <= '0;
        d_rvfi_rs2_addr_o       <= '0;
        d_rvfi_op1_gpr_o        <= '0;
        d_rvfi_op2_gpr_o        <= '0;
        d_rvfi_rs1_rdata_o      <= '0;
        d_rvfi_rs2_rdata_o      <= '0;
        d_rvfi_current_pc_o     <= '0;
        d_rvfi_next_pc_o        <= '0;
        d_rvfi_valid_o          <= '0;
        d_rvfi_trap_o           <= '0;
        d_rvfi_intr_o           <= '0;
        d_rvfi_mem_req_o        <= '0;
        d_rvfi_mem_we_o         <= '0;
        d_rvfi_mem_size_o       <= '0;
        d_rvfi_mem_addr_o       <= '0;
        d_rvfi_mem_wdata_o      <= '0;
      end

      else if (cu_kill_d_i) begin
        d_rvfi_wb_we_o          <= '0;
        d_rvfi_wb_rd_addr_o     <= '0;
        d_rvfi_instr_o          <= '0;
        d_rvfi_rs1_addr_o       <= '0;
        d_rvfi_rs2_addr_o       <= '0;
        d_rvfi_op1_gpr_o        <= '0;
        d_rvfi_op2_gpr_o        <= '0;
        d_rvfi_rs1_rdata_o      <= '0;
        d_rvfi_rs2_rdata_o      <= '0;
        d_rvfi_current_pc_o     <= '0;
        d_rvfi_next_pc_o        <= '0;
        d_rvfi_valid_o          <= '0;
        d_rvfi_trap_o           <= '0;
        d_rvfi_intr_o           <= '0;
        d_rvfi_mem_req_o        <= '0;
        d_rvfi_mem_we_o         <= '0;
        d_rvfi_mem_size_o       <= '0;
        d_rvfi_mem_addr_o       <= '0;
        d_rvfi_mem_wdata_o      <= '0;
      end

      else if (~cu_stall_d_i) begin
        d_rvfi_wb_we_o          <= decode_wb_we;
        d_rvfi_wb_rd_addr_o     <= rd_addr;
        d_rvfi_instr_o          <= f_instr_i;
        d_rvfi_rs1_addr_o       <= r1_addr;
        d_rvfi_rs2_addr_o       <= r2_addr;
        d_rvfi_op1_gpr_o        <= decode_rs1_re;
        d_rvfi_op2_gpr_o        <= decode_rs2_re;
        d_rvfi_rs1_rdata_o      <= op1;
        d_rvfi_rs2_rdata_o      <= op2;
        d_rvfi_current_pc_o     <= f_current_pc_i;
        d_rvfi_next_pc_o        <= f_next_pc_i;
        d_rvfi_valid_o          <= f_handshake;
        d_rvfi_trap_o           <= decode_exception;
        d_rvfi_intr_o           <= '0;
        d_rvfi_mem_req_o        <= decode_mem_req;
        d_rvfi_mem_we_o         <= decode_mem_we;
        d_rvfi_mem_size_o       <= decode_mem_size;
        d_rvfi_mem_addr_o       <= decode_mem_addr;
        d_rvfi_mem_wdata_o      <= decode_mem_data;
      end

    end
  end
  else begin
    assign d_rvfi_wb_we_o          = '0;
    assign d_rvfi_wb_rd_addr_o     = '0;
    assign d_rvfi_instr_o          = '0;
    assign d_rvfi_rs1_addr_o       = '0;
    assign d_rvfi_rs2_addr_o       = '0;
    assign d_rvfi_op1_gpr_o        = '0;
    assign d_rvfi_op2_gpr_o        = '0;
    assign d_rvfi_rs1_rdata_o      = '0;
    assign d_rvfi_rs2_rdata_o      = '0;
    assign d_rvfi_current_pc_o     = '0;
    assign d_rvfi_next_pc_o        = '0;
    assign d_rvfi_valid_o          = '0;
    assign d_rvfi_trap_o           = '0;
    assign d_rvfi_intr_o           = '0;
    assign d_rvfi_mem_req_o        = '0;
    assign d_rvfi_mem_we_o         = '0;
    assign d_rvfi_mem_size_o       = '0;
    assign d_rvfi_mem_addr_o       = '0;
    assign d_rvfi_mem_wdata_o      = '0;
  end

endmodule