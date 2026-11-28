`timescale 1ns/1ps
// AXI4 (full profile) slave for the VGA frame controller.
// One transaction in flight at a time. Full write-burst (AWLEN<=255), single-beat
// read. Writes back-pressured when the frame FIFO is full (no data loss).
//
// Address map (32-bit a; a[16:0] decoded):
//   0x00000 CTRL    (R/W): [0]=enable, [8]=commit; others zero
//   0x00004 STATUS  (R)  : [0]=frame_ready, [1]=busy, [2]=alloc_page,
//                          [3]=read_page, [21:6]=pixels_written
//   0x00008 VERSION (R)  : 0x00000002
//   0x10000..0x1F9FF(W)  : frame window, 1 pixel/word, px=wdata[7:0]
//                          (8-bit pixel {R[3:0],G[1:0],B[1:0]})
//
// OKAY for aligned ctrl/status/version and in-window frame; SLVERR otherwise.
// Frame-window reads are not supported (SLVERR).
//
// Cross-domain (plan.md §4): commit_req/commit_ack 2FF handshake; status
// observables 2FF-synced into ACLK; frame beats pushed to an async FIFO.
module vga_axi_slave #(
  parameter logic [31:0] VERSION = 32'h0000_0002
)(
  input  wire        aclk       ,
  input  wire        areset_n   ,

  input  wire [31:0] s_axi_awaddr ,
  input  wire [ 2:0] s_axi_awsize ,
  input  wire [ 7:0] s_axi_awlen  ,
  input  wire [ 1:0] s_axi_awburst,
  input  wire        s_axi_awvalid,
  output wire        s_axi_awready,
  input  wire [31:0] s_axi_wdata  ,
  input  wire [ 3:0] s_axi_wstrb  ,
  input  wire        s_axi_wlast  ,
  input  wire        s_axi_wvalid ,
  output wire        s_axi_wready ,
  output wire [ 1:0] s_axi_bresp  ,
  output wire        s_axi_bvalid ,
  input  wire        s_axi_bready ,
  input  wire [31:0] s_axi_araddr ,
  input  wire [ 2:0] s_axi_arsize ,
  input  wire        s_axi_arvalid,
  output wire        s_axi_arready,
  output wire [31:0] s_axi_rdata  ,
  output wire [ 1:0] s_axi_rresp  ,
  output wire        s_axi_rvalid ,
  input  wire        s_axi_rready ,

  output wire [15:0] fifo_off   ,
  output wire [ 7:0] fifo_px    ,
  output wire        fifo_wen   ,
  input  wire        fifo_full  ,
  output wire        commit_req ,
  input  wire        commit_ack ,
  input  wire        frame_ready_i ,
  input  wire        busy_i        ,
  input  wire [15:0] count_i       ,
  input  wire        alloc_page_i  ,
  input  wire        read_page_i
);

  localparam OKAY   = 2'b00;
  localparam SLVERR = 2'b10;

  // Registers / frame window (17-bit address view: a[16:0])
  localparam [16:0] A_CTRL    = 17'h00000;
  localparam [16:0] A_STATUS  = 17'h00004;
  localparam [16:0] A_VERSION = 17'h00008;
  localparam [16:0] FB_BASE   = 17'h10000;
  localparam [15:0] FB_WORDS  = 16'd64000;

  localparam W_IDLE=0, W_DATA=1, W_BVALID=2;
  localparam R_IDLE=0, R_RETURN=1;

  function automatic logic is_ctrl(input logic [16:0] a);
    is_ctrl = ( a == A_CTRL ) || ( a == A_STATUS ) || ( a == A_VERSION );
  endfunction

  wire [16:0] awaddr17 = s_axi_awaddr[16:0];
  wire [16:0] araddr17 = s_axi_araddr[16:0];

  // ================= 2FF synchronizers: pixel domain -> ACLK =================
  reg commit_ack_s0, commit_ack_s1;
  reg fr_s0, fr_s1;      reg busy_s0, busy_s1;
  reg alloc_s0, alloc_s1; reg rpage_s0, rpage_s1;
  reg [15:0] cnt_s0, cnt_s1;
  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n ) begin
      commit_ack_s0<=0; commit_ack_s1<=0;
      fr_s0<=0; fr_s1<=0; busy_s0<=0; busy_s1<=0;
      alloc_s0<=0; alloc_s1<=0; rpage_s0<=0; rpage_s1<=0;
      cnt_s0<=0; cnt_s1<=0;
    end
    else begin
      commit_ack_s0<=commit_ack;      commit_ack_s1<=commit_ack_s0;
      fr_s0<=frame_ready_i;           fr_s1<=fr_s0;
      busy_s0<=busy_i;                busy_s1<=busy_s0;
      alloc_s0<=alloc_page_i;         alloc_s1<=alloc_s0;
      rpage_s0<=read_page_i;          rpage_s1<=rpage_s0;
      cnt_s0<=count_i;                cnt_s1<=cnt_s0;
    end
  end
  wire commit_ack_synced = commit_ack_s1;
  wire fr_synced    = fr_s1;
  wire busy_synced  = busy_s1;
  wire alloc_synced = alloc_s1;
  wire rpage_synced = rpage_s1;
  wire [15:0] cnt_synced = cnt_s1;

  // ================= write FSM =================
  reg [1:0] w_state;
  reg [16:0] aw_addr;
  reg [ 7:0] aw_len;
  reg        aw_frame;      // AW targets frame window
  reg        aw_ok;         // aligned + legal target
  reg        aw_ctrl;       // AW targets A_CTRL
  reg [ 7:0] w_idx;

  wire [15:0] off_this = aw_addr - FB_BASE + w_idx;   // if frame window
  wire frame_beat_legal = aw_frame && ( off_this < FB_WORDS );

  // Combinational decode of the current AW, evaluated at the AW-capture edge.
  // NOTE: aw_ok MUST NOT read the latched aw_frame / aw_ctrl regs, because those
  // are updated in the SAME always_ff block (they still hold the PREVIOUS
  // transaction's value when aw_ok's NBA expression is evaluated).  Reading a
  // stale aw_frame would mis-mark the first frame burst of a run as SLVERR.
  wire aw_current_frame = ( awaddr17 >= FB_BASE ) && ( (awaddr17 - FB_BASE) < FB_WORDS );

  wire w_hsh = ( w_state == W_DATA ) && s_axi_wvalid;

  // back-pressure: block frame beats when the FIFO is full so nothing is lost
  wire block_w = ( w_state == W_DATA ) && frame_beat_legal && fifo_full;

  // A legal frame beat is pushed to the async FIFO in the SAME cycle it is
  // hand-shaken on the W channel (w_hsh).  Both the push (fifo_wen) and the W
  // back-pressure (s_axi_wready = W_DATA && !block_w) depend on the SAME
  // fifo_full evaluated at the SAME aclk edge, so a beat that is accepted is
  // always pushed exactly once and a beat is never accepted while blocking.
  // combinational so the last beat (W_DATA->W_BVALID) is pushed in its own cycle.
  assign fifo_wen = w_hsh && frame_beat_legal && !fifo_full;
  assign fifo_off = off_this;
  assign fifo_px  = s_axi_wdata[7:0];

  // ctrl burst capture (single-beat ctrl writes; STATUS/VERSION ignored)
  reg [31:0] ctrl_wdata;
  reg ctrl_write_done;
  wire ctrl_write_last = ( w_state == W_DATA ) && w_hsh && !block_w && s_axi_wlast && aw_ctrl;
  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n ) begin
      ctrl_wdata <= 32'd0;
      ctrl_write_done <= 1'b0;
    end
    else begin
      ctrl_write_done <= 1'b0;
      if ( ctrl_write_last ) begin
        ctrl_wdata      <= s_axi_wdata;
        ctrl_write_done <= 1'b1;
      end
    end
  end

  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n ) begin
      w_state <= W_IDLE;
      aw_addr <= 17'd0; aw_len <= 8'd0;
      aw_frame <= 1'b0; aw_ok <= 1'b1; aw_ctrl <= 1'b0;
      w_idx   <= 8'd0;
    end
    else begin
      case ( w_state )
        W_IDLE: begin
          if ( s_axi_awvalid ) begin
            aw_addr  <= awaddr17;
            aw_len   <= s_axi_awlen;
            aw_frame <= ( awaddr17 >= FB_BASE ) && ( (awaddr17 - FB_BASE) < FB_WORDS );
            aw_ctrl  <= ( awaddr17 == A_CTRL );
            aw_ok    <= ( s_axi_awaddr[1:0]==2'b00 ) &&
                        ( is_ctrl(awaddr17) || aw_current_frame );
            w_idx    <= 8'd0;
            w_state  <= W_DATA;
          end
        end
        W_DATA: begin
          if ( w_hsh && !block_w ) begin
            if ( s_axi_wlast ) w_state <= W_BVALID;
            else               w_idx <= w_idx + 1'b1;
          end
        end
        W_BVALID: begin
          if ( s_axi_bready ) w_state <= W_IDLE;
        end
        default: w_state <= W_IDLE;
      endcase
    end
  end

  reg w_resp_ok;
  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n ) w_resp_ok <= 1'b1;
    else if ( w_state == W_DATA && w_hsh && !block_w && s_axi_wlast )
      w_resp_ok <= aw_ok;
  end

  assign s_axi_awready = ( w_state == W_IDLE );
  assign s_axi_wready  = ( w_state == W_DATA ) && !block_w;
  assign s_axi_bvalid  = ( w_state == W_BVALID );
  assign s_axi_bresp   = w_resp_ok ? OKAY : SLVERR;

  // ================= control registers (enable + commit) =================
  reg enable_r;
  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n )
      enable_r <= 1'b0;
    else if ( ctrl_write_done ) begin
      if ( ctrl_wdata[0] )      enable_r <= 1'b1;
      else if ( !ctrl_wdata[8] ) enable_r <= 1'b0;
    end
  end

  reg commit_req_r;
  assign commit_req = commit_req_r;
  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n )
      commit_req_r <= 1'b0;
    else if ( ctrl_write_done && ctrl_wdata[8] )
      commit_req_r <= 1'b1;
    else if ( commit_ack_synced )
      commit_req_r <= 1'b0;
  end

  // ================= read controller (single beat) =================
  reg [1:0] r_state;
  reg [31:0] rd_data;
  reg r_ok;

  always_ff @( posedge aclk or negedge areset_n ) begin
    if ( !areset_n ) begin
      r_state <= R_IDLE; rd_data <= 32'd0; r_ok <= 1'b1;
    end
    else begin
      case ( r_state )
        R_IDLE: begin
          if ( s_axi_arvalid && ( w_state == W_IDLE ) ) begin
            r_ok <= ( s_axi_araddr[1:0]==2'b00 ) && is_ctrl(araddr17);
            if ( s_axi_araddr[1:0]==2'b00 && is_ctrl(araddr17) ) begin
              rd_data = 32'd0;
              case ( araddr17 )
                A_CTRL:    rd_data = { 23'd0, commit_req_r, 6'd0, enable_r };
                A_STATUS:  begin
                             rd_data[0]    = fr_synced;
                             rd_data[1]    = busy_synced;
                             rd_data[2]    = alloc_synced;
                             rd_data[3]    = rpage_synced;
                             rd_data[21:6] = cnt_synced[15:0];
                           end
                A_VERSION: rd_data = VERSION;
                default:   rd_data = 32'd0;
              endcase
            end
            else rd_data = 32'd0;
            r_state <= R_RETURN;
          end
        end
        R_RETURN: begin
          if ( s_axi_rready ) r_state <= R_IDLE;
        end
        default: r_state <= R_IDLE;
      endcase
    end
  end
  assign s_axi_arready = ( r_state == R_IDLE ) && ( w_state == W_IDLE );
  assign s_axi_rvalid  = ( r_state == R_RETURN );
  assign s_axi_rdata   = rd_data;
  assign s_axi_rresp   = r_ok ? OKAY : SLVERR;

endmodule