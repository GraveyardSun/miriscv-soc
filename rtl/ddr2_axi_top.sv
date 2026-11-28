// ddr2_axi_top: AXI4 slave (32-bit) wrapper around the MIG DDR2 controller.
//
// Top-level integration (FR-1): instantiates the AXI4->MIG-native-UI bridge
// (riddr2_axi_bridge) and the MIG core, exposing the DDR2 physical pins.
//
// Clocking model (see FR-1): clk_i is the AXI/bridge clock, sys_clk_i feeds the
// MIG reference clock. The bridge runs on ui_clk (the MIG user clock), so the
// AXI side and the memory interface share the same synchronous domain; in the
// reference testbench clk_i is driven directly from ui_clk.

module ddr2_axi_top #(
    parameter int unsigned AW = 32,
    parameter int unsigned DW = 32
)(
    // ---- System / AXI clock ----
    input  wire               clk_i,
    input  wire               sys_clk_i,
    input  wire               rst_n_i,

    // 008-INTEG (T4): ui_clk/ui_clk_sync_rst выведены наружу для
    // AXI Interconnect MI (домен памяти) и сброса порта. Синхронизировать с веткой 005.
    output wire               ui_clk_out,
    output wire               ui_clk_sync_rst_out,

    // ---- AXI4 slave ----
    input  wire [AW-1:0]      s_axi_awaddr,
    input  wire [2:0]         s_axi_awlen,
    input  wire [2:0]         s_axi_awsize,
    input  wire [1:0]         s_axi_awburst,
    input  wire               s_axi_awvalid,
    output wire               s_axi_awready,
    input  wire [DW-1:0]      s_axi_wdata,
    input  wire [DW/8-1:0]    s_axi_wstrb,
    input  wire               s_axi_wlast,
    input  wire               s_axi_wvalid,
    output wire               s_axi_wready,
    output wire [1:0]         s_axi_bresp,
    output wire               s_axi_bvalid,
    input  wire               s_axi_bready,
    input  wire [AW-1:0]      s_axi_araddr,
    input  wire [2:0]         s_axi_arlen,
    input  wire [2:0]         s_axi_arsize,
    input  wire [1:0]         s_axi_arburst,
    input  wire               s_axi_arvalid,
    output wire               s_axi_arready,
    output wire [DW-1:0]      s_axi_rdata,
    output wire [1:0]         s_axi_rresp,
    output wire               s_axi_rlast,
    output wire               s_axi_rvalid,
    input  wire               s_axi_rready,

    // ---- DDR2 physical interface (to ddr2_model / device) ----
    inout  wire [15:0]        ddr2_dq,
    inout  wire [1:0]         ddr2_dqs_n,
    inout  wire [1:0]         ddr2_dqs_p,
    output wire [12:0]        ddr2_addr,
    output wire [2:0]         ddr2_ba,
    output wire               ddr2_ras_n,
    output wire               ddr2_cas_n,
    output wire               ddr2_we_n,
    output wire [0:0]         ddr2_ck_p,
    output wire [0:0]         ddr2_ck_n,
    output wire [0:0]         ddr2_cke,
    output wire [0:0]         ddr2_cs_n,
    output wire [1:0]         ddr2_dm,
    output wire [0:0]         ddr2_odt
);

    // ---- MIG native UI interconnect ----
    wire        ui_clk;
    wire        ui_clk_sync_rst;
    wire        init_calib_complete;

    // 008-INTEG (T4): проброс наружу (см. порты)
    assign ui_clk_out          = ui_clk;
    assign ui_clk_sync_rst_out = ui_clk_sync_rst;

    wire [26:0] app_addr;
    wire [2:0]  app_cmd;
    wire        app_en;
    wire        app_rdy;
    wire        app_wdf_rdy;
    wire [63:0] app_wdf_data;
    wire [7:0]  app_wdf_mask;
    wire        app_wdf_end;
    wire        app_wdf_wren;
    wire [63:0] app_rd_data;
    wire        app_rd_data_end;
    wire        app_rd_data_valid;

    // ------------------------------------------------------------------
    // AXI4 -> MIG bridge (runs on ui_clk; clk_i == ui_clk in the reference
    // testbench).
    // ------------------------------------------------------------------
    ddr2_axi_bridge #(
        .AW     (AW),
        .DW     (DW)
    ) u_bridge (
        .s_axi_aclk         (clk_i),
        .s_axi_aresetn      (rst_n_i),
        .s_axi_awaddr       (s_axi_awaddr),
        .s_axi_awlen        (s_axi_awlen),
        .s_axi_awsize       (s_axi_awsize),
        .s_axi_awburst      (s_axi_awburst),
        .s_axi_awvalid      (s_axi_awvalid),
        .s_axi_awready      (s_axi_awready),
        .s_axi_wdata        (s_axi_wdata),
        .s_axi_wstrb        (s_axi_wstrb),
        .s_axi_wlast        (s_axi_wlast),
        .s_axi_wvalid       (s_axi_wvalid),
        .s_axi_wready       (s_axi_wready),
        .s_axi_bresp        (s_axi_bresp),
        .s_axi_bvalid       (s_axi_bvalid),
        .s_axi_bready       (s_axi_bready),
        .s_axi_araddr       (s_axi_araddr),
        .s_axi_arlen        (s_axi_arlen),
        .s_axi_arsize       (s_axi_arsize),
        .s_axi_arburst      (s_axi_arburst),
        .s_axi_arvalid      (s_axi_arvalid),
        .s_axi_arready      (s_axi_arready),
        .s_axi_rdata        (s_axi_rdata),
        .s_axi_rresp        (s_axi_rresp),
        .s_axi_rlast        (s_axi_rlast),
        .s_axi_rvalid       (s_axi_rvalid),
        .s_axi_rready       (s_axi_rready),
        .ui_clk             (ui_clk),
        .ui_clk_sync_rst    (ui_clk_sync_rst),
        .init_calib_complete(init_calib_complete),
        .app_addr           (app_addr),
        .app_cmd            (app_cmd),
        .app_en             (app_en),
        .app_rdy            (app_rdy),
        .app_wdf_rdy        (app_wdf_rdy),
        .app_wdf_data       (app_wdf_data),
        .app_wdf_mask       (app_wdf_mask),
        .app_wdf_end        (app_wdf_end),
        .app_wdf_wren       (app_wdf_wren),
        .app_rd_data        (app_rd_data),
        .app_rd_data_end    (app_rd_data_end),
        .app_rd_data_valid  (app_rd_data_valid),
        .ready_mem          ()
    );

    // ------------------------------------------------------------------
    // MIG core
    // ------------------------------------------------------------------
    mig u_mig (
        .ddr2_addr          (ddr2_addr),
        .ddr2_ba            (ddr2_ba),
        .ddr2_cas_n         (ddr2_cas_n),
        .ddr2_ck_n          (ddr2_ck_n),
        .ddr2_ck_p          (ddr2_ck_p),
        .ddr2_cke           (ddr2_cke),
        .ddr2_ras_n         (ddr2_ras_n),
        .ddr2_we_n          (ddr2_we_n),
        .ddr2_dq            (ddr2_dq),
        .ddr2_dqs_n         (ddr2_dqs_n),
        .ddr2_dqs_p         (ddr2_dqs_p),
        .init_calib_complete(init_calib_complete),
        .ddr2_cs_n          (ddr2_cs_n),
        .ddr2_dm            (ddr2_dm),
        .ddr2_odt           (ddr2_odt),
        .app_addr           (app_addr),
        .app_cmd            (app_cmd),
        .app_en             (app_en),
        .app_wdf_data       (app_wdf_data),
        .app_wdf_end        (app_wdf_end),
        .app_wdf_mask       (app_wdf_mask),
        .app_wdf_wren       (app_wdf_wren),
        .app_rd_data        (app_rd_data),
        .app_rd_data_end    (app_rd_data_end),
        .app_rd_data_valid  (app_rd_data_valid),
        .app_rdy            (app_rdy),
        .app_wdf_rdy        (app_wdf_rdy),
        .app_sr_req         (1'b0),
        .app_ref_req        (1'b0),
        .app_zq_req         (1'b0),
        .app_sr_active      (),
        .app_ref_ack        (),
        .app_zq_ack         (),
        .ui_clk             (ui_clk),
        .ui_clk_sync_rst    (ui_clk_sync_rst),
        .sys_clk_i          (sys_clk_i),
        .sys_rst            (rst_n_i)
    );

endmodule