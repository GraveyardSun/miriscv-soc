// soc_axi_xbar: перекрёстный коммутатор AXI4 1 SI -> 7 MI (single-beat).
//
// Зачем свой, а не Xilinx AXI Interconnect: в Vivado 2024.2 интерконнект доступен
// ТОЛЬКО внутри IP Integrator, а адресные CONFIG-параметры BD-интерконнекта
// read-only и не выставляются через Tcl (CRITICAL WARNING BD 41-737). Профиль
// трафика ядра (core_axi_bridge, FR-4) — одиночные транзакции len=0 INCR, одна
// за раз (LSU single-flight), поэтому коммутатор реализует простой циклический
// конвейер: захват -> декод окна -> прямое форвардирование (clk_sys-слейвы) или
// почтовый ящик через тактовый домен (audio 49.2308 МГц, ddr2 ui_clk).
//
// Окна (README.md):
//   0x1000_0000  AUDIO (CDC, смещение [6:0], size=010 — ограничения axi4_2_axi4lite)
//   0x2000_0000  PS/2 (AXI4-Lite, clk_sys)
//   0x3000_0000  VGA  (AXI4, clk_sys; слейв сам режет awaddr[16:0])
//   0x4000_0000  SD   (AXI4, clk_sys; 8 КБ окно 0x4000_0000..0x4000_1FFF,
//                      DATA-окно слейва на 0x1000)
//   0x5000_0000  TIMER (AXI4-Lite, clk_sys)
//   0x6000_0000  UART  (AXI4-Lite, clk_sys; APB UART 16750, К3)
//   0x8000_0000  DDR2 (CDC, ui_clk; 1 ГБ окно addr[31:29]==100)
// Вне окон — SLVERR.
//
// Запись: AW и W принимаются только совместно (ядро выставляет их одновременно);
// прямое форвардирование держит awvalid+wvalid до (awready&&wready), далее ждёт B.
// CDC-порты: AW и W передаются раздельными рукопожатиями (мост 005 держит
// awready один такт), см. soc_axi_xbar_cdc.

