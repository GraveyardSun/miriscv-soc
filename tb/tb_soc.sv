// tb_soc : системный TB 008-soc (T7 каркас; T8 полный smoke).
//
// Стратегия верификации T8 — UART-канал наружу:
//   * прошивка tb/fw/prog.mem (RV32I) гоняет шаги: UART loopback("OK!\n"),
//     BRAM RMW, таймер, DDR2 (после UART-токена от TB);
//   * по завершении всех шагов прошивка шлёт по UART маркер 'Z' (0x5A) —
//     PASS, либо 'F' (0x46) при провале;
//   * TB синхронно (clk100) принимает кадры TX прошивки, эхонит их обратно
//     (для rx_loop "OK!\n") и после 4-го эха + готовности DDR2 шлёт токен
//     (0x40) — разблокирует DDR2-шаг прошивки; ждёт маркер 'Z'/'F'.
//
// Тактирование: i_clk_100 = 100 МГц; ядро clk_sys = 80 МГц (MMCM, К1);
// UART 115200 8N1 @80МГц: DDR=43 -> бит-период 8600 ns (860 тактов clk100).
// TB тактируется по clk100 и формирует кадры с тем же битовым периодом.

`timescale 1ns/1ps

module tb_soc;

    localparam real  CLK_PER     = 10.0;              // 100 МГц (i_clk_100)
    localparam int   UART_BIT_NS = 8600;              // ns на бит @115200/80
    localparam int   UART_TICKS  = UART_BIT_NS / 10;  // 860 тактов clk100/бит

    reg clk100 = 1'b0;
    reg btn_resetn = 1'b0;

    wire [ 3:0] o_vga_r, o_vga_g, o_vga_b;
    wire        o_vga_hs, o_vga_vs;
    wire        o_aud_pwm, o_aud_en;
    wire        o_sd_clk, o_sd_pwr_n;
    wire        io_sd_cmd;
    wire        i_sd_dat0;
    wire        o_uart_tx;
    reg         uart_rx_net = 1'b1;    // линия RX (покой=1)
    wire        i_uart_rx = uart_rx_net;
    wire        i_ps2_clk, i_ps2_data;

    wire        o_ddr2_ck_p, o_ddr2_ck_n, o_ddr2_cke, o_ddr2_cs_n, o_ddr2_odt;
    wire        o_ddr2_ras_n, o_ddr2_cas_n, o_ddr2_we_n;
    wire [12:0] o_ddr2_addr;
    wire [ 2:0] o_ddr2_ba;
    wire [15:0] io_ddr2_dq, io_ddr2_dqs_p, io_ddr2_dqs_n;
    wire [ 1:0] o_ddr2_dm;

    assign i_ps2_clk  = 1'b1;
    assign i_ps2_data = 1'b1;
    assign i_sd_dat0  = 1'b1;

    // ---- DDR2-шина (модель владеет данными; pullups для калибровки) ----
    wire [15:0] ddr2_dq;
    wire [ 1:0] ddr2_dqs_p, ddr2_dqs_n;
    wire [12:0] ddr2_addr;
    wire [ 2:0] ddr2_ba;
    wire        ddr2_ras_n, ddr2_cas_n, ddr2_we_n;
    wire        ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt;
    wire [ 1:0] ddr2_dm;

    pullup (ddr2_dq[15]);  pullup (ddr2_dq[14]);  pullup (ddr2_dq[13]);  pullup (ddr2_dq[12]);
    pullup (ddr2_dq[11]);  pullup (ddr2_dq[10]);  pullup (ddr2_dq[9]);   pullup (ddr2_dq[8]);
    pullup (ddr2_dq[7]);   pullup (ddr2_dq[6]);   pullup (ddr2_dq[5]);   pullup (ddr2_dq[4]);
    pullup (ddr2_dq[3]);   pullup (ddr2_dq[2]);   pullup (ddr2_dq[1]);   pullup (ddr2_dq[0]);
    pullup (ddr2_dqs_p[0]); pullup (ddr2_dqs_p[1]);

    always #(CLK_PER/2.0) clk100 = ~clk100;

    initial begin
        btn_resetn = 1'b0;
        repeat (100) @(posedge clk100);
        btn_resetn = 1'b1;
    end

    soc_top #(
        .SIMULATE      (1),
        .FIRMWARE_FILE ("C:/WorkProjects/hack_lab_soc/.kilo/worktrees/soc-008/soc/008-soc/tb/fw/prog.mem")
    ) u_soc (
        .i_clk_100        (clk100),
        .i_btn_cpu_resetn (btn_resetn),
        .i_ps2_clk        (i_ps2_clk),
        .i_ps2_data       (i_ps2_data),
        .i_uart_rx        (i_uart_rx),
        .o_uart_tx        (o_uart_tx),
        .o_sd_clk         (o_sd_clk),
        .io_sd_cmd        (io_sd_cmd),
        .i_sd_dat0        (i_sd_dat0),
        .o_sd_pwr_n       (o_sd_pwr_n),
        .o_vga_r          (o_vga_r),
        .o_vga_g          (o_vga_g),
        .o_vga_b          (o_vga_b),
        .o_vga_hs         (o_vga_hs),
        .o_vga_vs         (o_vga_vs),
        .o_aud_pwm        (o_aud_pwm),
        .o_aud_en         (o_aud_en),
        .io_ddr2_dq       (ddr2_dq),
        .io_ddr2_dqs_p    (ddr2_dqs_p),
        .io_ddr2_dqs_n    (ddr2_dqs_n),
        .o_ddr2_addr      (ddr2_addr),
        .o_ddr2_ba        (ddr2_ba),
        .o_ddr2_ras_n     (ddr2_ras_n),
        .o_ddr2_cas_n     (ddr2_cas_n),
        .o_ddr2_we_n      (ddr2_we_n),
        .o_ddr2_ck_p      (ddr2_ck_p),
        .o_ddr2_ck_n      (ddr2_ck_n),
        .o_ddr2_cke       (ddr2_cke),
        .o_ddr2_cs_n      (ddr2_cs_n),
        .o_ddr2_odt       (ddr2_odt),
        .o_ddr2_dm        (ddr2_dm)
    );

    // DDR2 функциональная модель (Micron BFM)
    ddr2_model u_ddr2 (
        .ck      (ddr2_ck_p),
        .ck_n    (ddr2_ck_n),
        .cke     (ddr2_cke),
        .cs_n    (ddr2_cs_n),
        .ras_n   (ddr2_ras_n),
        .cas_n   (ddr2_cas_n),
        .we_n    (ddr2_we_n),
        .dm_rdqs (ddr2_dm),
        .ba      (ddr2_ba[1:0]),
        .addr    (ddr2_addr),
        .dq      (ddr2_dq),
        .dqs     (ddr2_dqs_p),
        .dqs_n   (ddr2_dqs_n),
        .rdqs_n  (),
        .odt     (ddr2_odt)
    );

    wire init_calib_complete = u_soc.u_ddr2.init_calib_complete;

    // =====================================================================
    // RX-канал TB -> прошивка: синхронный передатчик (кадр 8N1, UART_TICKS).
    // FIFO-очередь байтов на передачу; передача последовательно (порядок
    // восстановлен: эхо "OK!\n" -> затем DDR2-токен).
    // =====================================================================
    reg  [7:0] xq [0:15];
    reg  [3:0] xq_head = '0, xq_tail = '0;
    reg        x_fifo_wr = 1'b0;
    reg  [7:0] x_fifo_wr_data;
    reg  [7:0] x_byte;
    reg  [9:0] x_tick = '0;   // счётчик тактов внутри бита (0..UART_TICKS-1)
    reg  [3:0] x_bit  = '0;   // 0=start, 1..8=data(LSB-first), 9=stop
    reg        x_busy = 1'b0;

    wire x_empty = (xq_head == xq_tail);

    always @(posedge clk100) begin
        if (x_fifo_wr) begin
            xq[xq_tail] <= x_fifo_wr_data;
            xq_tail     <= xq_tail + 1;
        end
        if (!x_busy) begin
            if (!x_empty) begin
                x_byte <= xq[xq_head];
                xq_head <= xq_head + 1;
                x_tick  <= '0;
                x_bit   <= '0;
                x_busy  <= 1'b1;
            end else begin
                uart_rx_net <= 1'b1;               // покой
            end
        end else begin
            case (x_bit)
                0:            uart_rx_net <= 1'b0;
                1:            uart_rx_net <= x_byte[0];
                2:            uart_rx_net <= x_byte[1];
                3:            uart_rx_net <= x_byte[2];
                4:            uart_rx_net <= x_byte[3];
                5:            uart_rx_net <= x_byte[4];
                6:            uart_rx_net <= x_byte[5];
                7:            uart_rx_net <= x_byte[6];
                8:            uart_rx_net <= x_byte[7];
                default:      uart_rx_net <= 1'b1;  // стоп
            endcase
            if (x_tick == UART_TICKS-1) begin
                if (x_bit == 9) begin
                    x_busy <= 1'b0;                // кадр завершён
                end
                x_bit  <= x_bit + 1;
                x_tick <= '0;
            end else begin
                x_tick <= x_tick + 1;
            end
        end
    end

    // =====================================================================
    // TX-канал прошивка -> TB: синхронный приёмник (сэмпл в центры битов).
    // Каждый принятый байт эхонится обратно (для rx_loop) и проверяется на
    // маркеры 'Z'/'F'; после 4-го эха (и готовности DDR2) ставится токен 0x40.
    // =====================================================================
    reg  [7:0] rv_byte;
    reg  [9:0] r_tick = '0;
    reg        r_busy = 1'b0;
    reg        rx_idle_q = 1'b1;
    reg  [7:0] rv;
    reg        r_done;
    reg  [7:0] r_done_val;

    wire tx_fall = rx_idle_q && !o_uart_tx;

    reg  [3:0] rx_cnt = '0;    // сколько TX-байтов принято
    reg        token_armed = 1'b0;
    reg        token_sent  = 1'b0;
    reg  [3:0] echo_cnt = '0;  // сколько эхо поставлено

    always @(posedge clk100) begin
        rx_idle_q <= o_uart_tx;
        if (!r_busy) begin
            r_tick <= '0;
            if (tx_fall) r_busy <= 1'b1;
        end else begin
            r_tick <= r_tick + 1;
            // центральные точки битов данных: 430 + 860*(n+1)
            if (r_tick == 15'd1290) rv_byte[0] <= o_uart_tx;
            if (r_tick == 15'd2150) rv_byte[1] <= o_uart_tx;
            if (r_tick == 15'd3010) rv_byte[2] <= o_uart_tx;
            if (r_tick == 15'd3870) rv_byte[3] <= o_uart_tx;
            if (r_tick == 15'd4730) rv_byte[4] <= o_uart_tx;
            if (r_tick == 15'd5590) rv_byte[5] <= o_uart_tx;
            if (r_tick == 15'd6450) rv_byte[6] <= o_uart_tx;
            if (r_tick == 15'd7310) rv_byte[7] <= o_uart_tx;
            if (r_tick == 10'd8600) begin        // весь кадр (10 бит)
                r_busy <= 1'b0;
                r_done <= 1'b1; r_done_val <= rv_byte;
            end
        end
        if (r_done) begin
            r_done    <= 1'b0;
            rx_cnt    <= rx_cnt + 1;
            echo_cnt  <= rx_cnt;                 // очередной принятый байт -> эхо
            rv        <= r_done_val;
            x_fifo_wr <= 1'b1;
            x_fifo_wr_data <= r_done_val;
            $display("TB: TX byte rx = 0x%02x @ %0t ns", r_done_val, $time);
            if (r_done_val == 8'h5A) got_pass <= 1'b1;
            if (r_done_val == 8'h46) got_fail <= 1'b1;
        end else begin
            x_fifo_wr <= 1'b0;
        end
    end

    // Размещение DDR2-токена: после 4-го эха и готовности калибровки.
    reg token_delay_pending = 1'b0;
    always @(posedge clk100) begin
        if (rx_cnt == 4) token_armed <= 1'b1;
        if (token_armed && init_calib_complete && !token_sent) begin
            token_sent <= 1'b1;
            x_fifo_wr <= 1'b1;
            x_fifo_wr_data <= 8'h40;             // DDR2-токен (0x40)
        end else if (token_sent) begin
            x_fifo_wr <= 1'b0;
        end
    end

    reg got_pass = 1'b0;
    reg got_fail = 1'b0;

    // =====================================================================
    // Вердикт
    // =====================================================================
    reg done_reported = 1'b0;

    initial begin
        while (1) begin
            @(posedge clk100);
            if (got_pass) begin
                if (!done_reported) begin
                    $display("=================== ALL TESTS PASSED ===================");
                    $display("  UART marker 'Z' received (all firmware steps + DDR2 OK)");
                    $display("========================================================");
                end
                done_reported = 1'b1;
                $finish;
            end else if (got_fail) begin
                if (!done_reported) begin
                    $display("=================== TEST FAILED =====================");
                    $display("  UART marker 'F' received (firmware step failed)");
                    $display("=====================================================");
                end
                done_reported = 1'b1;
                $finish(1);
            end
        end
    end

    // --- watchdog ---
    initial begin
        #6_000_000;
        $display("TB: TIMEOUT (watchdog) @ %0t ns; TX-frames=%0d, calib=%b", $time, rx_cnt, init_calib_complete);
        $finish(1);
    end

endmodule