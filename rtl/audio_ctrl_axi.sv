// audio_ctrl_axi: audio controller re-hosted on a full AXI4 slave port.
//
// AXI4 (burst INCR/SINGLE, single outstanding) -> axi4_2_axi4lite converter -> the
// original axi4lite_slave CSR (copied unmodified). The audio core (DDS + FIFO + PWM)
// is the reference audio_ctrl datapath. Two sample sources feed the FIFO:
//   0) internal DDS (source_sel=0), as in the reference;
//   1) external stream (source_sel=1): AXI4 write beats in the SAMPLE window
//      [0x14..0x1F] push their [31:0] payload into the FIFO (one word per beat).
// IRQ and the SAMPLE window are intercepted on the internal AXI4-Lite bus so the
// reference axi4lite_slave RTL is left untouched.
module audio_ctrl_axi #(
  parameter logic [7:0] VERSION = 8'h01
)(
  input  wire        clk        ,
  input  wire        rst_n      ,

  // AXI4 slave (full profile)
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

  output wire        irq        ,
  output wire        aud_pwm    ,
  output wire        aud_en
);

  //-----------------------------------------------------------------//
  // Internal AXI4-Lite bus between converter (master) and CSR (slave)
  wire [7:0]  c_awaddr ;
  wire        c_awvalid;
  wire        c_awready;
  wire [31:0] c_wdata  ;
  wire        c_wvalid ;
  wire        c_wready ;
  wire [1:0]  c_bresp  ;
  wire        c_bvalid ;
  wire        c_bready ;
  wire [7:0]  c_araddr ;
  wire        c_arvalid;
  wire        c_arready;
  wire [31:0] c_rdata  ;
  wire [1:0]  c_rresp  ;
  wire        c_rvalid ;
  wire        c_rready ;

  // write handshake on the internal AXI4-Lite bus (per beat)
  wire lite_wr_hs = c_awvalid && c_awready && c_wvalid && c_wready;

  //-----------------------------------------------------------------//
  // Converter: AXI4 -> AXI4-Lite
  axi4_2_axi4lite conv (
    .clk            ( clk            ),
    .rst_n          ( rst_n          ),
    .s_axi_awid     ( s_axi_awid     ),
    .s_axi_awaddr   ( s_axi_awaddr   ),
    .s_axi_awlen    ( s_axi_awlen    ),
    .s_axi_awsize   ( s_axi_awsize   ),
    .s_axi_awburst  ( s_axi_awburst  ),
    .s_axi_awvalid  ( s_axi_awvalid  ),
    .s_axi_awready  ( s_axi_awready  ),
    .s_axi_wdata    ( s_axi_wdata    ),
    .s_axi_wstrb    ( s_axi_wstrb    ),
    .s_axi_wlast    ( s_axi_wlast    ),
    .s_axi_wvalid   ( s_axi_wvalid   ),
    .s_axi_wready   ( s_axi_wready   ),
    .s_axi_bid      ( s_axi_bid      ),
    .s_axi_bresp    ( s_axi_bresp    ),
    .s_axi_bvalid   ( s_axi_bvalid   ),
    .s_axi_bready   ( s_axi_bready   ),
    .s_axi_arid     ( s_axi_arid     ),
    .s_axi_araddr   ( s_axi_araddr   ),
    .s_axi_arlen    ( s_axi_arlen    ),
    .s_axi_arsize   ( s_axi_arsize   ),
    .s_axi_arburst  ( s_axi_arburst  ),
    .s_axi_arvalid  ( s_axi_arvalid  ),
    .s_axi_arready  ( s_axi_arready  ),
    .s_axi_rdata    ( s_axi_rdata    ),
    .s_axi_rresp    ( s_axi_rresp    ),
    .s_axi_rid      ( s_axi_rid      ),
    .s_axi_rlast    ( s_axi_rlast    ),
    .s_axi_rvalid   ( s_axi_rvalid   ),
    .s_axi_rready   ( s_axi_rready   ),
    .m_axi_awaddr   ( c_awaddr   ),
    .m_axi_awvalid  ( c_awvalid  ),
    .m_axi_awready  ( c_awready  ),
    .m_axi_wdata    ( c_wdata    ),
    .m_axi_wvalid   ( c_wvalid   ),
    .m_axi_wready   ( c_wready   ),
    .m_axi_bresp    ( c_bresp    ),
    .m_axi_bvalid   ( c_bvalid   ),
    .m_axi_bready   ( c_bready   ),
    .m_axi_araddr   ( c_araddr   ),
    .m_axi_arvalid  ( c_arvalid  ),
    .m_axi_arready  ( c_arready  ),
    .m_axi_rdata    ( c_rdata    ),
    .m_axi_rresp    ( c_rresp   ),
    .m_axi_rvalid   ( c_rvalid   ),
    .m_axi_rready   ( c_rready   ),
    .irq            (            )
  );

  //-----------------------------------------------------------------//
  // CSR decode
  logic ctrl_play;
  logic [3:0] ctrl_volume;
  logic ctrl_mute;
  logic [2:0] src_octave_sel;
  logic src_source_sel;

  wire [15:0] fifo_count;
  wire [1:0]  c_bid_u;   // unused

  axi4lite_slave #(
    .VERSION ( VERSION )
  ) csr (
    .clk            ( clk            ),
    .rst_n          ( rst_n          ),
    .s_axi_awaddr   ( c_awaddr   ),
    .s_axi_awvalid  ( c_awvalid  ),
    .s_axi_awready  ( c_awready  ),
    .s_axi_wdata    ( c_wdata    ),
    .s_axi_wvalid   ( c_wvalid   ),
    .s_axi_wready   ( c_wready   ),
    .s_axi_bresp    ( c_bresp    ),
    .s_axi_bvalid   ( c_bvalid   ),
    .s_axi_bready   ( c_bready   ),
    .s_axi_araddr   ( c_araddr   ),
    .s_axi_arvalid  ( c_arvalid  ),
    .s_axi_arready  ( c_arready  ),
    .s_axi_rdata    ( c_rdata    ),
    .s_axi_rresp    ( c_rresp    ),
    .s_axi_rvalid   ( c_rvalid   ),
    .s_axi_rready   ( c_rready   ),
    .fifo_count     ( fifo_count ),
    .ctrl_play      ( ctrl_play  ),
    .ctrl_volume    ( ctrl_volume),
    .ctrl_mute      ( ctrl_mute  ),
    .src_octave_sel ( src_octave_sel ),
    .src_source_sel ( src_source_sel )
  );

  //-----------------------------------------------------------------//
  // IRQ (IRQ_EN 0x08, IRQ_ACK 0x0C) and SAMPLE window interception.
  // These live above the reference CSR on the internal bus (unmapped there).
  logic irq_en;
  logic irq_latch;

  wire irq_en_wr  = lite_wr_hs && (c_awaddr == 8'h08);
  wire irq_ack_wr = lite_wr_hs && (c_awaddr == 8'h0C);
  // SAMPLE stream window: any aligned word write in [0x14..0x7F] while source_sel=1
  // pushes the payload into the FIFO (one word per beat). Reserved reads in this
  // range still return 0 via the reference CSR.
  wire smp_wr     = lite_wr_hs && (c_awaddr >= 8'h14) && (c_awaddr <= 8'h7F);

  reg [15:0] count_mirror;     // STATUS fifo_count mirror (reference recompute)
  wire       do_write;
  wire       do_read;

  wire fifo_full;
  wire fifo_wr_en;
  wire [31:0] fifo_wr_data;
  wire fifo_empty;
  wire [31:0] fifo_rd_data;
  wire fifo_rd_en;

  // fifo count semantics mirror the reference audio_ctrl
  assign do_write = fifo_wr_en && !fifo_full;
  assign do_read  = fifo_rd_en && !fifo_empty;

  // IRQ event: FIFO high-watermark crossing (rising edge latched). ACK clears
  // the latch until the FIFO drops below the threshold and crosses it again.
  wire [15:0] irq_thr = 16'd128;
  wire irq_event = (count_mirror >= irq_thr);
  reg  irq_ev_d;      // delayed event (for rising-edge detect)

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      irq_en     <= 1'b0;
      irq_latch  <= 1'b0;
      irq_ev_d   <= 1'b0;
    end
    else begin
      irq_ev_d <= irq_event;
      if (irq_ack_wr) begin
        irq_latch <= 1'b0;
      end
      else if (irq_en && irq_event && !irq_ev_d) begin
        irq_latch <= 1'b1;
      end
      if (irq_en_wr) irq_en <= c_wdata[0];
    end
  end

  assign irq = irq_latch;

  //-----------------------------------------------------------------//
  // Audio datapath (reference: DDS + volume + FIFO + PWM)
  wire [15:0] dds_sample;
  wire        dds_valid;
  wire        dds_ready;
  wire [15:0] sample;

  dds_sine dds_sine_inst (
    .clk        ( clk            ),
    .rst_n      ( rst_n          ),
    .octave_sel ( src_octave_sel ),
    .sample     ( dds_sample     ),
    .valid      ( dds_valid      ),
    .ready      ( dds_ready      )
  );

  // source_sel=0 -> DDS; source_sel=1 -> silence placeholder (ext stream feeds FIFO)
  assign sample = src_source_sel ? 16'd0 : dds_sample;

  // volume/format (reference, signed arithmetic before ^0x8000)
  wire [19:0] vol_mult      = $signed( sample ) * $signed( {1'b0, ctrl_volume} );
  wire [15:0] sample_scaled = ctrl_mute ? 16'd0 : vol_mult[19:4];
  wire [15:0] sample_u16    = sample_scaled ^ 16'h8000;

  // FIFO write gating: DDS path active when source_sel=0; ext stream when =1.
  assign dds_ready = !src_source_sel && ctrl_play && !fifo_full;
  wire ext_push    = src_source_sel && ctrl_play && smp_wr && !fifo_full;

  assign fifo_wr_en = (dds_ready) || ext_push;
  assign fifo_wr_data = ext_push ? {16'b0, c_wdata[15:0]} : {16'b0, sample_u16};

  fifo #(
    .DATA_WIDTH ( 32 ),
    .DEPTH      ( 256),
    .ADDR_WIDTH ( 8  )
  ) fifo_inst (
    .clk     ( clk            ),
    .rst_n   ( rst_n          ),
    .wr_data ( fifo_wr_data   ),
    .wr_en   ( fifo_wr_en     ),
    .full    ( fifo_full      ),
    .rd_data ( fifo_rd_data   ),
    .rd_en   ( fifo_rd_en     ),
    .empty   ( fifo_empty     )
  );

  pwm #(
    .FIFO_DATA_WIDTH ( 32 ),
    .SAMPLE_WIDTH    ( 16 ),
    .PWM_WIDTH       ( 10 )
  ) pwm_inst (
    .clk          ( clk            ),
    .rst_n        ( rst_n          ),
    .aud_pwm      ( aud_pwm        ),
    .aud_en       ( aud_en         ),
    .fifo_rd_data ( fifo_rd_data   ),
    .fifo_rd_en   ( fifo_rd_en     ),
    .fifo_empty   ( fifo_empty     )
  );

  // STATUS fifo_count mirror (reference recompute, kept outside fifo.sv)
  always_ff @( posedge clk or negedge rst_n ) begin
    if ( !rst_n )
      count_mirror <= 16'd0;
    else begin
      case ( {do_write, do_read} )
        2'b10:   count_mirror <= count_mirror + 16'd1;
        2'b01:   count_mirror <= count_mirror - 16'd1;
        default: count_mirror <= count_mirror;
      endcase
    end
  end

  assign fifo_count = count_mirror;

endmodule