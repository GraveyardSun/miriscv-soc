# Спецификация: 008-soc — интеграция ядра miriscv и периферии в единый SoC

## 1. Область и контекст

Интеграция готовых модулей задач 001-007 (`.kilo/worktrees/<ветка>/soc/<NNN>-<имя>/`) в единый
SoC на Nexys A7-100T: ядро `miriscv_core`, BRAM 400 КБ (007), AXI4-периферия (vga 002, audio 003,
timer 004, sd 006, ddr2 005), PS/2-обёртка (новая, в 008). Соединение ядра с периферией — новый
data-only AXI4-порт ядра (`core_axi_bridge`) → Xilinx AXI Interconnect. Память — нативно:
порт 1 BRAM ← LSU, порт 2 ← fetch. Единое тактирование от CLK100MHZ через один clk_wiz.
Единый XDC. Копии RTL задач — только чтение оригиналов (ветки не трогаем), правятся минимально
и с фиксацией в tasks.md.

> **Правило области работ:** вся разработка/симуляция/синтез — только в `soc/008-soc/`
> (rtl/, tb/, vivado/, ip/). AGENT.md не изменять.

## 2. Техническое задание (FR, MUST)

- **FR-1. Топ `soc_top`:** порты — `CLK100MHZ`, `CPU_RESETN`, `VGA_R/G/B[3:0]`, `VGA_HS`, `VGA_VS`,
  `AUD_PWM`, `AUD_EN`, `sdclk/sdcmd/sddat0/sdcard_pwr_n`, `ps2_clk/ps2_data`, `ddr2_*` (как в
  ddr2_axi_top), порты базового XDC (7-сег, кнопки, свитчи — фиксация неактивных). Часть —
  xc7a100tcsg324-1.
- **FR-2. Ядро:** `miriscv_core` (копия ветки `core-irq`, RVFI=1), `boot_addr_i=0x0`. Выборка
  инструкций — только BRAM (порт 2). Data-доступ: регион BRAM → порт 1; иначе → мост AXI4.
- **FR-3. Память:** `bram_ram` (007), `RAM_SIZE_BYTES=409600`, прошивка через параметр
  `INIT_FILE` ($readmemh); read-first, латентность 1 такт.
- **FR-4. Мост `core_axi_bridge`:** simple data-шина ядра → AXI4 master. Транзакции single-beat:
  len=0, burst INCR, size = 0/1/2 по выравниванию и be (word/half/byte), wstrb = be.
  Отклик ядру: rvalid по RVALID (чтение) / BVALID (запись), данные чтения = RDATA;
  RRESP/BRESP=SLVERR → ядру возвращаются данные 0 (ядро SLVERR не различает, v1).
  Не более одной outstanding-транзакции; backpressure: данные шины ядра держатся до ответа.
- **FR-5. Интерконнект:** Xilinx AXI Interconnect IP: 1 SI (core_axi_bridge, AXI4 32 бит,
  aclk=clk_sys), 6 MI по карте регионов (п.2.7). Протоколы MI: audio/vga/sd/ddr2 — AXI4;
  timer/ps2 — AXI4-Lite. Такты MI: audio=clk_audio (49.15865), ddr2=ui_clk MIG, остальные=
  clk_sys (100). Немаппированные адреса → default slave SLVERR (BRESP и RRESP).
- **FR-6. Тактование:** один `clk_wiz` от CLK100MHZ: clk_out 100 МГц (clk_sys), 39.941 МГц
  (pixel_clk), 49.15865 МГц (clk_audio). `sys_clk_i` MIG = CLK100MHZ. CDC только штатно:
  async FIFO VGA (002), clock converter интерконнекта (audio, ddr2), 2FF для IRQ.
- **FR-7. Сброс:** `CPU_RESETN` (активный низкий) → `reset_sync` на каждый домен (100/39.941/
  49.15865); MIG — собственный сброс (ui_clk_sync_rst). 
- **FR-8. Прерывания:** карта `irq_req_i[15:0]` (п.2.8): b0 PS/2, b1 audio, b2..b5 timer
  (ovf/cmp ×2), b6 vga frame_ready; b7..15=0. Кросс-доменные IRQ — 2FF-синхронизаторы в clk_sys.
- **FR-9. PS/2-обёртка `ps2_axi`:** AXI4-Lite slave (регионы addr[7:0]: 0x00 SCANCODE RO,
  0x04 STATUS RO b0=данные готовы, 0x24 CLEAR WO; остальное SLVERR); IRQ = флаг непрочитанного
  скан-кода, снятие чтением SCANCODE/STATUS (поведение ps2_sb_ctrl). `PS2Receiver.sv` и
  `ps2_sb_ctrl.sv` — дословные копии из `work/ps2/RTL`.
- **FR-10. Таймер:** `apb_timer` (TIMER_CNT=2) через новый `axi_lite_apb_bridge`
  (AXI4-Lite master → APB; PREADY/PSLVERR поддерживаются); базовый адрес 0x5000_0000.
- **FR-11. Единый XDC** `vivado/soc_top.xdc`: базовые констрейнты (audio_nexys_a7.xdc, только
  для существующих портов) + SD + DDR2 + PS/2 (Pmod, LVCMOS33, PULLUP) + create_clock 10 нс.
- **FR-12. Линт:** `xvlog -sv` + `xelab` (весь RTL 008, включая копии) — 0 ошибок;
  обоснованные предупреждения фиксируются в tasks.md.
- **FR-13. Системный TB:** `tb/tb_soc.sv` — инстанс полного `soc_top`; компоненты:
  `ddr2_model.v` (+ `ddr2_model_parameters.vh`, `io_def.vh` — копии из 005), SD-модель на
  sdcmd/sddat0/sdclk (из ветки 006 `tb/sd_model.sv`, если готова, иначе — в 008), PS/2-стимул
  (kclk/kdata генерация скан-кода). Прошивка — в BRAM через `$readmemh` (`.mem` из `tb/fw/`).
  Проверки: (1) ядро исполняет программу (RVFI-прогресс, корректные инструкции); (2) каждый
  AXI-компонент: R/W CSR — audio CTRL/STATUS, timer, vga, ps2; sd — запись RSECTOR+start и
  чтение окна DATA; ddr2 — запись/чтение паттерна (сравнение с эталоном TB); (3) IRQ-линии
  (ps2/audio/timer/vga); (4) побочные эффекты (VGA_HS, aud_pwm, rdone SD, калибровка MIG).
  PASS — «ALL TESTS PASSED», exit 0. Таимаут run_sim достаточный для калибровки MIG.
- **FR-14. Синтез/импл/bitstream:** Vivado 2024.2, part xc7a100tcsg324-1: synth_design без
  ошибок; impl (place+route) без ошибок; WNS ≥ 0 по clk_sys (100 МГц); `write_bitstream`;
  отчёты utilization/timing и .bit в `vivado/`.
- **FR-15. Контракт:** обновить `spec/contract.json` (топ soc_top, карта адресов п.2.7, карта
  IRQ п.2.8); `validate_contract` без ошибок; `spec/manifest.json` — созданные/изменённые файлы.

## 3. Вне объёма

UART, исполнение инструкций из периферии (boot из SD/DDR2), multi-master интерконнект,
кэширование, изменение РТЛ задач за пределами минимальных интеграционных правок (фиксируются),
синхронизация незавершённых веток 005/006 (их RTL берётся как есть).

## 4. Критерий успеха

Линт (FR-12) 0 ошибок + TB (FR-13) «ALL TESTS PASSED» (exit 0) + синтез/импл/bitstream (FR-14)
без ошибок. Ошибки TB разрешено исправлять (фиксация в tasks.md). Минимальные интеграционные
правки копий периферии — разрешены с фиксацией (пометка «синхронизировать с веткой NNN»).