# 008-soc — интеграция ядра miriscv и периферии в единый SoC

## Источники RTL (копии; ветки НЕ изменяются)

| Ветка-источник | HEAD (SHA) | Файлы → `rtl/` |
|---|---|---|
| core-irq | `b884bec4afbd720a4bae15b75bc5e9ae2c45d97e` | `miriscv_*.sv`, `csr.sv`, `irq.sv`, `daisy_chain.sv`, `include/*.sv`, `include/*.mem` (без `miriscv_top.sv` = `miriscv_top_wrapper`, не копируется) |
| bram-ram | `ddf21dc2fc72e228e877d5fec6571c5b5112acbc` | `bram_ram.sv` |
| vga-axi | `a40125c97c18f45bec86ca9596414a6d48335c7f` | `vga_axi_top.sv`, `vga_axi_slave.sv`, `vga_axi_pixwriter.sv`, `vga_ctrl.sv`, `upscaler.sv`, `fb_ram.sv`, `axi_async_fifo.sv`, `reset_sync.sv` |
| audio-axi | `761144f632db08590501d7a79d5bce9db4bc15f9` | `audio_ctrl_axi.sv`, `axi4_2_axi4lite.sv`, `axi4lite_slave.sv`, `dds_sine.sv`, `fifo.sv`, `pwm.sv`, `reset_sync.sv`, `sine_rom.sv` |
| apb-timer | `0899ffd7a9563a7de580d6a28a8e4a29f48c02a0` | `apb_timer.sv`, `timer.sv` |
| sd-axi | `957d28657d976301a1782a46338c0d1a35de0221` | `sd_axi_top.sv`, `sd_reader.v`, `sdcmd_ctrl.v`; `tb/sd_model.sv` → `tb/` |
| ddr2-axi | `9e1627ff2312d44608369796becdc5eabc021edc` | `ddr2_axi_top.sv`, `ddr2_axi_bridge.sv` (КОРРЕКТИРОВКА К2: заменён на обновлённую рабочую копию 25.10.2026 — single-word len=0 + 128-бит len=3, unit 47/47; `ddr2_axi_adapt` удалён), `mem_example.v`, `ff_sync.v`, `flag_sync.v`; `ip/mig/*` (mig.xci, mig.xml, mig.veo, mig_stub.v, mig_sim_netlist.v); `tb/{ddr2_model.v, ddr2_model_parameters.vh, io_def.vh}` → `tb/` |
| work/ps2 (master) | — (копия с master) | `PS2Receiver.sv`, `ps2_sb_ctrl.sv` (дословно) |
| miriscv testsoc (К3) | — (копия с master, `work/miriscv/testsoc/apb_uart`) | `rtl/uart/*.vhd` — `apb_uart.vhd` + `uart_*.vhd` + `slib_*.vhd` (UART 16750, дословно) |

Интеграционные правки копий — только минимальные, помечаются комментарием
`// 008-INTEG: ...` и фиксируются в `tasks.md`.

## Корректировки владельца (25.10.2026, после T7) — см. spec/contract.json («corrections»)

- **К1 — ядро 80 МГц**: MMCM VCO 640 МГц (DIVCLK=5, MULT=32): clk_sys = clk_out3
  80.000 МГц; clk_audio = clk_out1 49.2308 МГц (было 49.15865, +0.15%); pixel_clk =
  clk_out2 40.000 МГц (было 39.941, +0.15%). Сброс clk_sys — от clk_av_locked.
  MIG не изменён: `sys_clk_i = i_clk_100` (100 МГц), ui_clk из MIG.
- **К2 — DDR2 обновлена**: мост `ddr2_axi_bridge.sv` — обновлённая версия 005
  (single 32-бит слова len=0 + 128-бит burst len=3; нарушения → SLVERR; single-flight).
  `ddr2_axi_adapt` УДАЛЁН — мост принимает одиночные слова напрямую.
- **К3 — UART**: APB UART 16750 (VHDL-копия примера запуска ядра miriscv testsoc,
  дословно). Окно 0x6000_0000, AXI4-Lite → APB (второй axi_lite_apb_bridge),
  IRQ[7], пины C4 (RX)/D4 (TX), 115200 8N1 (DLL=0x2B, DLM=0 @80 МГц).

## Карта адресов SoC (согласована в T10, закреплена в spec/contract.json)

| Регион | Адрес | Шина | Модуль |
|---|---|---|---|
| BRAM (400 КБ) | `0x0000_0000`..`0x0006_3FFF` | native (порт 1/2 ядра) | bram_ram |
| AUDIO | `0x1000_0000` | AXI4, clk_audio | audio_ctrl_axi |
| PS/2 | `0x2000_0000` | AXI4-Lite | ps2_axi |
| VGA | `0x3000_0000` | AXI4 | vga_axi_top |
| SD | `0x4000_0000` | AXI4 | sd_axi_top |
| TIMER | `0x5000_0000` | AXI4-Lite → APB | axi_lite_apb_bridge + apb_timer |
| UART (К3) | `0x6000_0000` | AXI4-Lite → APB | axi_lite_apb_bridge + apb_uart (16750) |
| DDR2 | `0x8000_0000` | AXI4, ui_clk | ddr2_axi_top (мост 005 обновл.) |

Немаппированные адреса → SLVERR коммутатора.

## Интерконнект: soc_axi_xbar (вместо Xilinx AXI Interconnect)

AXI Interconnect в Vivado 2024.2 доступен только внутри IPI/BD, а адресные
CONFIG-параметры BD-интерконнекта read-only (BD 41-737) — штатная настройка окон
невозможна. Реализован собственный `rtl/soc_axi_xbar.sv` (1 SI → 7 MI):

- профиль ядра — single-beat (len=0 INCR), одна транзакция за раз (LSU
  single-flight) → простой конвейер захват/декод/ответ;
- CDC-порты (AUDIO → clk_audio, DDR2 → ui_clk) — почтовые ящики на
  `axi_async_fifo` (grey-указатели, `soc_axi_xbar_cdc.sv`); AW и W передаются
  раздельными рукопожатиями (мост 005 держит awready один такт);
- AUDIO: адрес транслируется в смещение [6:0] окна (<0x80), size=010 —
  ограничения axi4_2_axi4lite (иначе SLVERR/переполнение);
- SD: окно 8 КБ 0x4000_0000..0x4000_1FFF (DATA-окно слейва на смещении 0x1000);
- DDR2: окно 1 ГБ `addr[31:29]==100`.

MIG: в 2024.2 нет универсального `mig` — только `mig_7series:4.2`; конфигурация
регенерирована read_ip КОНФИГУРИРОВАННОГО xci (`ip/mig/mig.xci`, источник —
work/mig_example) + upgrade_ip (XML_INPUT_FILE со старым дампом роняет
генератор 2024.2 — EXCEPTION_ACCESS_VIOLATION).

## Карта IRQ `irq_req_i[15:0]`

| Бит | Источник | Домен → 2FF в clk_sys |
|---|---|---|
| 0 | PS/2 (непрочитанный скан-код) | clk_sys (2FF не нужен, свой домен) |
| 1 | Audio FIFO high-watermark | clk_audio → 2FF |
| 2..5 | Таймер (ovf/cmp ×2) | clk_sys |
| 6 | VGA frame_ready (импульс из pixel-домена) | pixel_clk → 2FF |
| 7 | UART 16750 INT (К3) | clk_sys |
| 8..15 | 0 | — |