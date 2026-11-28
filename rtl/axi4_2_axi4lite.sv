// AXI4 (full: burst INCR/SINGLE, single outstanding slot) -> AXI4-Lite converter.
// Behaviour: accepts a single AXI4 burst into an internal word queue (depth 16),
// then decomposes it word-by-word into the latched-write / latched-read protocol
// of axi4lite_slave. Responses aggregate word-level SLVERR. Read path slices a
// read burst word-by-word and streams the R channel with rlast on the last beat.
//
// Supported subset (plan §1.3):
//   - bursts INCR (2'b01) and SINGLE (2'b00), len = 0..15, size = 2 (4 B)
//   - 32-bit address, CSR decoded on addr[7:0], words step +4 B
//   - single outstanding write burst and single outstanding read burst (depth 1)
//   - SLVERR when base unaligned, any word addr >= 0x80, or unsupported burst/size
//
// Handshake robustness: the converter holds AW/W or AR beat-valid until the slave
// actually asserts BVALID/RVALID (its latched ack), instead of racing on the
// combinational AWREADY/ARREADY at the same edge.
module axi4_2_axi4lite (
  input  wire        clk        ,
  input  wire        rst_n      ,

  // AXI4 slave
  input  wire [3:0]  s_axi_awid    ,
  input  wire [31:0] s_axi_awaddr  ,
  input  wire [7:0]  s_axi_awlen   ,
  input  wire [2:0]  s_axi_awsize  ,
  input  wire [1:0]  s_axi_awburst ,
  input  wire        s_axi_awvalid ,
  output wire        s_axi_awready ,
  input  wire [31:0] s_axi_wdata   ,
  input  wire [3:0]  s_axi_wstrb   ,
  input  wire        s_axi_wlast   ,
  input  wire        s_axi_wvalid  ,
  output wire        s_axi_wready  ,
  output wire [3:0]  s_axi_bid     ,
  output wire [1:0]  s_axi_bresp   ,
  output wire        s_axi_bvalid  ,
  input  wire        s_axi_bready  ,

  input  wire [3:0]  s_axi_arid    ,
  input  wire [31:0] s_axi_araddr  ,
  input  wire [7:0]  s_axi_arlen   ,
  input  wire [2:0]  s_axi_arsize  ,
  input  wire [1:0]  s_axi_arburst ,
  input  wire        s_axi_arvalid ,
  output wire        s_axi_arready ,
  output wire [31:0] s_axi_rdata   ,
  output wire [1:0]  s_axi_rresp   ,
  output wire [3:0]  s_axi_rid     ,
  output wire        s_axi_rlast   ,
  output wire        s_axi_rvalid  ,
  input  wire        s_axi_rready  ,

  // AXI4-Lite (to axi4lite_slave)
  output reg  [7:0]  m_axi_awaddr  ,
  output reg         m_axi_awvalid ,
  input  wire        m_axi_awready ,
  output reg  [31:0] m_axi_wdata   ,
  output reg         m_axi_wvalid  ,
  input  wire        m_axi_wready  ,
  input  wire [1:0]  m_axi_bresp   ,
  input  wire        m_axi_bvalid  ,
  output reg         m_axi_bready  ,
  output reg  [7:0]  m_axi_araddr  ,
  output reg         m_axi_arvalid ,
  input  wire        m_axi_arready ,
  input  wire [31:0] m_axi_rdata   ,
  input  wire [1:0]  m_axi_rresp   ,
  input  wire        m_axi_rvalid  ,
  output reg         m_axi_rready  ,

  output wire        irq
);

  localparam OKAY   = 2'b00;
  localparam SLVERR = 2'b10;
  localparam SZ4    = 3'b010;

  function automatic [31:0] word_addr(input [31:0] base, input [7:0] idx);
    word_addr = base + ({24'b0, idx} << 2);
  endfunction

  //=================================================================//
  //                 WRITE PATH  (AW+W -> queue -> word-at-a-time)
  //=================================================================//
  localparam W_IDLE = 2'd0;
  localparam WEX_AW = 2'd1;
  localparam W_RESP = 2'd2;
  reg [1:0]  wstate;

  reg [31:0] w_base;
  reg [7:0]  w_len;
  reg [3:0]  w_id;
  reg [4:0]  w_count;      // words accepted into queue (0..16)
  reg [7:0]  w_idx;        // execution progress
  reg        w_slverr;     // aggregated SLVERR for the burst
  reg        w_go;         // burst fully queued, execution pending
  reg        w_invalid_l;  // latched invalid/SLVERR verdict
  reg        w_aw_rcvd;    // address transaction captured, accepting data
  reg [31:0] w_queue [0:15];

  wire w_queue_full = (w_count == (w_len + 8'd1));
  wire w_invalid    = (s_axi_awaddr[1:0] != 2'b00) ||
                      (s_axi_awsize != SZ4) ||
                      (s_axi_awlen > 8'd15) ||
                      (s_axi_awburst != 2'b01 && s_axi_awburst != 2'b00);
  wire w_overflow   = (s_axi_awaddr >= 32'h80) ||
                      (word_addr(s_axi_awaddr, s_axi_awlen) >= 32'h80);

  assign s_axi_awready = (wstate == W_IDLE);
  assign s_axi_wready  = (wstate == W_IDLE) && !w_queue_full;
  assign s_axi_bvalid  = (wstate == W_RESP);
  assign s_axi_bresp   = w_slverr ? SLVERR : OKAY;
  assign s_axi_bid     = w_id;

  wire wex_b_ok = (wstate == WEX_AW) && (m_axi_bvalid && m_axi_bready);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wstate        <= W_IDLE;
      w_base        <= 32'd0;
      w_len         <= 8'd0;
      w_id          <= 4'd0;
      w_count       <= 4'd0;
      w_idx         <= 8'd0;
      w_slverr      <= 1'b0;
      w_go          <= 1'b0;
      w_invalid_l   <= 1'b0;
      w_aw_rcvd     <= 1'b0;
      m_axi_awaddr  <= 8'd0;
      m_axi_awvalid <= 1'b0;
      m_axi_wdata   <= 32'd0;
      m_axi_wvalid  <= 1'b0;
      m_axi_bready  <= 1'b1;
    end
    else begin
      case (wstate)
        W_IDLE: begin
          m_axi_awvalid <= 1'b0;
          m_axi_wvalid  <= 1'b0;
          if (s_axi_awvalid && s_axi_awready) begin
            w_aw_rcvd    <= 1'b1;
            w_base       <= s_axi_awaddr;
            w_len        <= s_axi_awlen;
            w_id         <= s_axi_awid;
            w_invalid_l  <= w_invalid || w_overflow;
            w_slverr     <= 1'b0;
            w_count      <= 4'd0;
            w_idx        <= 8'd0;
          end
          if (s_axi_wvalid && s_axi_wready) begin
            w_queue[w_count] <= s_axi_wdata;
            w_count          <= w_count + 4'd1;
          end
          if (w_aw_rcvd && w_queue_full) begin
            w_aw_rcvd <= 1'b0;
            w_go      <= 1'b1;
            w_slverr  <= w_slverr | w_invalid_l;
            wstate    <= WEX_AW;
          end
        end

        WEX_AW: begin
          // drive one axi4lite word write and hold until slave acks with BVALID
          m_axi_awaddr  <= w_base[7:0] + (w_idx[3:0] << 2);
          m_axi_awvalid <= 1'b1;
          m_axi_wdata   <= w_queue[w_idx[3:0]];
          m_axi_wvalid  <= 1'b1;
          if (wex_b_ok) begin
            m_axi_awvalid <= 1'b0;
            m_axi_wvalid  <= 1'b0;
            if (m_axi_bresp[1]) w_slverr <= 1'b1;
            if (w_idx == w_len) begin
              w_go   <= 1'b0;
              wstate <= W_RESP;
            end
            else begin
              w_idx  <= w_idx + 8'd1;
              // stay in WEX_AW for the next word (drop valid only momentarily)
            end
          end
        end

        W_RESP: begin
          m_axi_awvalid <= 1'b0;
          m_axi_wvalid  <= 1'b0;
          if (s_axi_bvalid && s_axi_bready) begin
            wstate  <= W_IDLE;
            w_count <= 4'd0;
          end
        end

        default: wstate <= W_IDLE;
      endcase
    end
  end

  //=================================================================//
  //                     READ PATH (AR -> R stream)
  //=================================================================//
  localparam R_IDLE  = 2'd0;
  localparam R_ISSUE = 2'd1;
  localparam R_PRES  = 2'd2;
  localparam R_BAD   = 2'd3;
  reg [1:0] rstate;

  reg [31:0] r_base;
  reg [7:0]  r_len;
  reg [3:0]  r_id;
  reg [7:0]  r_idx;
  reg [31:0] r_data_l;    // latched read data from the slave
  reg        r_bad;

  wire r_invalid = (s_axi_araddr[1:0] != 2'b00) ||
                   (s_axi_arsize != SZ4) ||
                   (s_axi_arlen > 8'd15) ||
                   (s_axi_arburst != 2'b01 && s_axi_arburst != 2'b00);
  wire r_overflow = (s_axi_araddr >= 32'h80) ||
                    (word_addr(s_axi_araddr, s_axi_arlen) >= 32'h80);

  assign s_axi_arready = (rstate == R_IDLE);
  assign s_axi_rid     = r_id;
  assign s_axi_rlast   = (r_idx == r_len);
  assign s_axi_rvalid  = (rstate == R_PRES) || (rstate == R_BAD);
  assign s_axi_rdata   = (rstate == R_BAD) ? 32'd0 : r_data_l;
  assign s_axi_rresp   = (rstate == R_BAD) ? SLVERR : OKAY;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rstate        <= R_IDLE;
      r_base        <= 32'd0;
      r_len         <= 8'd0;
      r_id          <= 4'd0;
      r_idx         <= 8'd0;
      r_data_l      <= 32'd0;
      r_bad         <= 1'b0;
      m_axi_araddr  <= 8'd0;
      m_axi_arvalid <= 1'b0;
      m_axi_rready  <= 1'b1;
    end
    else begin
      case (rstate)
        R_IDLE: begin
          m_axi_arvalid <= 1'b0;
          if (s_axi_arvalid && s_axi_arready) begin
            r_base <= s_axi_araddr;
            r_len  <= s_axi_arlen;
            r_id   <= s_axi_arid;
            r_bad  <= r_invalid || r_overflow;
            r_idx  <= 8'd0;
            rstate <= (r_invalid || r_overflow) ? R_BAD : R_ISSUE;
          end
        end
        R_ISSUE: begin
          // hold AR until the slave latches and returns RVALID
          m_axi_araddr  <= r_base[7:0] + (r_idx[3:0] << 2);
          m_axi_arvalid <= 1'b1;
          if (m_axi_rvalid) begin
            r_data_l      <= m_axi_rdata;
            m_axi_arvalid <= 1'b0;
            rstate        <= R_PRES;
          end
        end
        R_PRES: begin
          // present the word on the AXI R channel, wait for rready
          if (s_axi_rready) begin
            if (r_idx == r_len) rstate <= R_IDLE;
            else begin
              r_idx  <= r_idx + 8'd1;
              rstate <= R_ISSUE;
            end
          end
        end
        R_BAD: begin
          // stream SLVERR words directly (no lite access)
          if (s_axi_rready) begin
            if (r_idx == r_len) rstate <= R_IDLE;
            else                r_idx  <= r_idx + 8'd1;
          end
        end
        default: rstate <= R_IDLE;
      endcase
    end
  end

  assign irq = 1'b0;

endmodule