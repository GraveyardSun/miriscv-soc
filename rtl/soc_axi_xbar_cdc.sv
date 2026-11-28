// soc_axi_xbar_cdc: периферийный мост перекрёстного коммутатора через тактовые
// домены (почтовые ящики на axi_async_fifo, grey-указатели + 2FF-синхронизаторы).
//
// Используется для двух портов soc_axi_xbar:
//   - AUDIO (49.15865 МГц): AXI4 -> axi4_2_axi4lite (s_axi_awaddr[1:0]==0,
//     awsize==010, адрес < 0x80; strobe'ы игнорируются) — AUDIO_MODE=1 делает
//     отображение системного адреса в смещение [6:0] окна 0x1000_0000;
//   - DDR2 (ui_clk): AXI4 -> ddr2_axi_adapt (single-beat -> 4-beat 128-бит).
//
// Одна транзакция за раз; AW и W передаются РАЗДЕЛЬНЫМИ рукопожатиями (мост 005
// держит awready один такт в S_IDLE, поэтому комбинированный захват невозможен).
module soc_axi_xbar_cdc #(
    parameter logic AUDIO_MODE = 1'b0
)(
    // системный домен (почтовые ящики: req — запись, resp — чтение)
    input  logic        s_clk_i,
    input  logic        s_rst_n_i,
    input  logic [68:0] req_data,     // {we, addr[31:0], wdata[31:0], wstrb[3:0]}
    input  logic        req_wen,
    output logic        req_full,
    output logic [32:0] resp_data,    // {ok, rdata[31:0]}
    output logic        resp_empty,
    input  logic        resp_ren,

    // целевой домен
    input  logic        clk_i,
    input  logic        rst_n_i,

    // ---- AXI4 master (single-beat, len=0, INCR) ----
    output logic [31:0] m_axi_awaddr,
    output logic [ 7:0] m_axi_awlen,
    output logic [ 2:0] m_axi_awsize,
    output logic [ 1:0] m_axi_awburst,
    output logic        m_axi_awvalid,
    input  logic        m_axi_awready,
    output logic [31:0] m_axi_wdata,
    output logic [ 3:0] m_axi_wstrb,
    output logic        m_axi_wlast,
    output logic        m_axi_wvalid,
    input  logic        m_axi_wready,
    input  logic [ 1:0] m_axi_bresp,
    input  logic        m_axi_bvalid,
    output logic        m_axi_bready,
    output logic [31:0] m_axi_araddr,
    output logic [ 7:0] m_axi_arlen,
    output logic [ 2:0] m_axi_arsize,
    output logic [ 1:0] m_axi_arburst,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [ 1:0] m_axi_rresp,
    input  logic        m_axi_rlast,
    input  logic        m_axi_rvalid,
    output logic        m_axi_rready
);

    localparam logic [1:0] INCR = 2'b01;

    // ---- почтовые ящики ----
    wire req_rd_en;
    wire req_empty;
    wire [68:0] req_rd_data;
    wire resp_wr_en;
    wire [32:0] resp_wr_data;
    wire resp_full;

    axi_async_fifo #( .DATA_W(69), .DEPTH(4), .ADDR_W(2) ) u_req_fifo (
        .wr_clk   ( s_clk_i   ), .wr_rst_n ( s_rst_n_i ),
        .wr_data  ( req_data  ), .wr_en    ( req_wen   ), .full ( req_full ),
        .rd_clk   ( clk_i     ), .rd_rst_n ( rst_n_i   ),
        .rd_data  ( req_rd_data ), .rd_en  ( req_rd_en ), .empty( req_empty )
    );

    axi_async_fifo #( .DATA_W(33), .DEPTH(4), .ADDR_W(2) ) u_resp_fifo (
        .wr_clk   ( clk_i     ), .wr_rst_n ( rst_n_i   ),
        .wr_data  ( resp_wr_data ), .wr_en  ( resp_wr_en ), .full ( resp_full ),
        .rd_clk   ( s_clk_i   ), .rd_rst_n ( s_rst_n_i ),
        .rd_data  ( resp_data ), .rd_en    ( resp_ren  ), .empty( resp_empty )
    );

    // ---- remote FSM (целевой домен) ----
    typedef enum logic [2:0] {
        R_IDLE,
        R_W_AW,     // запись: AW
        R_W_D,      // запись: W
        R_W_RESP,   // запись: ожидание B
        R_R_AR,     // чтение: AR
        R_R_WAIT    // чтение: ожидание R
    } rfsm_t;

    rfsm_t rstate;

    logic        req_we_q;
    logic [31:0] req_addr_q;
    logic [31:0] req_wdata_q;
    logic [ 3:0] req_wstrb_q;

    // адрес для AUDIO: смещение окна [6:0] (рег-пространство < 0x80), иначе полный
    wire [31:0] out_addr = AUDIO_MODE ? {25'd0, req_addr_q[6:0]} : req_addr_q;

    // ---- master выходы ----
    assign m_axi_awaddr  = out_addr;
    assign m_axi_awlen   = 8'd0;
    assign m_axi_awsize  = 3'b010;
    assign m_axi_awburst = INCR;
    assign m_axi_awvalid = (rstate == R_W_AW);
    assign m_axi_wdata   = req_wdata_q;
    assign m_axi_wstrb   = req_wstrb_q;
    assign m_axi_wlast   = 1'b1;
    assign m_axi_wvalid  = (rstate == R_W_D);
    assign m_axi_bready  = (rstate == R_W_RESP) && !resp_full;
    assign m_axi_araddr  = out_addr;
    assign m_axi_arlen   = 8'd0;
    assign m_axi_arsize  = 3'b010;
    assign m_axi_arburst = INCR;
    assign m_axi_arvalid = (rstate == R_R_AR);
    assign m_axi_rready  = (rstate == R_R_WAIT) && !resp_full;

    // push в resp-ящик
    assign resp_wr_en    = ((rstate == R_W_RESP) && m_axi_bvalid && !resp_full) ||
                           ((rstate == R_R_WAIT) && m_axi_rvalid && !resp_full);
    assign resp_wr_data  = { !(m_axi_bvalid ? m_axi_bresp[1] : m_axi_rresp[1]),
                             (rstate == R_R_WAIT) ? m_axi_rdata : 32'd0 };

    assign req_rd_en = (rstate == R_IDLE) && !req_empty;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            rstate       <= R_IDLE;
            req_we_q     <= 1'b0;
            req_addr_q   <= 32'd0;
            req_wdata_q  <= 32'd0;
            req_wstrb_q  <= 4'd0;
        end else begin
            case (rstate)
            R_IDLE: begin
                if (!req_empty) begin
                    req_we_q    <= req_rd_data[68];
                    req_addr_q  <= req_rd_data[67:36];
                    req_wdata_q <= req_rd_data[35:4];
                    req_wstrb_q <= req_rd_data[3:0];
                    rstate      <= req_rd_data[68] ? R_W_AW : R_R_AR;
                end
            end
            R_W_AW: begin
                if (m_axi_awready) rstate <= R_W_D;
            end
            R_W_D: begin
                if (m_axi_wready) rstate <= R_W_RESP;
            end
            R_W_RESP: begin
                if (m_axi_bvalid && !resp_full) rstate <= R_IDLE;
            end
            R_R_AR: begin
                if (m_axi_arready) rstate <= R_R_WAIT;
            end
            R_R_WAIT: begin
                if (m_axi_rvalid && !resp_full) rstate <= R_IDLE;
            end
            default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule