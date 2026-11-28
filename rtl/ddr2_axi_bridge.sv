// ddr2_axi_bridge: AXI4 (32-bit) slave -> MIG native UI (64-bit).
//
// 008-INTEG (К2, 25.10.2026): копия ОБНОВЛЁННОЙ версии ветки 005-ddr2-axi
// (soc/005-ddr2-axi/rtl/ddr2_axi_bridge.sv, некоммиченная рабочая копия
// worktree ddr2-axi; unit-тест 47/47 ALL TESTS PASSED). Отличия от прежней
// копии: поддержка одиночных 32-бит слов (len=0) в дополнение к 128-бит
// burst (len=3); фикс инверсии app_wdf_mask (~wr_mask_lo/hi); комбинационный
// s_axi_rdata. ddr2_axi_adapt удалён — мост принимает single-word напрямую.
//
// The MIG core is configured with a 64-bit native UI (app_wdf_data[63:0],
// app_wdf_mask[7:0], app_rd_data[63:0]). Two transaction kinds are accepted:
//
//   * 128-bit burst  (4 x 32-bit AXI beats, INCR, 16-byte aligned, len==3):
//     the burst is accumulated and split into two 64-bit MIG app transactions.
//
//   * Single 32-bit word (INCR, 4-byte aligned, len==0): one 64-bit MIG app
//     transaction; the word is placed in the lower or upper half of the 64-bit
//     data bus according to the byte-address bit [2], and the unused half is
//     masked off.
//
// Constraints (FR-3): INCR only, len==3 (burst) or len==0 (single word),
// size==2, burst 16-byte aligned, single word 4-byte aligned. Violation ->
// BRESP/RRESP = SLVERR, no MIG access. Single-flight (FR-6): at most one app
// command outstanding; the next AXI transaction is gated (awready/arready low)
// until the current completes (write: BVALID; read: all rdata streamed).
//
// The whole bridge runs on ui_clk (MIG user clock). The AXI side is assumed to
// be clocked with the same clock in the reference TB (clk_i wired to ui_clk),
// keeping every app_* handshake in a single synchronous domain.

module ddr2_axi_bridge #(
    parameter int unsigned AW = 32,
    parameter int unsigned DW = 32
)(
    input  wire               s_axi_aclk,
    input  wire               s_axi_aresetn,
    input  wire [AW-1:0]      s_axi_awaddr,
    input  wire [2:0]         s_axi_awlen,
    input  wire [2:0]         s_axi_awsize,
    input  wire [1:0]         s_axi_awburst,
    input  wire               s_axi_awvalid,
    output reg                s_axi_awready,
    input  wire [DW-1:0]      s_axi_wdata,
    input  wire [DW/8-1:0]    s_axi_wstrb,
    input  wire               s_axi_wlast,
    input  wire               s_axi_wvalid,
    output reg                s_axi_wready,
    output reg  [1:0]         s_axi_bresp,
    output reg                s_axi_bvalid,
    input  wire               s_axi_bready,
    input  wire [AW-1:0]      s_axi_araddr,
    input  wire [2:0]         s_axi_arlen,
    input  wire [2:0]         s_axi_arsize,
    input  wire [1:0]         s_axi_arburst,
    input  wire               s_axi_arvalid,
    output reg                s_axi_arready,
    output wire [DW-1:0]      s_axi_rdata,
    output reg  [1:0]         s_axi_rresp,
    output reg                s_axi_rlast,
    output reg                s_axi_rvalid,
    input  wire               s_axi_rready,
    input  wire               ui_clk,
    input  wire               ui_clk_sync_rst,
    input  wire               init_calib_complete,
    output reg        [26:0]  app_addr,
    output reg        [2:0]   app_cmd,
    output reg                app_en,
    input  wire               app_rdy,
    input  wire               app_wdf_rdy,
    output reg        [63:0]  app_wdf_data,
    output reg        [7:0]   app_wdf_mask,
    output reg                app_wdf_end,
    output reg                app_wdf_wren,
    input  wire        [63:0] app_rd_data,
    input  wire               app_rd_data_end,
    input  wire               app_rd_data_valid,
    output wire               ready_mem
);

    localparam logic [2:0] CMD_WRITE = 3'b000;
    localparam logic [2:0] CMD_READ  = 3'b001;

    // ------------------------------------------------------------------
    // Captured transaction
    // ------------------------------------------------------------------
    reg  [AW-1:0]  t_addr;
    reg  [2:0]     t_len;                  // captured AXI aw/ar len
    reg  [2:0]     t_size;                 // captured AXI aw/ar size
    reg  [1:0]     t_brst;                 // captured AXI aw/ar burst
    reg  [3:0]     w_bcnt;                 // write beats collected
    reg  [127:0]   w_wbuf;                // accumulated write data
    reg  [15:0]    w_wmask;               // accumulated byte strobes
    reg  [63:0]    wr_data_lo, wr_data_hi;
    reg  [7:0]     wr_mask_lo, wr_mask_hi;
    reg  [63:0]    w1_data;               // single-word write assembled data
    reg  [7:0]     w1_mask;               // single-word write low-active mask
    reg  [127:0]   rd_buf;                // assembled read data
    reg  [1:0]     rdcnt;                 // read halves received (0..1)
    reg  [2:0]     rpcnt;                 // read beat presented (0..3)
    reg            r1_hi;                 // single-word read: word in upper half

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    typedef enum logic [4:0] {
        S_IDLE,
        S_RDEC,        // decode captured read transaction, route to accept/reject
        S_WACQ,        // collect write beats (1 word or 4-beat burst)
        S_WCMD0,       // issue write command + wdf (lower 64)
        S_WCMD0_U,     // wait app_rdy & wdf_rdy
        S_WCMD1,       // issue write command + wdf (upper 64)
        S_WCMD1_U,     // wait app_rdy & wdf_rdy
        S_W1CMD,       // issue single-word write command + wdf
        S_W1CMD_U,     // wait app_rdy & wdf_rdy
        S_WRESP,       // assert BVALID OKAY
        S_WSLV,        // assert BVALID SLVERR
        S_RCMD0,       // issue read command (lower 64)
        S_RCMD0_U,     // wait app_rdy
        S_RCMD1,       // issue read command (upper 64)
        S_RCMD1_U,     // wait app_rdy
        S_RDATA,       // gather app_rd_data
        S_RRESP,       // stream 4 read beats
        S_R1CMD,       // issue single-word read command
        S_R1CMD_U,     // wait app_rdy
        S_R1DATA,      // wait app_rd_data_valid (single word)
        S_R1RESP,      // present single read beat (RLAST=1)
        S_RSLV         // assert RVALID SLVERR
    } fsm_t;

    fsm_t state;

    assign ready_mem = init_calib_complete & ~ui_clk_sync_rst;

    // Transaction classification, computed from the *registered* AXI control
    // fields (t_len/t_size/t_brst/t_addr) captured during the address phase.
    // These are stable combinationally, so the FSM decision cannot race with
    // the master's drive of the raw s_axi_* controls at the sampling edge.
    wire t_is_b4  = (t_brst == 2'b01) && (t_addr[3:0] == 4'h0) &&
                    (t_len == 3'd3)   && (t_size == 3'd2);
    wire t_is_w1  = (t_brst == 2'b01) && (t_addr[1:0] == 2'h0) &&
                    (t_len == 3'd0)   && (t_size == 3'd2);
    wire t_acc_ok = t_is_b4 | t_is_w1;
    wire t_is_word = t_is_w1;   // a word transaction iff w1 (mutually exclusive with b4)

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge ui_clk) begin
        if (ui_clk_sync_rst) begin
            state        <= S_IDLE;
            app_addr     <= '0;
            app_cmd      <= CMD_WRITE;
            app_en       <= 1'b0;
            app_wdf_data <= '0;
            app_wdf_mask <= '0;
            app_wdf_end  <= 1'b0;
            app_wdf_wren <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp  <= 2'b00;
            s_axi_rvalid <= 1'b0;
            s_axi_rresp  <= 2'b00;
            s_axi_rlast  <= 1'b0;
            w_wbuf       <= '0;
            w_wmask      <= '0;
            w_bcnt       <= '0;
            w1_data      <= '0;
            w1_mask      <= '0;
            rd_buf       <= '0;
            rdcnt        <= '0;
            rpcnt        <= '0;
            r1_hi        <= 1'b0;
            t_len        <= 3'd0;
            t_size       <= 3'd0;
            t_brst       <= 2'b00;
        end else begin
            // default: release single-cycle app strobes
            app_en       <= 1'b0;
            app_wdf_wren <= 1'b0;
            app_wdf_end  <= 1'b0;

            case (state)
            // ----------------------------------------------------------
