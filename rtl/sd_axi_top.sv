// sd_axi_top : AXI4 slave (32-bit, full profile, INCR) wrapping sd_reader as
//              an SD-card host with a 512-byte sector buffer window.
//
// 008-INTEG: интерконнект передаёт слейву ПОЛНЫЙ адрес (база SD = 0x4000_0000),
// поэтому декод регистров ниже учитывает базу. Синхронизировать с веткой 006.

    // Register map (see spec.md FR-2):
    //   0x0000 RSECTOR (W/R) - sector number (SDHC block = 512 B)
    //   0x0004 CTRL/STATUS (W/R) - W: b0=start; R: b0=rbusy, b1=rdone,
    //                              [7:4]=card_stat, [9:8]=card_type
    //   0x1000 DATA (R) - 512 B sector window = 128 words (word 0 = bytes [3:0], LE)
    // Exceptions: any other address / write to DATA / start while rbusy -> SLVERR

`timescale 1ns/1ps

module sd_axi_top # (
    parameter SIMULATE = 0
) (
    input  wire         clk_i,
    input  wire         rst_n_i,
    // SD card physical signals
    output wire         sdclk,
    inout               sdcmd,
    input  wire         sddat0,
    // AXI4 write address
    input  wire [31:0]  awaddr_i,
    input  wire [ 2:0]  awprot_i,
    input  wire         awvalid_i,
    output wire         awready_o,
    input  wire [ 7:0]  awlen_i,
    input  wire [ 1:0]  awburst_i,
    input  wire [ 1:0]  awsize_i,
    // AXI4 write data
    input  wire [31:0]  wdata_i,
    input  wire [ 3:0]  wstrb_i,
    input  wire         wlast_i,
    input  wire         wvalid_i,
    output wire         wready_o,
    // AXI4 write response
    output wire         bvalid_o,
    input  wire         bready_i,
    output wire [ 1:0]  bresp_o,
    // AXI4 read address
    input  wire [31:0]  araddr_i,
    input  wire [ 2:0]  arprot_i,
    input  wire         arvalid_i,
    output wire         arready_o,
    input  wire [ 7:0]  arlen_i,
    input  wire [ 1:0]  arburst_i,
    input  wire [ 1:0]  arsize_i,
    // AXI4 read data
    output wire [31:0]  rdata_o,
    output wire [ 1:0]  rresp_o,
    output wire         rlast_o,
    output wire         rvalid_o,
    input  wire         rready_i
);

    // ------------------------------------------------------------------
    // sd_reader instance
    // ------------------------------------------------------------------
    wire [ 3:0] card_stat;
    wire [ 1:0] card_type;
    wire        rbusy;
    wire        rdone;
    wire        outen;
    wire [ 8:0] outaddr;
    wire [ 7:0] outbyte;

    reg  rstart = 1'b0;
    reg [31:0] rsector_reg = 32'd0;   // sector address register (FR-2)

    sd_reader # (
        .CLK_DIV ( 3'd3 ),   // 100 MHz
        .SIMULATE( SIMULATE )
    ) u_sd_reader (
        .rstn    ( rst_n_i   ),
        .clk     ( clk_i     ),
        .sdclk   ( sdclk     ),
        .sdcmd   ( sdcmd     ),
        .sddat0  ( sddat0    ),
        .card_stat ( card_stat ),
        .card_type ( card_type ),
        .rstart  ( rstart    ),
        .rsector ( rsector_reg ),
        .rbusy   ( rbusy     ),
        .rdone   ( rdone     ),
        .outen   ( outen     ),
        .outaddr ( outaddr   ),
        .outbyte ( outbyte   )
    );

    // ------------------------------------------------------------------
    // Enable/counter housekeeping
    // ------------------------------------------------------------------
    // Enable/counter housekeeping
    // ------------------------------------------------------------------
    // sector buffer 512 x 8
    reg [7:0] sbuf [0:511];

    // ------------------------------------------------------------------
    // buffer capture from sd_reader outen stream
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        if (outen)
            sbuf[outaddr] <= outbyte;
    end

    // ------------------------------------------------------------------
    // Sector-read FSM
    // ------------------------------------------------------------------
    localparam [1:0] S_IDLE    = 2'd0,
                     S_READING = 2'd1,
                     S_READY   = 2'd2;

    reg [1:0]  st = S_IDLE;
    reg        start_pend = 1'b0;   // sticky start request from CTRL write

    // rstart pulse: drive high for one cycle when a read is requested
    // and sd_reader is ready (rbusy==0).
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            st         <= S_IDLE;
            rstart     <= 1'b0;
            start_pend <= 1'b0;
        end else begin
            case (st)
                S_IDLE, S_READY : begin
                    if (start_pend && !rbusy) begin
                        rstart     <= 1'b1;
                        start_pend <= 1'b0;
                        st         <= S_READING;
                    end
                end
                S_READING : begin
                    rstart <= 1'b0;
                    if (rdone)
                        st <= S_READY;
                end
                default : st <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // AXI write channel (AW handshake -> W beats -> B response)
    // ------------------------------------------------------------------
    localparam [2:0] W_IDLE = 3'd0,
                     W_DATA = 3'd1,
                     W_RESP = 3'd2,
                     W_RESP2= 3'd3;

    reg [2:0]  wst = W_IDLE;
    reg [31:0] awaddr_q;
    reg [ 7:0] awlen_q;
    reg [ 7:0] wcnt_q;
    reg        wresp_slverr;

    // register files
    assign awready_o = (wst == W_IDLE);
    assign wready_o  = (wst == W_DATA);
    assign bvalid_o  = (wst == W_RESP2);

    // combinatorial current write-beat address (INCR: addr + beat*4)
    wire [31:0] w_addr;
    assign w_addr = awaddr_q + ({24'd0, wcnt_q[7:0]} * 32'd4);

    reg [1:0] bresp_r;
    assign bresp_o = bresp_r;

    // write logic
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            wst         <= W_IDLE;
            awaddr_q    <= 32'd0;
            awlen_q     <= 8'd0;
            wcnt_q      <= 8'd0;
            wresp_slverr<= 1'b0;
            rsector_reg <= 32'd0;
            bresp_r     <= 2'b00;
        end else begin
            case (wst)
                W_IDLE : begin
                    if (awvalid_i && awready_o) begin
                        awaddr_q     <= awaddr_i;
                        awlen_q      <= awlen_i;
                        wcnt_q       <= 8'd0;
                        wresp_slverr <= 1'b0;
                        wst          <= W_DATA;
                    end
                end
                W_DATA : begin
                    if (wvalid_i && wready_o) begin
                        // process this beat
                        // decode write address (wire w_addr = awaddr + beat*4)
                        case (w_addr)
                            32'h4000_0000 : rsector_reg <= wdata_i;
                            32'h4000_0004 : begin
                                if (wdata_i[0]) begin
                                    if (rbusy)
                                        wresp_slverr <= 1'b1;
                                    else
                                        start_pend <= 1'b1;
                                end
                            end
                            default : wresp_slverr <= 1'b1;  // incl. DATA write
                        endcase
                        if (wcnt_q == awlen_q) begin
                            wst <= W_RESP;               // decide bresp in W_RESP
                        end else begin
                            wcnt_q <= wcnt_q + 8'd1;
                        end
                    end
                end
                W_RESP : begin
                    // compute response (bresp_r settles before W_RESP2)
                    bresp_r <= wresp_slverr ? 2'b10 : 2'b00;
                    wst     <= W_RESP2;
                end
                W_RESP2 : begin
                    if (bvalid_o && bready_i)
                        wst <= W_IDLE;
                end
                default : wst <= W_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // AXI read channel (AR handshake -> R beats)
    // ------------------------------------------------------------------
    reg        ar_acked = 1'b0;
    reg [31:0] araddr_q;
    reg [ 7:0] arlen_q;
    reg [ 7:0] rcnt_q;

    // combinatorial current read-beat address (INCR: addr + beat*4)
    wire [31:0] r_addr;
    assign r_addr = araddr_q + ({24'd0, rcnt_q[7:0]} * 32'd4);

    assign arready_o = !ar_acked;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i)
            ar_acked <= 1'b0;
        else if (arvalid_i && arready_o)
            ar_acked <= 1'b1;
        else if (rvalid_o && rready_i && rlast_o)
            ar_acked <= 1'b0;
    end

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            araddr_q <= 32'd0;
            arlen_q  <= 8'd0;
            rcnt_q   <= 8'd0;
        end else if (arvalid_i && arready_o) begin
            araddr_q <= araddr_i;
            arlen_q  <= arlen_i;
            rcnt_q   <= 8'd0;
        end else if (rvalid_o && rready_i)
            rcnt_q <= rcnt_q + 8'd1;
    end

    // combinatorial read data for current beat
    reg        rlast_c;
    reg [ 1:0] rresp_c;
    reg [31:0] rdata_c;

    always_comb begin
        rdata_c = 32'd0;
        rresp_c = 2'b00;
        rlast_c = (rcnt_q == arlen_q);
        casez (r_addr)
            32'h4000_0000 : begin
                rdata_c = rsector_reg;
            end
            32'h4000_0004 : begin
                rdata_c[0]    = rbusy;
                rdata_c[1]    = rdone;
                rdata_c[7:4]  = card_stat;
                rdata_c[9:8]  = card_type;
            end
            32'h4000_1???: begin
                // data window valid only for sector bytes 0..511
                if ((r_addr - 32'h4000_1000) < 32'd512) begin
                    rdata_c[ 7: 0] = sbuf[(r_addr-32'h4000_1000) + 9'd0];
                    rdata_c[15: 8] = sbuf[(r_addr-32'h4000_1000) + 9'd1];
                    rdata_c[23:16] = sbuf[(r_addr-32'h4000_1000) + 9'd2];
                    rdata_c[31:24] = sbuf[(r_addr-32'h4000_1000) + 9'd3];
                end else begin
                    rresp_c = 2'b10;   // beyond sector
                end
            end
            default : rresp_c = 2'b10;  // outside map
        endcase
    end

    assign rdata_o  = rdata_c;
    assign rresp_o  = rresp_c;
    assign rlast_o  = rlast_c;
    assign rvalid_o = ar_acked;

endmodule