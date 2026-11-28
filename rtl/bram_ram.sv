`timescale 1ns / 1ps

module bram_ram
#(
  parameter RAM_SIZE_BYTES = 409600, // 400 КБ, должно быть кратно 4
  parameter INIT_FILE      = ""
) (
  input  logic        clk_i,
  input  logic        arstn_i,

  // Порт 1 (чтение + запись, аналог data-интерфейса ядра)
  input  logic        req_i,
  input  logic        we_i,
  input  logic [3:0]  be_i,
  input  logic [31:0] addr_i,
  input  logic [31:0] wdata_i,
  output logic        rvalid_o,
  output logic [31:0] rdata_o,

  // Порт 2 (только чтение, аналог instr-интерфейса ядра)
  input  logic        req2_i,
  input  logic [31:0] addr2_i,
  output logic        rvalid2_o,
  output logic [31:0] rdata2_o
);

  localparam int RAM_SIZE_WORDS = RAM_SIZE_BYTES / 4;

  // Валидность параметра: размер кратен 4
  initial begin
    if (RAM_SIZE_BYTES % 4 != 0) begin
      $error("bram_ram: RAM_SIZE_BYTES=%0d не кратен 4", RAM_SIZE_BYTES);
      $fatal;
    end
  end

  logic [31:0] mem [0:RAM_SIZE_WORDS-1];

  logic        rvalid_ff;
  logic [31:0] rdata_ff;
  logic        rvalid2_ff;
  logic [31:0] rdata2_ff;

  integer f;
  integer idx;

  initial begin
    if (INIT_FILE != "") begin
      $readmemh(INIT_FILE, mem);
    end else begin
      for (idx = 0; idx < RAM_SIZE_WORDS; idx = idx + 1)
        mem[idx] = {32{1'b0}};
    end
  end

  // Write port 1 + read-first (чтение старого значения до записи)
  // Примечание: word index 0..102399 (400К) требует 17 бит = addr[18:2]
  always_ff @(posedge clk_i) begin
    if (req_i && we_i && be_i[0])
      mem[addr_i[18:2]][7:0]   <= wdata_i[7:0];
    if (req_i && we_i && be_i[1])
      mem[addr_i[18:2]][15:8]  <= wdata_i[15:8];
    if (req_i && we_i && be_i[2])
      mem[addr_i[18:2]][23:16] <= wdata_i[23:16];
    if (req_i && we_i && be_i[3])
      mem[addr_i[18:2]][31:24] <= wdata_i[31:24];
  end

  always_ff @(posedge clk_i or negedge arstn_i) begin
    if (~arstn_i)
      rvalid_ff <= '0;
    else
      rvalid_ff <= req_i;
  end

  always_ff @(posedge clk_i) begin
    rdata_ff <= mem[addr_i[18:2]];
  end

  always_ff @(posedge clk_i or negedge arstn_i) begin
    if (~arstn_i)
      rvalid2_ff <= '0;
    else
      rvalid2_ff <= req2_i;
  end

  always_ff @(posedge clk_i) begin
    rdata2_ff <= mem[addr2_i[18:2]];
  end

  assign rvalid_o  = rvalid_ff;
  assign rdata_o   = rdata_ff;
  assign rvalid2_o = rvalid2_ff;
  assign rdata2_o  = rdata2_ff;

endmodule