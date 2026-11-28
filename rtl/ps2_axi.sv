// ps2_axi: AXI4-Lite slave-обёртка над ps2_sb_ctrl (+ PS2Receiver внутри).
//
// 008-soc FR-9:
//   - регионы addr[7:0]: 0x00 SCANCODE (RO), 0x04 STATUS (RO, b0 = скан-код не прочитан),
//     0x24 CLEAR (WO); остальное -> SLVERR.
//   - IRQ = флаг непрочитанного скан-кода (interrupt_request_o); снятие — чтением
//     SCANCODE/STATUS (поведение ps2_sb_ctrl).
//   - PS2Receiver.sv и ps2_sb_ctrl.sv — дословные копии из work/ps2/RTL.
//
// Адресная логика ps2_sb_ctrl использует addr[31:24]: 0x00 — «чтение сняло флаг»,
// 0x24 — «запись CLEAR». Обёртка форсирует старший байт (0x00 для чтений, 0x24 для
// очистки), младший байт — реальный офсет регистра.

module ps2_axi (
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

    // ---- PS/2 physical ----
    input  logic        ps2_clk_i,
    input  logic        ps2_data_i,

    // ---- IRQ (флаг непрочитанного скан-кода) ----
    output logic        irq_o
);

    localparam OKAY   = 2'b00;
    localparam SLVERR = 2'b10;

    // ---- FSM: AXI4-Lite read/write ----
    typedef enum logic [2:0] {
        S_IDLE,
        S_WACC,      // AW+W приняты -> pulse sb_req
        S_WRESP,     // BVALID
        S_RACC,      // AR принят -> pulse sb_req
        S_RRESP      // RVALID
    } fsm_t;

    fsm_t state;

    logic [31:0] awaddr_q;   // захват адреса в момент приёма AW
    logic [31:0] araddr_q;
    logic        w_ok_q;     // целевой регистр записи легален (0x24)
    logic        r_ok_q;     // целевой регистр чтения легален (0x00/0x04)
    logic        req_pulse;  // sb_req на один такт

    // -------- сигналы simple-bus для ps2_sb_ctrl --------
    logic        sb_req;
    logic [31:0] sb_addr;
    logic [31:0] sb_wdata;
    logic        sb_wen;
    logic [31:0] sb_rdata;
    logic        sb_irq;

    wire w_hs_acc = (state == S_IDLE) && s_axi_awvalid && s_axi_wvalid;

    assign s_axi_awready = (state == S_IDLE) && s_axi_wvalid;
    assign s_axi_wready  = (state == S_IDLE) && s_axi_awvalid;
    assign s_axi_bvalid  = (state == S_WRESP);
    assign s_axi_bresp   = w_ok_q ? OKAY : SLVERR;
    assign s_axi_arready = (state == S_IDLE);
    assign s_axi_rvalid  = (state == S_RRESP);
    assign s_axi_rresp   = r_ok_q ? OKAY : SLVERR;
    assign s_axi_rdata   = sb_rdata;

    // Форсирование addr[31:24] для ps2_sb_ctrl (см. шапку модуля):
    //   запись CLEAR:  старший байт 0x24, офсет 0x24
    //   чтение 0x00/0x04: старший байт 0x00, офсет реальный
    assign sb_addr  = (state == S_WACC) ? {8'h24, awaddr_q[23:0]}
                                        : {8'h00, araddr_q[23:0]};
    assign sb_wdata = s_axi_wdata;
    assign sb_wen   = (state == S_WACC) && req_pulse;
    assign sb_req   = ((state == S_WACC) || (state == S_RACC)) && req_pulse;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state     <= S_IDLE;
            awaddr_q  <= '0;
            araddr_q  <= '0;
            w_ok_q    <= 1'b0;
            r_ok_q    <= 1'b0;
            req_pulse <= 1'b0;
        end else begin
            req_pulse <= 1'b0;
            case (state)
            S_IDLE: begin
                if (s_axi_awvalid && s_axi_wvalid) begin
                    awaddr_q  <= s_axi_awaddr;
                    w_ok_q    <= (s_axi_awaddr[7:0] == 8'h24) &&
                                 (s_axi_awaddr[1:0] == 2'b00);
                    req_pulse <= 1'b1;
                    state     <= S_WACC;
                end else if (s_axi_arvalid) begin
                    araddr_q  <= s_axi_araddr;
                    r_ok_q    <= ((s_axi_araddr[7:0] == 8'h00) ||
                                  (s_axi_araddr[7:0] == 8'h04)) &&
                                 (s_axi_araddr[1:0] == 2'b00);
                    req_pulse <= 1'b1;
                    state     <= S_RACC;
                end
            end
            S_WACC:   state <= S_WRESP;
            S_WRESP: begin
                if (s_axi_bready) state <= S_IDLE;
            end
            S_RACC:   state <= S_RRESP;
            S_RRESP: begin
                if (s_axi_rready) state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end

    // ---- ps2_sb_ctrl (дословная копия) ----
    ps2_sb_ctrl u_ps2 (
        .clk_i              ( clk_i   ),
        .rst_i              ( ~rst_n_i ),
        .addr_i             ( sb_addr  ),
        .req_i              ( sb_req   ),
        .write_data_i       ( sb_wdata ),
        .write_enable_i     ( sb_wen   ),
        .read_data_o        ( sb_rdata ),
        .interrupt_request_o( sb_irq   ),
        .interrupt_return_i ( 1'b0     ),
        .kclk_i             ( ps2_clk_i  ),
        .kdata_i            ( ps2_data_i )
    );

    assign irq_o = sb_irq;

endmodule