`timescale 1ns/1ps

module soc_axi_xbar (
    input  logic clk_i,
    input  logic rst_n_i,
    input  logic audio_clk_i,
    input  logic audio_rst_n_i,
    input  logic ddr_clk_i,
    input  logic ddr_rst_n_i,

    // ---- SI: single-beat (ядро/BRAM-мост) ----
    input  logic [31:0] s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [ 3:0] s_axi_wstrb,
    input  logic        s_axi_wlast,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [ 1:0] s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [31:0] s_axi_araddr,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [ 1:0] s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    // ---- M00 AUDIO (домен audio_clk, AXI4 full) ----
    output logic [ 3:0] m00_axi_awid,
    output logic [31:0] m00_axi_awaddr,
    output logic [ 7:0] m00_axi_awlen,
    output logic [ 2:0] m00_axi_awsize,
    output logic [ 1:0] m00_axi_awburst,
    output logic        m00_axi_awvalid,
    input  logic        m00_axi_awready,
    output logic [31:0] m00_axi_wdata,
    output logic [ 3:0] m00_axi_wstrb,
    output logic        m00_axi_wlast,
    output logic        m00_axi_wvalid,
    input  logic        m00_axi_wready,
    input  logic [ 3:0] m00_axi_bid,
    input  logic [ 1:0] m00_axi_bresp,
    input  logic        m00_axi_bvalid,
    output logic        m00_axi_bready,
    output logic [ 3:0] m00_axi_arid,
    output logic [31:0] m00_axi_araddr,
    output logic [ 7:0] m00_axi_arlen,
    output logic [ 2:0] m00_axi_arsize,
    output logic [ 1:0] m00_axi_arburst,
    output logic        m00_axi_arvalid,
    input  logic        m00_axi_arready,
    input  logic [ 3:0] m00_axi_rid,
    input  logic [31:0] m00_axi_rdata,
    input  logic [ 1:0] m00_axi_rresp,
    input  logic        m00_axi_rlast,
    input  logic        m00_axi_rvalid,
    output logic        m00_axi_rready,

    // ---- M01 PS/2 (clk_sys, AXI4-Lite) ----
    output logic [31:0] m01_axi_awaddr,
    output logic        m01_axi_awvalid,
    input  logic        m01_axi_awready,
    output logic [31:0] m01_axi_wdata,
    output logic [ 3:0] m01_axi_wstrb,
    output logic        m01_axi_wvalid,
    input  logic        m01_axi_wready,
    input  logic [ 1:0] m01_axi_bresp,
    input  logic        m01_axi_bvalid,
    output logic        m01_axi_bready,
    output logic [31:0] m01_axi_araddr,
    output logic        m01_axi_arvalid,
    input  logic        m01_axi_arready,
    input  logic [31:0] m01_axi_rdata,
    input  logic [ 1:0] m01_axi_rresp,
    input  logic        m01_axi_rvalid,
    output logic        m01_axi_rready,

    // ---- M02 VGA (clk_sys, AXI4 full) ----
    output logic [31:0] m02_axi_awaddr,
    output logic [ 7:0] m02_axi_awlen,
    output logic [ 2:0] m02_axi_awsize,
    output logic [ 1:0] m02_axi_awburst,
    output logic        m02_axi_awvalid,
    input  logic        m02_axi_awready,
    output logic [31:0] m02_axi_wdata,
    output logic [ 3:0] m02_axi_wstrb,
    output logic        m02_axi_wlast,
    output logic        m02_axi_wvalid,
    input  logic        m02_axi_wready,
    input  logic [ 1:0] m02_axi_bresp,
    input  logic        m02_axi_bvalid,
    output logic        m02_axi_bready,
    output logic [31:0] m02_axi_araddr,
    output logic [ 7:0] m02_axi_arlen,
    output logic [ 2:0] m02_axi_arsize,
    output logic [ 1:0] m02_axi_arburst,
    output logic        m02_axi_arvalid,
    input  logic        m02_axi_arready,
    input  logic [31:0] m02_axi_rdata,
    input  logic [ 1:0] m02_axi_rresp,
    input  logic        m02_axi_rvalid,
    output logic        m02_axi_rready,

    // ---- M03 SD (clk_sys, AXI4 full) ----
    output logic [31:0] m03_axi_awaddr,
    output logic [ 7:0] m03_axi_awlen,
    output logic [ 2:0] m03_axi_awsize,
    output logic [ 1:0] m03_axi_awburst,
    output logic [ 2:0] m03_axi_awprot,
    output logic        m03_axi_awvalid,
    input  logic        m03_axi_awready,
    output logic [31:0] m03_axi_wdata,
    output logic [ 3:0] m03_axi_wstrb,
    output logic        m03_axi_wlast,
    output logic        m03_axi_wvalid,
    input  logic        m03_axi_wready,
    input  logic [ 1:0] m03_axi_bresp,
    input  logic        m03_axi_bvalid,
    output logic        m03_axi_bready,
    output logic [31:0] m03_axi_araddr,
    output logic [ 7:0] m03_axi_arlen,
    output logic [ 2:0] m03_axi_arsize,
    output logic [ 1:0] m03_axi_arburst,
    output logic [ 2:0] m03_axi_arprot,
    output logic        m03_axi_arvalid,
    input  logic        m03_axi_arready,
    input  logic [31:0] m03_axi_rdata,
    input  logic [ 1:0] m03_axi_rresp,
    input  logic        m03_axi_rvalid,
    output logic        m03_axi_rready,

    // ---- M04 TIMER (clk_sys, AXI4-Lite) ----
    output logic [31:0] m04_axi_awaddr,
    output logic        m04_axi_awvalid,
    input  logic        m04_axi_awready,
    output logic [31:0] m04_axi_wdata,
    output logic [ 3:0] m04_axi_wstrb,
    output logic        m04_axi_wvalid,
    input  logic        m04_axi_wready,
    input  logic [ 1:0] m04_axi_bresp,
    input  logic        m04_axi_bvalid,
    output logic        m04_axi_bready,
    output logic [31:0] m04_axi_araddr,
    output logic        m04_axi_arvalid,
    input  logic        m04_axi_arready,
    input  logic [31:0] m04_axi_rdata,
    input  logic [ 1:0] m04_axi_rresp,
    input  logic        m04_axi_rvalid,
    output logic        m04_axi_rready,

    // ---- M05 DDR2 (домен ddr_clk, AXI4 full) ----
    output logic [31:0] m05_axi_awaddr,
    output logic [ 7:0] m05_axi_awlen,
    output logic [ 2:0] m05_axi_awsize,
    output logic [ 1:0] m05_axi_awburst,
    output logic        m05_axi_awvalid,
    input  logic        m05_axi_awready,
    output logic [31:0] m05_axi_wdata,
    output logic [ 3:0] m05_axi_wstrb,
    output logic        m05_axi_wlast,
    output logic        m05_axi_wvalid,
    input  logic        m05_axi_wready,
    input  logic [ 1:0] m05_axi_bresp,
    input  logic        m05_axi_bvalid,
    output logic        m05_axi_bready,
    output logic [31:0] m05_axi_araddr,
    output logic [ 7:0] m05_axi_arlen,
    output logic [ 2:0] m05_axi_arsize,
    output logic [ 1:0] m05_axi_arburst,
    output logic        m05_axi_arvalid,
    input  logic        m05_axi_arready,
    input  logic [31:0] m05_axi_rdata,
    input  logic [ 1:0] m05_axi_rresp,
    input  logic        m05_axi_rlast,
    input  logic        m05_axi_rvalid,
    output logic        m05_axi_rready,

    // ---- M06 UART (clk_sys, AXI4-Lite; APB UART 16750, К3) ----
    output logic [31:0] m06_axi_awaddr,
    output logic        m06_axi_awvalid,
    input  logic        m06_axi_awready,
    output logic [31:0] m06_axi_wdata,
    output logic [ 3:0] m06_axi_wstrb,
    output logic        m06_axi_wvalid,
    input  logic        m06_axi_wready,
    input  logic [ 1:0] m06_axi_bresp,
    input  logic        m06_axi_bvalid,
    output logic        m06_axi_bready,
    output logic [31:0] m06_axi_araddr,
    output logic        m06_axi_arvalid,
    input  logic        m06_axi_arready,
    input  logic [31:0] m06_axi_rdata,
    input  logic [ 1:0] m06_axi_rresp,
    input  logic        m06_axi_rvalid,
    output logic        m06_axi_rready
);

    localparam logic [1:0] INCR   = 2'b01;
    localparam logic [1:0] OKAY   = 2'b00;
    localparam logic [1:0] SLVERR = 2'b10;
    localparam logic [7:0] LEN0   = 8'd0;
    localparam logic [2:0] SIZE_W = 3'b010;

    // ---- декодер окон ----
    typedef enum logic [2:0] {
        SEL_AUDIO = 3'd0,
        SEL_PS2   = 3'd1,
        SEL_VGA   = 3'd2,
        SEL_SD    = 3'd3,
        SEL_TIMER = 3'd4,
        SEL_DDR   = 3'd5,
        SEL_UART  = 3'd6,
        SEL_ERR   = 3'd7
    } sel_t;

    function automatic sel_t sel_decode(input logic [31:0] a);
        if (a[31:29] == 3'b100)
            sel_decode = SEL_DDR;
        else case (a[31:24])
            8'h10: sel_decode = SEL_AUDIO;
            8'h20: sel_decode = SEL_PS2;
            8'h30: sel_decode = SEL_VGA;
            8'h50: sel_decode = SEL_TIMER;
            8'h60: sel_decode = SEL_UART;       // К3
            default: sel_decode = (a[31:13] == 19'h20000) ? SEL_SD : SEL_ERR;
        endcase
    endfunction

    // ---- FSM ----
    typedef enum logic [3:0] {
        S_IDLE,
        S_W_DIR,        // write: прямое форвардирование (aw+w)
        S_W_RB,         // write: ожидание B слейва
        S_W_RESP,       // write: B к SI
        S_R_DIR,        // read: AR прямо
        S_R_RWAIT,      // read: ожидание R слейва
        S_R_RESP,       // read: R к SI
        S_CDC_W,        // write: push req-ящика
        S_CDC_WR,       // write: ожидание resp-ящика
        S_CDC_R,        // read: push req-ящика
        S_CDC_RR        // read: ожидание resp-ящика
    } fsm_t;

    fsm_t    state;
    sel_t    sel_q;
    logic [31:0] cap_addr_q;
    logic [31:0] cap_wdata_q;
    logic [ 3:0] cap_wstrb_q;
    logic        resp_err_q;
    logic [31:0] resp_rdata_q;

    // ---- почтовые ящики CDC-портов ----
    wire req_full_audio, req_full_ddr;
    wire resp_empty_audio, resp_empty_ddr;
    wire [32:0] resp_data_audio, resp_data_ddr;

    wire req_full_mux   = (sel_q == SEL_AUDIO) ? req_full_audio : req_full_ddr;
    wire resp_empty_mux = (sel_q == SEL_AUDIO) ? resp_empty_audio : resp_empty_ddr;
    wire [32:0] resp_data_mux = (sel_q == SEL_AUDIO) ? resp_data_audio : resp_data_ddr;

    // push: {we, addr, wdata, wstrb}; у чтения we=0
    wire [68:0] req_push = { (state == S_CDC_W),
                             cap_addr_q,
                             (state == S_CDC_W) ? cap_wdata_q : 32'd0,
                             (state == S_CDC_W) ? cap_wstrb_q : 4'd0 };
    wire req_wen      = ((state == S_CDC_W) || (state == S_CDC_R)) && !req_full_mux;
    wire resp_ren     = ((state == S_CDC_WR) || (state == S_CDC_RR)) && !resp_empty_mux;

    // ---- общая шина прямых портов ----
    wire dw_wr = (state == S_W_DIR);
    wire dw_rd = (state == S_R_DIR);
    wire dw_bw = (state == S_W_RB);
    wire dw_rw = (state == S_R_RWAIT);

    wire en_w_ps2   = dw_wr && (sel_q == SEL_PS2);
    wire en_w_vga   = dw_wr && (sel_q == SEL_VGA);
    wire en_w_sd    = dw_wr && (sel_q == SEL_SD);
    wire en_w_timer = dw_wr && (sel_q == SEL_TIMER);
    wire en_w_uart  = dw_wr && (sel_q == SEL_UART);     // К3
    wire en_r_ps2   = dw_rd && (sel_q == SEL_PS2);
    wire en_r_vga   = dw_rd && (sel_q == SEL_VGA);
    wire en_r_sd    = dw_rd && (sel_q == SEL_SD);
    wire en_r_timer = dw_rd && (sel_q == SEL_TIMER);
    wire en_r_uart  = dw_rd && (sel_q == SEL_UART);     // К3

    // ответы прямых портов (mux по sel_q)
    wire [1:0] d_bresp = (sel_q == SEL_PS2)   ? m01_axi_bresp :
                         (sel_q == SEL_VGA)   ? m02_axi_bresp :
                         (sel_q == SEL_SD)    ? m03_axi_bresp :
                         (sel_q == SEL_TIMER) ? m04_axi_bresp : m06_axi_bresp;
    wire d_bvalid = ((sel_q == SEL_PS2)   && m01_axi_bvalid) ||
                    ((sel_q == SEL_VGA)   && m02_axi_bvalid) ||
                    ((sel_q == SEL_SD)    && m03_axi_bvalid) ||
                    ((sel_q == SEL_TIMER) && m04_axi_bvalid) ||
                    ((sel_q == SEL_UART)  && m06_axi_bvalid);
    wire d_awready = ((sel_q == SEL_PS2)   && m01_axi_awready) ||
                     ((sel_q == SEL_VGA)   && m02_axi_awready) ||
                     ((sel_q == SEL_SD)    && m03_axi_awready) ||
                     ((sel_q == SEL_TIMER) && m04_axi_awready) ||
                     ((sel_q == SEL_UART)  && m06_axi_awready);
    wire d_wready = ((sel_q == SEL_PS2)   && m01_axi_wready) ||
                    ((sel_q == SEL_VGA)   && m02_axi_wready) ||
                    ((sel_q == SEL_SD)    && m03_axi_wready) ||
                    ((sel_q == SEL_TIMER) && m04_axi_wready) ||
                    ((sel_q == SEL_UART)  && m06_axi_wready);
    wire [1:0] d_rresp = (sel_q == SEL_PS2)   ? m01_axi_rresp :
                         (sel_q == SEL_VGA)   ? m02_axi_rresp :
                         (sel_q == SEL_SD)    ? m03_axi_rresp :
                         (sel_q == SEL_TIMER) ? m04_axi_rresp : m06_axi_rresp;
    wire d_rvalid = ((sel_q == SEL_PS2)   && m01_axi_rvalid) ||
                    ((sel_q == SEL_VGA)   && m02_axi_rvalid) ||
                    ((sel_q == SEL_SD)    && m03_axi_rvalid) ||
                    ((sel_q == SEL_TIMER) && m04_axi_rvalid) ||
                    ((sel_q == SEL_UART)  && m06_axi_rvalid);
    wire [31:0] d_rdata = (sel_q == SEL_PS2)   ? m01_axi_rdata :
                          (sel_q == SEL_VGA)   ? m02_axi_rdata :
                          (sel_q == SEL_SD)    ? m03_axi_rdata :
                          (sel_q == SEL_TIMER) ? m04_axi_rdata : m06_axi_rdata;
    wire d_arready = ((sel_q == SEL_PS2)   && m01_axi_arready) ||
                     ((sel_q == SEL_VGA)   && m02_axi_arready) ||
                     ((sel_q == SEL_SD)    && m03_axi_arready) ||
                     ((sel_q == SEL_TIMER) && m04_axi_arready) ||
                     ((sel_q == SEL_UART)  && m06_axi_arready);

    // ---- SI выходы ----
    assign s_axi_awready = (state == S_IDLE) && s_axi_awvalid && s_axi_wvalid && s_axi_wlast;
    assign s_axi_wready  = (state == S_IDLE) && s_axi_awvalid && s_axi_wvalid && s_axi_wlast;
    assign s_axi_bvalid  = (state == S_W_RESP);
    assign s_axi_bresp   = resp_err_q ? SLVERR : OKAY;
    assign s_axi_arready = (state == S_IDLE) && s_axi_arvalid && !(s_axi_awvalid && s_axi_wvalid);
    assign s_axi_rvalid  = (state == S_R_RESP);
    assign s_axi_rresp   = resp_err_q ? SLVERR : OKAY;
    assign s_axi_rdata   = resp_rdata_q;

    // ---- M01 PS/2 (lite) ----
    assign m01_axi_awaddr  = en_w_ps2 ? cap_addr_q : 32'd0;
    assign m01_axi_awvalid = en_w_ps2;
    assign m01_axi_wdata   = en_w_ps2 ? cap_wdata_q : 32'd0;
    assign m01_axi_wstrb   = en_w_ps2 ? cap_wstrb_q : 4'd0;
    assign m01_axi_wvalid  = en_w_ps2;
    assign m01_axi_bready  = dw_bw && (sel_q == SEL_PS2);
    assign m01_axi_araddr  = en_r_ps2 ? cap_addr_q : 32'd0;
    assign m01_axi_arvalid = en_r_ps2;
    assign m01_axi_rready  = dw_rw && (sel_q == SEL_PS2);

    // ---- M02 VGA (full) ----
    assign m02_axi_awaddr  = en_w_vga ? cap_addr_q : 32'd0;
    assign m02_axi_awlen   = LEN0;
    assign m02_axi_awsize  = SIZE_W;
    assign m02_axi_awburst = INCR;
    assign m02_axi_awvalid = en_w_vga;
    assign m02_axi_wdata   = en_w_vga ? cap_wdata_q : 32'd0;
    assign m02_axi_wstrb   = en_w_vga ? cap_wstrb_q : 4'd0;
    assign m02_axi_wlast   = 1'b1;
    assign m02_axi_wvalid  = en_w_vga;
    assign m02_axi_bready  = dw_bw && (sel_q == SEL_VGA);
    assign m02_axi_araddr  = en_r_vga ? cap_addr_q : 32'd0;
    assign m02_axi_arlen   = LEN0;
    assign m02_axi_arsize  = SIZE_W;
    assign m02_axi_arburst = INCR;
    assign m02_axi_arvalid = en_r_vga;
    assign m02_axi_rready  = dw_rw && (sel_q == SEL_VGA);

    // ---- M03 SD (full) ----
    assign m03_axi_awaddr  = en_w_sd ? cap_addr_q : 32'd0;
    assign m03_axi_awlen   = LEN0;
    assign m03_axi_awsize  = SIZE_W;
    assign m03_axi_awburst = INCR;
    assign m03_axi_awprot  = 3'b000;
    assign m03_axi_awvalid = en_w_sd;
    assign m03_axi_wdata   = en_w_sd ? cap_wdata_q : 32'd0;
    assign m03_axi_wstrb   = en_w_sd ? cap_wstrb_q : 4'd0;
    assign m03_axi_wlast   = 1'b1;
    assign m03_axi_wvalid  = en_w_sd;
    assign m03_axi_bready  = dw_bw && (sel_q == SEL_SD);
    assign m03_axi_araddr  = en_r_sd ? cap_addr_q : 32'd0;
    assign m03_axi_arlen   = LEN0;
    assign m03_axi_arsize  = SIZE_W;
    assign m03_axi_arburst = INCR;
    assign m03_axi_arprot  = 3'b000;
    assign m03_axi_arvalid = en_r_sd;
    assign m03_axi_rready  = dw_rw && (sel_q == SEL_SD);

    // ---- M04 TIMER (lite) ----
    assign m04_axi_awaddr  = en_w_timer ? cap_addr_q : 32'd0;
    assign m04_axi_awvalid = en_w_timer;
    assign m04_axi_wdata   = en_w_timer ? cap_wdata_q : 32'd0;
    assign m04_axi_wstrb   = en_w_timer ? cap_wstrb_q : 4'd0;
    assign m04_axi_wvalid  = en_w_timer;
    assign m04_axi_bready  = dw_bw && (sel_q == SEL_TIMER);
    assign m04_axi_araddr  = en_r_timer ? cap_addr_q : 32'd0;
    assign m04_axi_arvalid = en_r_timer;
    assign m04_axi_rready  = dw_rw && (sel_q == SEL_TIMER);

    // ---- M06 UART (lite; APB UART 16750, К3) ----
    assign m06_axi_awaddr  = en_w_uart ? cap_addr_q : 32'd0;
    assign m06_axi_awvalid = en_w_uart;
    assign m06_axi_wdata   = en_w_uart ? cap_wdata_q : 32'd0;
    assign m06_axi_wstrb   = en_w_uart ? cap_wstrb_q : 4'd0;
    assign m06_axi_wvalid  = en_w_uart;
    assign m06_axi_bready  = dw_bw && (sel_q == SEL_UART);
    assign m06_axi_araddr  = en_r_uart ? cap_addr_q : 32'd0;
    assign m06_axi_arvalid = en_r_uart;
    assign m06_axi_rready  = dw_rw && (sel_q == SEL_UART);

    // ---- M00 AUDIO / M05 DDR2: CDC-мосты ----
    assign m00_axi_awid  = 4'd0;
    assign m00_axi_arid  = 4'd0;

    soc_axi_xbar_cdc #( .AUDIO_MODE(1'b1) ) u_audio_cdc (
        .s_clk_i     ( clk_i          ), .s_rst_n_i ( rst_n_i       ),
        .req_data    ( req_push       ), .req_wen   ( req_wen && (sel_q == SEL_AUDIO) ),
        .req_full    ( req_full_audio ),
        .resp_data   ( resp_data_audio ), .resp_empty( resp_empty_audio ),
        .resp_ren    ( resp_ren && (sel_q == SEL_AUDIO) ),
        .clk_i       ( audio_clk_i    ), .rst_n_i   ( audio_rst_n_i ),
        .m_axi_awaddr  ( m00_axi_awaddr  ), .m_axi_awlen  ( m00_axi_awlen  ),
        .m_axi_awsize  ( m00_axi_awsize  ), .m_axi_awburst( m00_axi_awburst ),
        .m_axi_awvalid ( m00_axi_awvalid ), .m_axi_awready( m00_axi_awready ),
        .m_axi_wdata   ( m00_axi_wdata   ), .m_axi_wstrb  ( m00_axi_wstrb  ),
        .m_axi_wlast   ( m00_axi_wlast   ), .m_axi_wvalid ( m00_axi_wvalid ),
        .m_axi_wready  ( m00_axi_wready  ),
        .m_axi_bresp   ( m00_axi_bresp   ), .m_axi_bvalid ( m00_axi_bvalid ),
        .m_axi_bready  ( m00_axi_bready  ),
        .m_axi_araddr  ( m00_axi_araddr  ), .m_axi_arlen  ( m00_axi_arlen  ),
        .m_axi_arsize  ( m00_axi_arsize  ), .m_axi_arburst( m00_axi_arburst ),
        .m_axi_arvalid ( m00_axi_arvalid ), .m_axi_arready( m00_axi_arready ),
        .m_axi_rdata   ( m00_axi_rdata   ), .m_axi_rresp  ( m00_axi_rresp  ),
        .m_axi_rlast   ( m00_axi_rlast   ), .m_axi_rvalid ( m00_axi_rvalid ),
        .m_axi_rready  ( m00_axi_rready  )
    );

    soc_axi_xbar_cdc #( .AUDIO_MODE(1'b0) ) u_ddr_cdc (
        .s_clk_i     ( clk_i          ), .s_rst_n_i ( rst_n_i       ),
        .req_data    ( req_push       ), .req_wen   ( req_wen && (sel_q == SEL_DDR) ),
        .req_full    ( req_full_ddr   ),
        .resp_data   ( resp_data_ddr  ), .resp_empty( resp_empty_ddr ),
        .resp_ren    ( resp_ren && (sel_q == SEL_DDR) ),
        .clk_i       ( ddr_clk_i      ), .rst_n_i   ( ddr_rst_n_i   ),
        .m_axi_awaddr  ( m05_axi_awaddr  ), .m_axi_awlen  ( m05_axi_awlen  ),
        .m_axi_awsize  ( m05_axi_awsize  ), .m_axi_awburst( m05_axi_awburst ),
        .m_axi_awvalid ( m05_axi_awvalid ), .m_axi_awready( m05_axi_awready ),
        .m_axi_wdata   ( m05_axi_wdata   ), .m_axi_wstrb  ( m05_axi_wstrb  ),
        .m_axi_wlast   ( m05_axi_wlast   ), .m_axi_wvalid ( m05_axi_wvalid ),
        .m_axi_wready  ( m05_axi_wready  ),
        .m_axi_bresp   ( m05_axi_bresp   ), .m_axi_bvalid ( m05_axi_bvalid ),
        .m_axi_bready  ( m05_axi_bready  ),
        .m_axi_araddr  ( m05_axi_araddr  ), .m_axi_arlen  ( m05_axi_arlen  ),
        .m_axi_arsize  ( m05_axi_arsize  ), .m_axi_arburst( m05_axi_arburst ),
        .m_axi_arvalid ( m05_axi_arvalid ), .m_axi_arready( m05_axi_arready ),
        .m_axi_rdata   ( m05_axi_rdata   ), .m_axi_rresp  ( m05_axi_rresp  ),
        .m_axi_rlast   ( m05_axi_rlast   ), .m_axi_rvalid ( m05_axi_rvalid ),
        .m_axi_rready  ( m05_axi_rready  )
    );

    // ---- главный FSM ----
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state        <= S_IDLE;
            sel_q        <= SEL_ERR;
            cap_addr_q   <= 32'd0;
            cap_wdata_q  <= 32'd0;
            cap_wstrb_q  <= 4'd0;
            resp_err_q   <= 1'b0;
            resp_rdata_q <= 32'd0;
        end else begin
            case (state)
            S_IDLE: begin
                if (s_axi_awvalid && s_axi_wvalid && s_axi_wlast) begin
                    cap_addr_q  <= s_axi_awaddr;
                    cap_wdata_q <= s_axi_wdata;
                    cap_wstrb_q <= s_axi_wstrb;
                    sel_q       <= sel_decode(s_axi_awaddr);
                    case (sel_decode(s_axi_awaddr))
                        SEL_AUDIO, SEL_DDR: state <= S_CDC_W;
                        SEL_ERR:   begin resp_err_q <= 1'b1; state <= S_W_RESP; end
                        default:   state <= S_W_DIR;
                    endcase
                end else if (s_axi_arvalid) begin
                    cap_addr_q <= s_axi_araddr;
                    sel_q      <= sel_decode(s_axi_araddr);
                    case (sel_decode(s_axi_araddr))
                        SEL_AUDIO, SEL_DDR: state <= S_CDC_R;
                        SEL_ERR:   begin resp_err_q <= 1'b1; resp_rdata_q <= 32'd0; state <= S_R_RESP; end
                        default:   state <= S_R_DIR;
                    endcase
                end
            end
            S_W_DIR: begin
                if (d_awready && d_wready) state <= S_W_RB;
            end
            S_W_RB: begin
                if (d_bvalid) begin
                    resp_err_q <= d_bresp[1];
                    state      <= S_W_RESP;
                end
            end
            S_W_RESP: begin
                if (s_axi_bready) state <= S_IDLE;
            end
            S_R_DIR: begin
                if (d_arready) state <= S_R_RWAIT;
            end
            S_R_RWAIT: begin
                if (d_rvalid) begin
                    resp_rdata_q <= d_rdata;
                    resp_err_q   <= d_rresp[1];
                    state        <= S_R_RESP;
                end
            end
            S_R_RESP: begin
                if (s_axi_rready) state <= S_IDLE;
            end
            S_CDC_W: begin
                if (!req_full_mux) state <= S_CDC_WR;
            end
            S_CDC_WR: begin
                if (!resp_empty_mux) begin
                    resp_err_q <= resp_data_mux[32];
                    state      <= S_W_RESP;
                end
            end
            S_CDC_R: begin
                if (!req_full_mux) state <= S_CDC_RR;
            end
            S_CDC_RR: begin
                if (!resp_empty_mux) begin
                    resp_rdata_q <= resp_data_mux[31:0];
                    resp_err_q   <= resp_data_mux[32];
                    state        <= S_R_RESP;
                end
            end
            default: state <= S_IDLE;
            endcase
        end
    end

endmodule