S_IDLE: begin
                // Capture a write transaction (address phase).
                if (ready_mem && s_axi_awvalid && s_axi_awready) begin
                    t_addr  <= s_axi_awaddr;
                    t_len   <= s_axi_awlen;
                    t_size  <= s_axi_awsize;
                    t_brst  <= s_axi_awburst;
                    w_wbuf  <= '0;
                    w_wmask <= '0;
                    w_bcnt  <= 4'd0;
                    state   <= S_WACQ;
                end
                // Capture a read transaction.
                else if (ready_mem && s_axi_arvalid && s_axi_arready) begin
                    t_addr  <= s_axi_araddr;
                    t_len   <= s_axi_arlen;
                    t_size  <= s_axi_arsize;
                    t_brst  <= s_axi_arburst;
                    state   <= S_RDEC;
                end
            end
            // ----------------------------------------------------------
            // Decode the captured (registered) read transaction: stable,
            // race-free, and no data-phase handshake to disturb.
            S_RDEC: begin
                if (!t_acc_ok) begin
                    state <= S_RSLV;
                end else if (t_is_word) begin
                    r1_hi <= t_addr[2];
                    state <= S_R1CMD;
                end else begin
                    rdcnt <= 2'd0;
                    state <= S_RCMD0;
                end
            end
            // ----------------------------------------------------------
            // Write data phase: collect beats until the expected count is
            // reached (1 for a single word, 4 for a 128-bit burst). The
            // captured controls are stable here, so the word/burst/reject
            // decisions are race-free.
            S_WACQ: begin
                if (w_bcnt == 4'd0 && !t_acc_ok) begin
                    state <= S_WSLV;
                end else if ((t_is_word && w_bcnt == 4'd1) || (~t_is_word && w_bcnt == 4'd4)) begin
                    if (t_is_word) begin
                        // assemble single-word 64-bit write
                        if (t_addr[2]) begin
                            w1_data <= {w_wbuf[31:0], 32'h0};
                            w1_mask <= {~w_wmask[3:0], 4'hF};
                        end else begin
                            w1_data <= {32'h0, w_wbuf[31:0]};
                            w1_mask <= {4'hF, ~w_wmask[3:0]};
                        end
                        app_addr <= {1'b0, t_addr[28:3]};
                        state    <= S_W1CMD;
                    end else begin
                        wr_data_lo <= w_wbuf[63:0];
                        wr_data_hi <= w_wbuf[127:64];
                        wr_mask_lo <= w_wmask[7:0];
                        wr_mask_hi <= w_wmask[15:8];
                        app_addr   <= {1'b0, t_addr[28:4], 1'b0};
                        state      <= S_WCMD0;
                    end
                end else if (s_axi_wvalid && s_axi_wready) begin
                    w_wbuf  <= {w_wbuf[95:0], s_axi_wdata};
                    w_wmask <= {w_wmask[11:0], s_axi_wstrb};
                    w_bcnt  <= w_bcnt + 1'b1;
                end
            end
            // ----------------------------------------------------------
            S_WCMD0: begin
                app_wdf_data <= wr_data_lo;
                app_wdf_mask <= ~wr_mask_lo;
                app_wdf_wren <= 1'b1;
                app_wdf_end  <= 1'b1;
                app_cmd      <= CMD_WRITE;
                app_en       <= 1'b1;
                state        <= S_WCMD0_U;
            end
            S_WCMD0_U: begin
                if (app_rdy && app_wdf_rdy) begin
                    app_addr <= {1'b0, t_addr[28:4], 1'b1};
                    state    <= S_WCMD1;
                end
            end
            S_WCMD1: begin
                app_wdf_data <= wr_data_hi;
                app_wdf_mask <= ~wr_mask_hi;
                app_wdf_wren <= 1'b1;
                app_wdf_end  <= 1'b1;
                app_cmd      <= CMD_WRITE;
                app_en       <= 1'b1;
                state        <= S_WCMD1_U;
            end
            S_WCMD1_U: begin
                if (app_rdy && app_wdf_rdy) begin
                    state <= S_WRESP;
                end
            end
            // Single-word write: one 64-bit app write.
            S_W1CMD: begin
                app_wdf_data <= w1_data;
                app_wdf_mask <= w1_mask;
                app_wdf_wren <= 1'b1;
                app_wdf_end  <= 1'b1;
                app_cmd      <= CMD_WRITE;
                app_en       <= 1'b1;
                state        <= S_W1CMD_U;
            end
            S_W1CMD_U: begin
                if (app_rdy && app_wdf_rdy) begin
                    state <= S_WRESP;
                end
            end
            S_WRESP: begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b00;
                if (s_axi_bready) begin
                    s_axi_bvalid <= 1'b0;
                    state        <= S_IDLE;
                end
            end
            S_WSLV: begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= 2'b10;
                if (s_axi_bready) begin
                    s_axi_bvalid <= 1'b0;
                    state        <= S_IDLE;
                end
            end
            // ----------------------------------------------------------
            S_RCMD0: begin
                app_addr <= {1'b0, t_addr[28:4], 1'b0};
                app_cmd  <= CMD_READ;
                app_en   <= 1'b1;
                state    <= S_RCMD0_U;
            end
            S_RCMD0_U: begin
                if (app_rdy) begin
                    state <= S_RCMD1;
                end
            end
            S_RCMD1: begin
                app_addr <= {1'b0, t_addr[28:4], 1'b1};
                app_cmd  <= CMD_READ;
                app_en   <= 1'b1;
                state    <= S_RCMD1_U;
            end
            S_RCMD1_U: begin
                if (app_rdy) begin
                    rdcnt <= 2'd0;
                    state <= S_RDATA;
                end
            end
            S_RDATA: begin
                if (app_rd_data_valid) begin
                    if (rdcnt == 2'h0) begin
                        rd_buf[63:0] <= app_rd_data;
                        rdcnt        <= 2'd1;
                    end else begin
                        rd_buf[127:64] <= app_rd_data;
                        rpcnt          <= 3'd0;
                        state          <= S_RRESP;
                    end
                end
            end
            S_RRESP: begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
                s_axi_rlast  <= (rpcnt == 3'd3);
                if (s_axi_rready) begin
                    if (rpcnt == 3'd3) begin
                        s_axi_rvalid <= 1'b0;
                        s_axi_rlast  <= 1'b0;
                        state        <= S_IDLE;
                    end else begin
                        // complete this beat: drop RVALID across this edge so a
                        // level-sensitive BFM does not re-count a held RVALID.
                        s_axi_rvalid <= 1'b0;
                        rpcnt  <= rpcnt + 1'b1;
                        rd_buf <= rd_buf >> 32;
                    end
                end
            end
            // Single-word read: one 64-bit app read, present the selected
            // 32-bit half as a single beat (RLAST=1).
            S_R1CMD: begin
                app_addr <= {1'b0, t_addr[28:3]};
                app_cmd  <= CMD_READ;
                app_en   <= 1'b1;
                state    <= S_R1CMD_U;
            end
            S_R1CMD_U: begin
                if (app_rdy) begin
                    state <= S_R1DATA;
                end
            end
            S_R1DATA: begin
                if (app_rd_data_valid) begin
                    if (r1_hi) begin
                        rd_buf[31:0] <= app_rd_data[63:32];
                    end else begin
                        rd_buf[31:0] <= app_rd_data[31:0];
                    end
                    state <= S_R1RESP;
                end
            end
            S_R1RESP: begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b00;
                s_axi_rlast  <= 1'b1;
                if (s_axi_rready) begin
                    s_axi_rvalid <= 1'b0;
                    s_axi_rlast  <= 1'b0;
                    state        <= S_IDLE;
                end
            end
            S_RSLV: begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= 2'b10;
                s_axi_rlast  <= 1'b1;
                if (s_axi_rready) begin
                    s_axi_rvalid <= 1'b0;
                    s_axi_rlast  <= 1'b0;
                    state        <= S_IDLE;
                end
            end
            default: state <= S_IDLE;
            endcase
        end
    end

    // Combo output: read data is the current low word of the assembled buffer,
    // stable until the bridge shifts it on the next accepted beat.
    assign s_axi_rdata = rd_buf[31:0];

    // ------------------------------------------------------------------
    // AXI ready outputs (combinational)
    // ------------------------------------------------------------------
    always_comb begin
        s_axi_awready = (state == S_IDLE) && ready_mem;
        s_axi_wready  = (state == S_WACQ);
        s_axi_arready = (state == S_IDLE) && ready_mem;
    end

endmodule