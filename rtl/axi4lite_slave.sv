// AXI4-Lite slave: register file for audio_ctrl (address map sec. 3.4 of plan).
// Single clock domain (clk_audio). One transaction at a time, no outstanding:
//   WRITE: AW+W accepted in the same cycle, B asserted on the following cycle.
//   READ : AR accepted, R asserted on the following cycle.
// Responses: OKAY(0) for aligned addresses 0x00..0x7F (reserved read 0, write ignored),
//            SLVERR(2) for unaligned addr[1:0]!=0 or addr>=0x80.
module axi4lite_slave #(
  parameter logic [7:0] VERSION = 8'h01
)(
  input  wire        clk           ,
  input  wire        rst_n         ,

  input  wire [7:0]  s_axi_awaddr  ,
  input  wire        s_axi_awvalid ,
  output wire        s_axi_awready ,
  input  wire [31:0] s_axi_wdata   ,
  input  wire        s_axi_wvalid  ,
  output wire        s_axi_wready  ,
  output wire [1:0]  s_axi_bresp   ,
  output wire        s_axi_bvalid  ,
  input  wire        s_axi_bready  ,

  input  wire [7:0]  s_axi_araddr  ,
  input  wire        s_axi_arvalid ,
  output wire        s_axi_arready ,
  output wire [31:0] s_axi_rdata   ,
  output wire [1:0]  s_axi_rresp   ,
  output wire        s_axi_rvalid  ,
  input  wire        s_axi_rready  ,

  input  wire [15:0] fifo_count    ,

  output wire        ctrl_play     ,
  output wire [3:0]  ctrl_volume   ,
  output wire        ctrl_mute     ,
  output wire [2:0]  src_octave_sel,
  output wire        src_source_sel
);

  localparam OKAY   = 2'b00;
  localparam SLVERR = 2'b10;

  localparam A_REG_CTRL    = 8'h00;
  localparam A_REG_STATUS  = 8'h04;
  localparam A_REG_SRC_CFG = 8'h10;

  logic [1:0] state;
  localparam S_IDLE    = 2'd0;
  localparam S_WBVALID = 2'd1;
  localparam S_RDATA   = 2'd2;

  logic       wr_ok;   // latched, decides B response
  logic       rd_ok;   // latched, decides R response

  reg        ctrl_play_r;
  reg [3:0]  ctrl_volume_r;
  reg        ctrl_mute_r;
  reg [2:0]  src_octave_sel_r;
  reg        src_source_sel_r;

  // OKAY iff aligned and within the mapped 0x00..0x7F window.
  wire aw_ok = ( s_axi_awaddr[1:0] == 2'b00 ) && ( s_axi_awaddr < 8'h80 );
  wire ar_ok = ( s_axi_araddr[1:0] == 2'b00 ) && ( s_axi_araddr < 8'h80 );

  //--------------- Control registers ------------------------------//
  always_ff @( posedge clk or negedge rst_n ) begin
    if ( !rst_n ) begin
      ctrl_play_r       <= 1'b1;
      ctrl_volume_r     <= 4'd8;
      ctrl_mute_r       <= 1'b0;
      src_octave_sel_r  <= 3'd3;
      src_source_sel_r  <= 1'b0;
    end
    else if ( (state == S_IDLE) && s_axi_awvalid && s_axi_wvalid ) begin
      if ( aw_ok ) begin
        case ( s_axi_awaddr )
          A_REG_CTRL: begin
            ctrl_play_r      <= s_axi_wdata[0];
            ctrl_volume_r    <= s_axi_wdata[3:0];
            ctrl_mute_r      <= s_axi_wdata[8];
          end
          A_REG_SRC_CFG: begin
            src_octave_sel_r <= s_axi_wdata[2:0];
            src_source_sel_r <= s_axi_wdata[3];
          end
          default: ;
        endcase
      end
    end
  end

  assign ctrl_play      = ctrl_play_r;
  assign ctrl_volume    = ctrl_volume_r;
  assign ctrl_mute      = ctrl_mute_r;
  assign src_octave_sel = src_octave_sel_r;
  assign src_source_sel = src_source_sel_r;

  //--------------- Write handshake --------------------------------//
  assign s_axi_awready = ( state == S_IDLE ) && s_axi_wvalid;
  assign s_axi_wready  = ( state == S_IDLE ) && s_axi_awvalid;
  assign s_axi_bvalid  = ( state == S_WBVALID );
  assign s_axi_bresp   = wr_ok ? OKAY : SLVERR;

  //--------------- Read handshake ---------------------------------//
  assign s_axi_arready = ( state == S_IDLE ) && !s_axi_awvalid;
  assign s_axi_rvalid  = ( state == S_RDATA );
  assign s_axi_rresp   = rd_ok ? OKAY : SLVERR;

  //--------------- Read data mux -----------------------------------//
  logic [31:0] status_reg;
  assign status_reg = { VERSION, 8'h00, fifo_count };

  logic [31:0] rd_mux;
  always_comb begin
    rd_mux = 32'd0;
    if ( ar_ok ) begin
      case ( s_axi_araddr )
        A_REG_CTRL:    rd_mux = { 23'd0, ctrl_mute_r, 4'd0, ctrl_volume_r[3:1], ctrl_play_r };
        A_REG_STATUS:  rd_mux = status_reg;
        A_REG_SRC_CFG: rd_mux = { 28'd0, src_source_sel_r, src_octave_sel_r };
        default:       rd_mux = 32'd0;
      endcase
    end
  end

  assign s_axi_rdata = rd_mux;

  //--------------- FSM ---------------------------------------------//
  always_ff @( posedge clk or negedge rst_n ) begin
    if ( !rst_n ) begin
      state <= S_IDLE;
      wr_ok <= 1'b0;
      rd_ok <= 1'b0;
    end
    else begin
      case ( state )
        S_IDLE: begin
          if ( s_axi_arvalid && !s_axi_awvalid ) begin
            rd_ok <= ar_ok;
            state <= S_RDATA;
          end
          else if ( s_axi_awvalid && s_axi_wvalid ) begin
            wr_ok <= aw_ok;
            state <= S_WBVALID;
          end
        end
        S_WBVALID: begin
          if ( s_axi_bready ) state <= S_IDLE;
        end
        S_RDATA: begin
          if ( s_axi_rready ) state <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end

endmodule