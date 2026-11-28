// soc_top: полная интеграция 008-soc (T5; К1 — ядро 80 МГц, К2 — DDR2 005 обновл.,
// К3 — UART 16750).
//
// Домены (К1: MMCM VCO 960 МГц, DIVCLK=5, MULT=48):
//   clk_sys    80.000  МГц (soc_clk_av clk_out3)    — ядро, BRAM, мост, xbar,
//                                                  ps2/vga(aclk)/sd/timer/uart
//   clk_audio  49.2308 МГц (soc_clk_av clk_out1)    — audio_ctrl_axi (+2FF IRQ)
//   pixel_clk  40.000  МГц (soc_clk_av clk_out2)    — vga_axi_top pixel (2FF frame_ready)
//   ui_clk     из MIG (ddr2_axi_top)                — ddr2_axi_bridge (обновл.)
// Сбросы: reset_sync в каждом домене; clk_sys/audio/pixel — от clk_av_locked;
// ddr_rst_n = ~ui_clk_sync_rst через reset_sync. MIG: sys_clk_i = i_clk_100 (неизменен).
//
// Карта адресов/IRQ — README.md; шины между блоками — soc_axi_xbar (T3).

`timescale 1ns/1ps

module soc_top #(
    parameter SIMULATE       = 0,
    parameter FIRMWARE_FILE  = "tb/fw/doom_soc.mem"
)(
    // ---- такты / сброс ----
    input  wire        i_clk_100,          // 100 МГц платы (опора MMCM + MIG sys_clk)
    input  wire        i_btn_cpu_resetn,   // внешний сброс (активный низкий)

    // ---- PS/2 (входы; PULLUP — в XDC) ----
    input  wire        i_ps2_clk,
    input  wire        i_ps2_data,

    // ---- UART (К3; C4/D4, FTDI USB-UART) ----
    input  wire        i_uart_rx,
    output wire        o_uart_tx,

    // ---- SD ----
    output wire        o_sd_clk,
    inout  wire        io_sd_cmd,
    input  wire        i_sd_dat0,
    output wire        o_sd_pwr_n,

    // ---- VGA ----
    output wire [3:0]  o_vga_r,
    output wire [3:0]  o_vga_g,
    output wire [3:0]  o_vga_b,
    output wire        o_vga_hs,
    output wire        o_vga_vs,

    // ---- Audio (PDM) ----
    output wire        o_aud_pwm,
    output wire        o_aud_en,

    // ---- DDR2 ----
    inout  wire [15:0] io_ddr2_dq,
    inout  wire [ 1:0] io_ddr2_dqs_p,
    inout  wire [ 1:0] io_ddr2_dqs_n,
    output wire [12:0] o_ddr2_addr,
    output wire [ 2:0] o_ddr2_ba,
    output wire        o_ddr2_ras_n,
    output wire        o_ddr2_cas_n,
    output wire        o_ddr2_we_n,
    output wire        o_ddr2_ck_p,
    output wire        o_ddr2_ck_n,
    output wire        o_ddr2_cke,
    output wire        o_ddr2_cs_n,
    output wire        o_ddr2_odt,
    output wire [ 1:0] o_ddr2_dm
);

    // ================= такты и сбросы =================
    wire clk_sys;                       // К1: 80.000 МГц из MMCM (clk_out3)
    wire clk_audio, pixel_clk;
    wire clk_av_200;                    // 200 МГц для sys_clk_i MIG (под к-ель mig_a.prj InputClkFreq 200.02)
    wire clk_av_locked, clk_av_resetn;

    wire rst_sys_n, rst_audio_n, rst_pix_n, ddr_rst_n;
    wire ui_clk, ui_clk_sync_rst;

    // MMCM стартует при снятии внешнего сброса; домены MMCM разводятся от locked
    assign clk_av_resetn = i_btn_cpu_resetn;

    soc_clk_av u_clk_av (
        .clk_in1 (i_clk_100),
        .resetn  (clk_av_resetn),
        .clk_out1(clk_audio),
        .clk_out2(pixel_clk),
        .clk_out3(clk_sys),             // К1: ядро 80.000 МГц
        .clk_out4(clk_av_200),          // 200 МГц — sys_clk_i MIG (InputClkFreq 200.02)
        .locked  (clk_av_locked)
    );

    reset_sync u_rst_sys (
        .clk   (clk_sys),
        .arst_n(i_btn_cpu_resetn & clk_av_locked),
        .rst_n (rst_sys_n)
    );

    reset_sync u_rst_audio (
        .clk   (clk_audio),
        .arst_n(i_btn_cpu_resetn & clk_av_locked),
        .rst_n (rst_audio_n)
    );

    reset_sync u_rst_pix (
        .clk   (pixel_clk),
        .arst_n(i_btn_cpu_resetn & clk_av_locked),
        .rst_n (rst_pix_n)
    );

    reset_sync u_rst_ddr (
        .clk   (ui_clk),
        .arst_n(~ui_clk_sync_rst & i_btn_cpu_resetn),
        .rst_n (ddr_rst_n)
    );

    // ================= ядро / BRAM =================
    wire        if_req,   if_rvalid;
    wire [31:0] if_addr,  if_rdata;
    wire        lsu_req,  lsu_we,   lsu_rvalid;
    wire [ 3:0] lsu_be;
    wire [31:0] lsu_addr, lsu_wdata, lsu_rdata;
    wire [15:0] irq_vec;

    miriscv_core u_core (
        .clk_i         (clk_sys),
        .arstn_i       (rst_sys_n),
        .boot_addr_i   (32'h0000_0000),
        .irq_req_i     (irq_vec),
        .irq_ret_o     (),
        .instr_rvalid_i(if_rvalid),
        .instr_rdata_i (if_rdata),
        .instr_req_o   (if_req),
        .instr_addr_o  (if_addr),
        .data_rvalid_i (lsu_rvalid),
        .data_rdata_i  (lsu_rdata),
        .data_req_o    (lsu_req),
        .data_we_o     (lsu_we),
        .data_be_o     (lsu_be),
        .data_addr_o   (lsu_addr),
        .data_wdata_o  (lsu_wdata)
    );

    // порт 2 — инструкции, порт 1 — данные (BRAM-окно через core_axi_bridge)
    wire        b1_req,   b1_we,    b1_rvalid;
    wire [ 3:0] b1_be;
    wire [31:0] b1_addr,  b1_wdata, b1_rdata;

    bram_ram #(
        .RAM_SIZE_BYTES(307200), // 300 КБ (гарантия по утилизации BRAM; 76800 слов)
        .INIT_FILE     (FIRMWARE_FILE)
    ) u_bram (
        .clk_i   (clk_sys),
        .arstn_i (rst_sys_n),
        .req_i   (b1_req),    .we_i (b1_we),   .be_i (b1_be),
        .addr_i  (b1_addr),   .wdata_i (b1_wdata),
        .rvalid_o(b1_rvalid), .rdata_o (b1_rdata),
        .req2_i  (if_req),    .addr2_i (if_addr),
        .rvalid2_o(if_rvalid), .rdata2_o(if_rdata)
    );

    // ================= мост simple -> AXI4 =================
    wire [31:0] b_awaddr, b_wdata, b_araddr, b_rdata;
    wire [ 3:0] b_wstrb;
    wire        b_awvalid, b_awready, b_wvalid, b_wready;
    wire        b_bvalid,  b_bready,  b_rvalid, b_rready;
    wire [ 1:0] b_bresp,   b_rresp;
    wire        b_wlast;

    core_axi_bridge u_bridge (
        .clk_i         (clk_sys),
        .rst_n_i       (rst_sys_n),
        .data_req_i    (lsu_req),
        .data_we_i     (lsu_we),
        .data_be_i     (lsu_be),
        .data_addr_i   (lsu_addr),
        .data_wdata_i  (lsu_wdata),
        .data_rvalid_o (lsu_rvalid),
        .data_rdata_o  (lsu_rdata),
        .bram_req_o    (b1_req),
        .bram_we_o     (b1_we),
        .bram_be_o     (b1_be),
        .bram_addr_o   (b1_addr),
        .bram_wdata_o  (b1_wdata),
        .bram_rvalid_i (b1_rvalid),
        .bram_rdata_i  (b1_rdata),
        .m_axi_awaddr  (b_awaddr),
        .m_axi_awlen   (),
        .m_axi_awsize  (),
        .m_axi_awburst (),
        .m_axi_awlock  (),
        .m_axi_awcache (),
        .m_axi_awprot  (),
        .m_axi_awqos   (),
        .m_axi_awregion(),
        .m_axi_awvalid (b_awvalid),
        .m_axi_awready (b_awready),
        .m_axi_wdata   (b_wdata),
        .m_axi_wstrb   (b_wstrb),
        .m_axi_wlast   (b_wlast),
        .m_axi_wvalid  (b_wvalid),
        .m_axi_wready  (b_wready),
        .m_axi_bresp   (b_bresp),
        .m_axi_bvalid  (b_bvalid),
        .m_axi_bready  (b_bready),
        .m_axi_araddr  (b_araddr),
        .m_axi_arlen   (),
        .m_axi_arsize  (),
        .m_axi_arburst (),
        .m_axi_arlock  (),
        .m_axi_arcache (),
        .m_axi_arprot  (),
        .m_axi_arqos   (),
        .m_axi_arregion(),
        .m_axi_arvalid (b_arvalid),
        .m_axi_arready (b_arready),
        .m_axi_rdata   (b_rdata),
        .m_axi_rresp   (b_rresp),
        .m_axi_rlast   (1'b1),
        .m_axi_rvalid  (b_rvalid),
        .m_axi_rready  (b_rready)
    );

    // ================= перекрёстный коммутатор =================
    // ---- порты слейвов ----
    wire [31:0] a_awaddr, a_araddr, a_wdata, a_rdata;
    wire [ 3:0] a_wstrb;
    wire        a_awvalid, a_awready, a_wvalid, a_wready;
    wire        a_bvalid,  a_bready,  a_rvalid, a_rready, a_wlast, a_rlast;
    wire [ 1:0] a_bresp,   a_rresp;

    wire [31:0] p_awaddr, p_araddr, p_wdata, p_rdata;
    wire [ 3:0] p_wstrb;
    wire        p_awvalid, p_awready, p_wvalid, p_wready;
    wire        p_bvalid,  p_bready,  p_rvalid, p_rready;
    wire [ 1:0] p_bresp,   p_rresp;

    wire [31:0] v_awaddr, v_araddr, v_wdata, v_rdata;
    wire [ 3:0] v_wstrb;
    wire        v_awvalid, v_awready, v_wvalid, v_wready;
    wire        v_bvalid,  v_bready,  v_rvalid, v_rready, v_wlast;
    wire [ 1:0] v_bresp,   v_rresp;

    wire [31:0] s_awaddr, s_araddr, s_wdata, s_rdata;
    wire [ 3:0] s_wstrb;
    wire        s_awvalid, s_awready, s_wvalid, s_wready;
    wire        s_bvalid,  s_bready,  s_rvalid, s_rready, s_wlast;
    wire [ 1:0] s_bresp,   s_rresp;

    wire [31:0] t_awaddr, t_araddr, t_wdata, t_rdata;
    wire [ 3:0] t_wstrb;
    wire        t_awvalid, t_awready, t_wvalid, t_wready;
    wire        t_bvalid,  t_bready,  t_rvalid, t_rready;
    wire [ 1:0] t_bresp,   t_rresp;

    // UART (К3): AXI4-Lite от xbar M06
    wire [31:0] u_awaddr, u_araddr, u_wdata, u_rdata;
    wire [ 3:0] u_wstrb;
    wire        u_awvalid, u_awready, u_wvalid, u_wready;
    wire        u_bvalid,  u_bready,  u_rvalid, u_rready;
    wire [ 1:0] u_bresp,   u_rresp;

    wire [31:0] d_awaddr, d_araddr, d_wdata, d_rdata;
    wire [ 3:0] d_wstrb;
    wire        d_awvalid, d_awready, d_wvalid, d_wready;
    wire        d_bvalid,  d_bready,  d_rvalid, d_rready, d_wlast, d_rlast;
    wire [ 1:0] d_bresp,   d_rresp;
    wire [ 7:0] d_awlen, d_arlen;       // К2: xbar len=0/3 (single word/burst) — мост 005 обновл.
    wire [ 2:0] d_awsize, d_arsize;
    wire [ 1:0] d_awburst, d_arburst;

    soc_axi_xbar u_xbar (
        .clk_i         (clk_sys),
        .rst_n_i       (rst_sys_n),
        .audio_clk_i   (clk_audio),
        .audio_rst_n_i (rst_audio_n),
        .ddr_clk_i     (ui_clk),
        .ddr_rst_n_i   (ddr_rst_n),

        // SI (single-beat от моста)
        .s_axi_awaddr  (b_awaddr),
        .s_axi_awvalid (b_awvalid),
        .s_axi_awready (b_awready),
        .s_axi_wdata   (b_wdata),
        .s_axi_wstrb   (b_wstrb),
        .s_axi_wlast   (b_wlast),
        .s_axi_wvalid  (b_wvalid),
        .s_axi_wready  (b_wready),
        .s_axi_bresp   (b_bresp),
        .s_axi_bvalid  (b_bvalid),
        .s_axi_bready  (b_bready),
        .s_axi_araddr  (b_araddr),
        .s_axi_arvalid (b_arvalid),
        .s_axi_arready (b_arready),
        .s_axi_rdata   (b_rdata),
        .s_axi_rresp   (b_rresp),
        .s_axi_rvalid  (b_rvalid),
        .s_axi_rready  (b_rready),

        // M00 AUDIO (clk_audio)
        .m00_axi_awid  (),
        .m00_axi_awaddr  (a_awaddr), .m00_axi_awlen (), .m00_axi_awsize (),
        .m00_axi_awburst (), .m00_axi_awvalid (a_awvalid), .m00_axi_awready (a_awready),
        .m00_axi_wdata   (a_wdata),  .m00_axi_wstrb (a_wstrb),
        .m00_axi_wlast   (a_wlast),  .m00_axi_wvalid (a_wvalid), .m00_axi_wready (a_wready),
        .m00_axi_bid     (4'b0),     .m00_axi_bresp  (a_bresp),
        .m00_axi_bvalid  (a_bvalid), .m00_axi_bready  (a_bready),
        .m00_axi_arid  (),
        .m00_axi_araddr  (a_araddr), .m00_axi_arlen (), .m00_axi_arsize (),
        .m00_axi_arburst (), .m00_axi_arvalid (a_arvalid), .m00_axi_arready (a_arready),
        .m00_axi_rid     (4'b0),     .m00_axi_rdata (a_rdata),
        .m00_axi_rresp   (a_rresp),  .m00_axi_rlast (a_rlast),
        .m00_axi_rvalid  (a_rvalid), .m00_axi_rready (a_rready),

        // M01 PS/2 (clk_sys)
        .m01_axi_awaddr  (p_awaddr), .m01_axi_awvalid (p_awvalid), .m01_axi_awready (p_awready),
        .m01_axi_wdata   (p_wdata),  .m01_axi_wstrb (p_wstrb),
        .m01_axi_wvalid  (p_wvalid), .m01_axi_wready (p_wready),
        .m01_axi_bresp   (p_bresp),  .m01_axi_bvalid (p_bvalid), .m01_axi_bready (p_bready),
        .m01_axi_araddr  (p_araddr), .m01_axi_arvalid (p_arvalid), .m01_axi_arready (p_arready),
        .m01_axi_rdata   (p_rdata),  .m01_axi_rresp (p_rresp),
        .m01_axi_rvalid  (p_rvalid), .m01_axi_rready (p_rready),

        // M02 VGA (clk_sys)
        .m02_axi_awaddr  (v_awaddr), .m02_axi_awlen (), .m02_axi_awsize (),
        .m02_axi_awburst (), .m02_axi_awvalid (v_awvalid), .m02_axi_awready (v_awready),
        .m02_axi_wdata   (v_wdata),  .m02_axi_wstrb (v_wstrb),
        .m02_axi_wlast   (v_wlast),  .m02_axi_wvalid (v_wvalid), .m02_axi_wready (v_wready),
        .m02_axi_bresp   (v_bresp),  .m02_axi_bvalid (v_bvalid), .m02_axi_bready (v_bready),
        .m02_axi_araddr  (v_araddr), .m02_axi_arlen (), .m02_axi_arsize (),
        .m02_axi_arburst (), .m02_axi_arvalid (v_arvalid), .m02_axi_arready (v_arready),
        .m02_axi_rdata   (v_rdata),  .m02_axi_rresp (v_rresp),
        .m02_axi_rvalid  (v_rvalid), .m02_axi_rready (v_rready),

        // M03 SD (clk_sys)
        .m03_axi_awaddr  (s_awaddr), .m03_axi_awlen (), .m03_axi_awsize (),
        .m03_axi_awburst (), .m03_axi_awprot (), .m03_axi_awvalid (s_awvalid), .m03_axi_awready (s_awready),
        .m03_axi_wdata   (s_wdata),  .m03_axi_wstrb (s_wstrb),
        .m03_axi_wlast   (s_wlast),  .m03_axi_wvalid (s_wvalid), .m03_axi_wready (s_wready),
        .m03_axi_bresp   (s_bresp),  .m03_axi_bvalid (s_bvalid), .m03_axi_bready (s_bready),
        .m03_axi_araddr  (s_araddr), .m03_axi_arlen (), .m03_axi_arsize (),
        .m03_axi_arburst (), .m03_axi_arprot (), .m03_axi_arvalid (s_arvalid), .m03_axi_arready (s_arready),
        .m03_axi_rdata   (s_rdata),  .m03_axi_rresp (s_rresp),
        .m03_axi_rvalid  (s_rvalid), .m03_axi_rready (s_rready),

        // M04 TIMER (clk_sys)
        .m04_axi_awaddr  (t_awaddr), .m04_axi_awvalid (t_awvalid), .m04_axi_awready (t_awready),
        .m04_axi_wdata   (t_wdata),  .m04_axi_wstrb (t_wstrb),
        .m04_axi_wvalid  (t_wvalid), .m04_axi_wready (t_wready),
        .m04_axi_bresp   (t_bresp),  .m04_axi_bvalid (t_bvalid), .m04_axi_bready (t_bready),
        .m04_axi_araddr  (t_araddr), .m04_axi_arvalid (t_arvalid), .m04_axi_arready (t_arready),
        .m04_axi_rdata   (t_rdata),  .m04_axi_rresp (t_rresp),
        .m04_axi_rvalid  (t_rvalid), .m04_axi_rready (t_rready),

        // M05 DDR2 (ui_clk)
        .m05_axi_awaddr  (d_awaddr), .m05_axi_awlen (d_awlen), .m05_axi_awsize (d_awsize),
        .m05_axi_awburst (d_awburst), .m05_axi_awvalid (d_awvalid), .m05_axi_awready (d_awready),
        .m05_axi_wdata   (d_wdata),  .m05_axi_wstrb (d_wstrb),
        .m05_axi_wlast   (d_wlast),  .m05_axi_wvalid (d_wvalid), .m05_axi_wready (d_wready),
        .m05_axi_bresp   (d_bresp),  .m05_axi_bvalid (d_bvalid), .m05_axi_bready (d_bready),
        .m05_axi_araddr  (d_araddr), .m05_axi_arlen (d_arlen), .m05_axi_arsize (d_arsize),
        .m05_axi_arburst (d_arburst), .m05_axi_arvalid (d_arvalid), .m05_axi_arready (d_arready),
        .m05_axi_rdata   (d_rdata),  .m05_axi_rresp (d_rresp),
        .m05_axi_rlast   (d_rlast),  .m05_axi_rvalid (d_rvalid), .m05_axi_rready (d_rready),

        // M06 UART (clk_sys; К3)
        .m06_axi_awaddr  (u_awaddr), .m06_axi_awvalid (u_awvalid), .m06_axi_awready (u_awready),
        .m06_axi_wdata   (u_wdata),  .m06_axi_wstrb (u_wstrb),
        .m06_axi_wvalid  (u_wvalid), .m06_axi_wready (u_wready),
        .m06_axi_bresp   (u_bresp),  .m06_axi_bvalid (u_bvalid), .m06_axi_bready (u_bready),
        .m06_axi_araddr  (u_araddr), .m06_axi_arvalid (u_arvalid), .m06_axi_arready (u_arready),
        .m06_axi_rdata   (u_rdata),  .m06_axi_rresp (u_rresp),
        .m06_axi_rvalid  (u_rvalid), .m06_axi_rready (u_rready)
    );

    // ================= слейвы =================
    // ---- AUDIO (clk_audio) ----
    wire audio_irq;
    audio_ctrl_axi u_audio (
        .clk      (clk_audio),
        .rst_n    (rst_audio_n),
        .s_axi_awid   (4'b0), .s_axi_awaddr (a_awaddr),
        .s_axi_awlen  (8'd0), .s_axi_awsize (3'b010), .s_axi_awburst (2'b01),
        .s_axi_awvalid(a_awvalid), .s_axi_awready (a_awready),
        .s_axi_wdata  (a_wdata),  .s_axi_wstrb  (a_wstrb),
        .s_axi_wlast  (a_wlast),  .s_axi_wvalid  (a_wvalid), .s_axi_wready (a_wready),
        .s_axi_bid    (), .s_axi_bresp   (a_bresp),
        .s_axi_bvalid (a_bvalid), .s_axi_bready (a_bready),
        .s_axi_arid   (4'b0), .s_axi_araddr (a_araddr),
        .s_axi_arlen  (8'd0), .s_axi_arsize (3'b010), .s_axi_arburst (2'b01),
        .s_axi_arvalid(a_arvalid), .s_axi_arready (a_arready),
        .s_axi_rdata  (a_rdata), .s_axi_rresp (a_rresp),
        .s_axi_rid    (), .s_axi_rlast (a_rlast),
        .s_axi_rvalid (a_rvalid), .s_axi_rready (a_rready),
        .irq     (audio_irq),
        .aud_pwm (o_aud_pwm),
        .aud_en  (o_aud_en)
    );

    // ---- PS/2 (clk_sys) ----
    wire ps2_irq;
    ps2_axi u_ps2 (
        .clk_i   (clk_sys),
        .rst_n_i (rst_sys_n),
        .s_axi_awaddr (p_awaddr), .s_axi_awvalid (p_awvalid), .s_axi_awready (p_awready),
        .s_axi_wdata  (p_wdata),  .s_axi_wstrb  (p_wstrb),
        .s_axi_wvalid (p_wvalid), .s_axi_wready  (p_wready),
        .s_axi_bresp  (p_bresp),  .s_axi_bvalid  (p_bvalid), .s_axi_bready (p_bready),
        .s_axi_araddr (p_araddr), .s_axi_arvalid (p_arvalid), .s_axi_arready (p_arready),
        .s_axi_rdata  (p_rdata),  .s_axi_rresp   (p_rresp),
        .s_axi_rvalid (p_rvalid), .s_axi_rready  (p_rready),
        .ps2_clk_i  (i_ps2_clk),
        .ps2_data_i (i_ps2_data),
        .irq_o      (ps2_irq)
    );

    // ---- VGA (aclk=clk_sys, pixel= pixel_clk) ----
    wire vga_frame_ready;
    vga_axi_top u_vga (
        .aclk      (clk_sys),
        .areset_n  (rst_sys_n),
        .pixel_clk (pixel_clk),
        .pix_rst_n (rst_pix_n),
        .s_axi_awaddr (v_awaddr), .s_axi_awsize (3'b010), .s_axi_awlen (8'd0),
        .s_axi_awburst(2'b01),   .s_axi_awvalid(v_awvalid), .s_axi_awready (v_awready),
        .s_axi_wdata  (v_wdata), .s_axi_wstrb  (v_wstrb),  .s_axi_wlast  (v_wlast),
        .s_axi_wvalid (v_wvalid), .s_axi_wready (v_wready),
        .s_axi_bresp  (v_bresp), .s_axi_bvalid (v_bvalid), .s_axi_bready (v_bready),
        .s_axi_araddr (v_araddr), .s_axi_arsize (3'b010),
        .s_axi_arvalid(v_arvalid), .s_axi_arready (v_arready),
        .s_axi_rdata  (v_rdata), .s_axi_rresp (v_rresp),
        .s_axi_rvalid (v_rvalid), .s_axi_rready (v_rready),
        .VGA_R     (o_vga_r),
        .VGA_G     (o_vga_g),
        .VGA_B     (o_vga_b),
        .VGA_HS    (o_vga_hs),
        .VGA_VS    (o_vga_vs),
        .disp_enbl (),
        .read_page (),
        .frame_ready(vga_frame_ready)
    );

    // ---- SD (clk_sys) ----
    // sdcard_pwr_n в sd_axi_top отсутствует (референс fpga_top.v держит 1'b0 — питание вкл)
    assign o_sd_pwr_n = 1'b0;

    sd_axi_top #( .SIMULATE(SIMULATE) ) u_sd (
        .clk_i   (clk_sys),
        .rst_n_i (rst_sys_n),
        .sdclk   (o_sd_clk),
        .sdcmd   (io_sd_cmd),
        .sddat0  (i_sd_dat0),
        .awaddr_i (s_awaddr), .awprot_i (3'b000),
        .awvalid_i(s_awvalid), .awready_o (s_awready),
        .awlen_i  (8'd0), .awburst_i (2'd1), .awsize_i (2'd2),
        .wdata_i  (s_wdata), .wstrb_i (s_wstrb), .wlast_i (s_wlast),
        .wvalid_i (s_wvalid), .wready_o (s_wready),
        .bvalid_o (s_bvalid), .bready_i (s_bready), .bresp_o (s_bresp),
        .araddr_i (s_araddr), .arprot_i (3'b000),
        .arvalid_i(s_arvalid), .arready_o (s_arready),
        .arlen_i  (8'd0), .arburst_i (2'd1), .arsize_i (2'd2),
        .rdata_o  (s_rdata), .rresp_o (s_rresp), .rlast_o (),
        .rvalid_o (s_rvalid), .rready_i (s_rready)
    );

    // ---- TIMER: AXI4-Lite -> APB (clk_sys) ----
    wire [11:0] apb_paddr;
    wire [31:0] apb_pwdata, apb_prdata;
    wire        apb_pwrite, apb_psel, apb_penable, apb_pready, apb_pslverr;
    wire [ 3:0] timer_irq;

    axi_lite_apb_bridge u_timer_br (
        .clk_i   (clk_sys),
        .rst_n_i (rst_sys_n),
        .s_axi_awaddr (t_awaddr), .s_axi_awvalid (t_awvalid), .s_axi_awready (t_awready),
        .s_axi_wdata  (t_wdata),  .s_axi_wstrb  (t_wstrb),
        .s_axi_wvalid (t_wvalid), .s_axi_wready  (t_wready),
        .s_axi_bresp  (t_bresp),  .s_axi_bvalid  (t_bvalid), .s_axi_bready (t_bready),
        .s_axi_araddr (t_araddr), .s_axi_arvalid (t_arvalid), .s_axi_arready (t_arready),
        .s_axi_rdata  (t_rdata),  .s_axi_rresp   (t_rresp),
        .s_axi_rvalid (t_rvalid), .s_axi_rready  (t_rready),
        .PADDR   (apb_paddr),
        .PWDATA  (apb_pwdata),
        .PWRITE  (apb_pwrite),
        .PSEL    (apb_psel),
        .PENABLE (apb_penable),
        .PRDATA  (apb_prdata),
        .PREADY  (apb_pready),
        .PSLVERR (apb_pslverr)
    );

    apb_timer #(
        .APB_ADDR_WIDTH(12),
        .TIMER_CNT     (2)
    ) u_timer (
        .HCLK    (clk_sys),
        .HRESETn (rst_sys_n),
        .PADDR   (apb_paddr),
        .PWDATA  (apb_pwdata),
        .PWRITE  (apb_pwrite),
        .PSEL    (apb_psel),          // мост держит PSEL на всю транзакцию
        .PENABLE (apb_penable),
        .PRDATA  (apb_prdata),
        .PREADY  (apb_pready),
        .PSLVERR (apb_pslverr),
        .irq_o   (timer_irq)
    );

    // ---- UART (К3): AXI4-Lite -> APB (16750), окно 0x6000_0000 ----
    // Копия примера запуска ядра (miriscv testsoc/apb_uart, VHDL дословно).
    // 115200 8N1 @80 МГц: DIVIDER = 80e6/(16*115200) = 43.4 -> DLL=0x2B, DLM=0.
    wire [11:0] uapb_paddr;
    wire [31:0] uapb_pwdata, uapb_prdata;
    wire        uapb_pwrite, uapb_psel, uapb_penable, uapb_pready, uapb_pslverr;
    wire        uart_irq;

    axi_lite_apb_bridge u_uart_br (
        .clk_i   (clk_sys),
        .rst_n_i (rst_sys_n),
        .s_axi_awaddr (u_awaddr), .s_axi_awvalid (u_awvalid), .s_axi_awready (u_awready),
        .s_axi_wdata  (u_wdata),  .s_axi_wstrb  (u_wstrb),
        .s_axi_wvalid (u_wvalid), .s_axi_wready  (u_wready),
        .s_axi_bresp  (u_bresp),  .s_axi_bvalid  (u_bvalid), .s_axi_bready (u_bready),
        .s_axi_araddr (u_araddr), .s_axi_arvalid (u_arvalid), .s_axi_arready (u_arready),
        .s_axi_rdata  (u_rdata),  .s_axi_rresp   (u_rresp),
        .s_axi_rvalid (u_rvalid), .s_axi_rready  (u_rready),
        .PADDR   (uapb_paddr),
        .PWDATA  (uapb_pwdata),
        .PWRITE  (uapb_pwrite),
        .PSEL    (uapb_psel),
        .PENABLE (uapb_penable),
        .PRDATA  (uapb_prdata),
        .PREADY  (uapb_pready),
        .PSLVERR (uapb_pslverr)
    );

    apb_uart u_uart (
        .CLK    (clk_sys),
        .RSTN   (rst_sys_n),
        .PSEL   (uapb_psel),
        .PENABLE(uapb_penable),
        .PWRITE (uapb_pwrite),
        .PADDR  (uapb_paddr[2:0]),
        .PWDATA (uapb_pwdata),
        .PRDATA (uapb_prdata),
        .PREADY (uapb_pready),
        .PSLVERR(uapb_pslverr),
        .INT    (uart_irq),
        .OUT1N  (),
        .OUT2N  (),
        .RTSN   (),
        .DTRN   (),
        .CTSN   (1'b1),       // модемные входы не используются (16750)
        .DSRN   (1'b1),
        .DCDN   (1'b1),
        .RIN    (1'b1),
        .SIN    (i_uart_rx),
        .SOUT   (o_uart_tx)
    );

    // ---- DDR2 (ui_clk; мост 005 обновлённый — К2, single-word/128-бит) ----
    ddr2_axi_top u_ddr2 (
        .clk_i     (ui_clk),
        .sys_clk_i (clk_av_200),         // MIG: 200 МГц (clk_out4; InputClkFreq 200.02 из mig_a.prj)
        .rst_n_i   (ddr_rst_n),
        .ui_clk_out        (ui_clk),
        .ui_clk_sync_rst_out(ui_clk_sync_rst),
        .s_axi_awaddr  (d_awaddr), .s_axi_awlen (d_awlen[2:0]), .s_axi_awsize (d_awsize),
        .s_axi_awburst (d_awburst), .s_axi_awvalid (d_awvalid), .s_axi_awready (d_awready),
        .s_axi_wdata   (d_wdata),  .s_axi_wstrb  (d_wstrb),
        .s_axi_wlast   (d_wlast),  .s_axi_wvalid  (d_wvalid), .s_axi_wready (d_wready),
        .s_axi_bresp   (d_bresp),  .s_axi_bvalid  (d_bvalid), .s_axi_bready (d_bready),
        .s_axi_araddr  (d_araddr), .s_axi_arlen (d_arlen[2:0]), .s_axi_arsize (d_arsize),
        .s_axi_arburst (d_arburst), .s_axi_arvalid (d_arvalid), .s_axi_arready (d_arready),
        .ddr2_dq      (io_ddr2_dq),
        .ddr2_dqs_n   (io_ddr2_dqs_n),
        .ddr2_dqs_p   (io_ddr2_dqs_p),
        .ddr2_addr    (o_ddr2_addr),
        .ddr2_ba      (o_ddr2_ba),
        .ddr2_ras_n   (o_ddr2_ras_n),
        .ddr2_cas_n   (o_ddr2_cas_n),
        .ddr2_we_n    (o_ddr2_we_n),
        .ddr2_ck_p    (o_ddr2_ck_p),
        .ddr2_ck_n    (o_ddr2_ck_n),
        .ddr2_cke     (o_ddr2_cke),
        .ddr2_cs_n    (o_ddr2_cs_n),
        .ddr2_dm      (o_ddr2_dm),
        .ddr2_odt     (o_ddr2_odt)
    );

    // ================= IRQ-карта =================
    // [0]=PS2 (clk_sys), [1]=audio (2FF), [2..5]=timer, [6]=vga (2FF), [7]=uart (clk_sys, К3)
    logic audio_irq_s0, audio_irq_s1;
    logic vga_irq_s0,   vga_irq_s1;

    always_ff @(posedge clk_sys or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            audio_irq_s0 <= 1'b0;
            audio_irq_s1 <= 1'b0;
            vga_irq_s0   <= 1'b0;
            vga_irq_s1   <= 1'b0;
        end else begin
            audio_irq_s0 <= audio_irq;
            audio_irq_s1 <= audio_irq_s0;
            vga_irq_s0   <= vga_frame_ready;
            vga_irq_s1   <= vga_irq_s0;
        end
    end

    assign irq_vec = { 8'b00000000, uart_irq, vga_irq_s1, timer_irq, audio_irq_s1, ps2_irq };

endmodule