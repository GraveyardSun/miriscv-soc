// axi_lite_apb_bridge: AXI4-Lite slave (от интерконнекта) -> APB master.
//
// 008-soc FR-10: связывает AXI4-Lite порт интерконнекта (timer, база 0x5000_0000)
// с APB-слейвом apb_timer (APB_ADDR_WIDTH=12). PREADY/PSLVERR поддерживаются:
// неуспешный APB-доступ (PSLVERR) возвращается как BRESP/RRESP SLVERR.
// PADDR = s_axi_awaddr[11:0] (регион 4 КБ); PSEL удерживается на время APB-транзакции.

module axi_lite_apb_bridge #(
    parameter int unsigned APB_AW = 12
)(
    input  logic        clk_i,
    input  logic        rst_n_i,

    // ---- AXI4-Lite slave ----
    input  logic [31:0] s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [ 3:0] s_axi_wstrb,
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

    // ---- APB master ----
    output logic [APB_AW-1:0] PADDR,
    output logic        [31:0] PWDATA,
    output logic               PWRITE,
    output logic               PSEL,
    output logic               PENABLE,
    input  logic        [31:0] PRDATA,
    input  logic               PREADY,
    input  logic               PSLVERR
);

    localparam OKAY   = 2'b00;
    localparam SLVERR = 2'b10;

    typedef enum logic [2:0] {
        S_IDLE,
        S_WSETUP,    // APB setup (PSEL=1, PENABLE=0)
        S_WACC,      // APB access (PENABLE=1), wait PREADY
        S_WRESP,     // BVALID
        S_RSETUP,
        S_RACC,
        S_RRESP      // RVALID
    } fsm_t;

    fsm_t state;

    logic [APB_AW-1:0] paddr_q;
    logic [31:0]       pwdata_q;
    logic              pslverr_q;
    logic [31:0]       prdata_q;

    logic              w_hs;    // AW+W accepted
    assign w_hs = s_axi_awvalid && s_axi_awready && s_axi_wvalid && s_axi_wready;

    assign s_axi_awready = (state == S_IDLE) && s_axi_wvalid;
    assign s_axi_wready  = (state == S_IDLE) && s_axi_awvalid;
    assign s_axi_bvalid  = (state == S_WRESP);
    assign s_axi_bresp   = pslverr_q ? SLVERR : OKAY;
    assign s_axi_arready = (state == S_IDLE);
    assign s_axi_rvalid  = (state == S_RRESP);
    assign s_axi_rdata   = prdata_q;
    assign s_axi_rresp   = pslverr_q ? SLVERR : OKAY;

    assign PADDR   = paddr_q;
    assign PWDATA  = pwdata_q;
    assign PWRITE  = (state == S_WSETUP) || (state == S_WACC);
    assign PSEL    = (state != S_IDLE);
    assign PENABLE = (state == S_WACC) || (state == S_RACC);

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state     <= S_IDLE;
            paddr_q   <= '0;
            pwdata_q  <= '0;
            pslverr_q <= 1'b0;
            prdata_q  <= '0;
        end else begin
            case (state)
            S_IDLE: begin
                if (s_axi_awvalid && s_axi_wvalid) begin
                    paddr_q   <= s_axi_awaddr[APB_AW-1:0];
                    pwdata_q  <= s_axi_wdata;
                    state     <= S_WSETUP;
                end else if (s_axi_arvalid) begin
                    paddr_q <= s_axi_araddr[APB_AW-1:0];
                    state   <= S_RSETUP;
                end
            end
            S_WSETUP: state <= S_WACC;
            S_WACC: begin
                if (PREADY) begin
                    pslverr_q <= PSLVERR;
                    state     <= S_WRESP;
                end
            end
            S_WRESP: begin
                if (s_axi_bready) state <= S_IDLE;
            end
            S_RSETUP: state <= S_RACC;
            S_RACC: begin
                if (PREADY) begin
                    prdata_q  <= PRDATA;
                    pslverr_q <= PSLVERR;
                    state     <= S_RRESP;
                end
            end
            S_RRESP: begin
                if (s_axi_rready) state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end

endmodule