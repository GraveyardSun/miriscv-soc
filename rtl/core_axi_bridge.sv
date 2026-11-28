// core_axi_bridge: simple data-bus of miriscv_core -> AXI4 master (single-beat).
//
// 008-soc FR-4:
//   - декодер регионов: addr[31:28]==0 -> BRAM (порт 1), иначе -> AXI4.
//   - транзакции single-beat: len=0, burst INCR, size=0/1/2 по be (byte/half/word),
//     wstrb = be.
//   - отклик ядру: rvalid по RVALID (чтение) / BVALID (запись); rdata = RDATA;
//     RRESP/BRESP SLVERR не различается (v1: ядру возвращаются данные 0).
//   - не более одной outstanding-транзакции; данные шины ядра держатся до ответа.
//
// Ядро держит data_req_i до data_rvalid_o (miriscv_lsu.sv:
// data_req_o = lsu_req_i & ~lsu_kill_i & ~data_rvalid_i), поэтому мост принимает
// новый запрос только в IDLE.

module core_axi_bridge (
    input  logic        clk_i,
    input  logic        rst_n_i,

    // ---- simple data bus (miriscv LSU) ----
    input  logic        data_req_i,
    input  logic        data_we_i,
    input  logic [3:0]  data_be_i,
    input  logic [31:0] data_addr_i,
    input  logic [31:0] data_wdata_i,
    output logic        data_rvalid_o,
    output logic [31:0] data_rdata_o,

    // ---- BRAM port 1 (native, addr[31:28]==0) ----
    output logic        bram_req_o,
    output logic        bram_we_o,
    output logic [3:0]  bram_be_o,
    output logic [31:0] bram_addr_o,
    output logic [31:0] bram_wdata_o,
    input  logic        bram_rvalid_i,
    input  logic [31:0] bram_rdata_i,

    // ---- AXI4 master (single-beat) ----
    output logic [31:0] m_axi_awaddr,
    output logic [ 7:0] m_axi_awlen,
    output logic [ 2:0] m_axi_awsize,
    output logic [ 1:0] m_axi_awburst,
    output logic        m_axi_awlock,
    output logic [ 3:0] m_axi_awcache,
    output logic [ 2:0] m_axi_awprot,
    output logic [ 3:0] m_axi_awqos,
    output logic [ 1:0] m_axi_awregion,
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
    output logic        m_axi_arlock,
    output logic [ 3:0] m_axi_arcache,
    output logic [ 2:0] m_axi_arprot,
    output logic [ 3:0] m_axi_arqos,
    output logic [ 1:0] m_axi_arregion,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [ 1:0] m_axi_rresp,
    input  logic        m_axi_rlast,
    input  logic        m_axi_rvalid,
    output logic        m_axi_rready
);

    localparam logic [1:0] INCR = 2'b01;

    typedef enum logic [2:0] {
        S_IDLE,
        S_AR_START,  // read: AR issued, wait arready
        S_AR_WAIT,   // read: wait rvalid
        S_RDONE,     // read: pulse rvalid to core
        S_AW,        // write: AW+W issued, wait awready&wready
        S_BRESP,     // write: wait bvalid
        S_WDONE      // write: pulse rvalid to core
    } fsm_t;

    fsm_t state;

    logic        req_is_bram;   // sampled at S_IDLE
    logic        req_we;
    logic [31:0] req_wdata;
    logic [ 3:0] req_be;
    logic [31:0] req_addr_q;
    logic [31:0] rd_rdata_q;    // latched RDATA (AXI read)

    // size from byte-enables (LSU: 1111 -> word, 0011/1100 -> half, single -> byte)
    logic [2:0] ax_size;
    always_comb begin
        casez (req_be)
            4'b1111:      ax_size = 3'b010; // word
            4'b??1:       ax_size = 3'b001; // half (be[1:0])
            4'b1?0?:      ax_size = 3'b001; // half (be[3:2])
            default:      ax_size = 3'b000; // byte (или 0000 -> no-op)
        endcase
    end

    wire axi_wr_ok   = (state == S_AW) || (state == S_BRESP) || (state == S_WDONE);

    // ---- BRAM path: комбинационный пропуск запроса (rvalid из BRAM) ----
    assign bram_req_o   = (state == S_IDLE) && req_is_bram && data_req_i;
    assign bram_we_o    = data_we_i;
    assign bram_be_o    = data_be_i;
    assign bram_addr_o  = data_addr_i;
    assign bram_wdata_o = data_wdata_i;

    // ---- AXI master outputs ----
    assign m_axi_awaddr   = req_addr_q;
    assign m_axi_awlen    = 8'd0;
    assign m_axi_awsize   = ax_size;
    assign m_axi_awburst  = INCR;
    assign m_axi_awlock   = 1'b0;
    assign m_axi_awcache  = 4'b0011;
    assign m_axi_awprot   = 3'b000;
    assign m_axi_awqos    = 4'b0000;
    assign m_axi_awregion = 2'b00;
    assign m_axi_awvalid  = (state == S_AW);
    assign m_axi_wdata    = req_wdata;
    assign m_axi_wstrb    = req_be;
    assign m_axi_wlast    = 1'b1;
    assign m_axi_wvalid   = (state == S_AW);
    assign m_axi_bready   = (state == S_BRESP);

    assign m_axi_araddr   = req_addr_q;
    assign m_axi_arlen    = 8'd0;
    assign m_axi_arsize   = ax_size;
    assign m_axi_arburst  = INCR;
    assign m_axi_arlock   = 1'b0;
    assign m_axi_arcache  = 4'b0011;
    assign m_axi_arprot   = 3'b000;
    assign m_axi_arqos    = 4'b0000;
    assign m_axi_arregion = 2'b00;
    assign m_axi_arvalid  = (state == S_AR_START);
    assign m_axi_rready   = (state == S_AR_WAIT);

    // ---- response to core ----
    assign data_rvalid_o = (state == S_RDONE) || (state == S_WDONE) || bram_rvalid_i;
    assign data_rdata_o  = bram_rvalid_i ? bram_rdata_i : rd_rdata_q;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state       <= S_IDLE;
            req_is_bram <= 1'b0;
            req_we      <= 1'b0;
            req_wdata   <= 32'd0;
            req_be      <= 4'd0;
            req_addr_q  <= 32'd0;
            rd_rdata_q  <= 32'd0;
        end else begin
            case (state)
            S_IDLE: begin
                if (data_req_i) begin
                    req_is_bram <= (data_addr_i[31:28] == 4'h0);
                    req_we      <= data_we_i;
                    req_wdata   <= data_wdata_i;
                    req_be      <= data_be_i;
                    req_addr_q  <= data_addr_i;
                    if (data_addr_i[31:28] != 4'h0) begin
                        if (!data_we_i) begin
                            state <= S_AR_START;
                        end else if (data_be_i != 4'b0000) begin
                            state <= S_AW;
                        end else begin
                            state <= S_WDONE;  // write c be==0: ответ без обращения
                        end
                    end
                    // BRAM: остаёмся в S_IDLE, rvalid придёт от BRAM
                end
            end
            S_AR_START: begin
                if (m_axi_arready) state <= S_AR_WAIT;
            end
            S_AR_WAIT: begin
                if (m_axi_rvalid) begin
                    rd_rdata_q <= m_axi_rdata;
                    state      <= S_RDONE;
                end
            end
            S_RDONE:   state <= S_IDLE;
            S_AW: begin
                if (m_axi_awready && m_axi_wready) state <= S_BRESP;
            end
            S_BRESP: begin
                if (m_axi_bvalid) state <= S_WDONE;
            end
            S_WDONE:   state <= S_IDLE;
            default:   state <= S_IDLE;
            endcase
        end
    end

endmodule