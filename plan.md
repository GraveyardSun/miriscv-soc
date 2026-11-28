# План: 008-soc

## 1. Источники (копируются, оригиналы веток не изменяются; SHA веток фиксируются в tasks.md/README)

| Ветка (HEAD) | Файлы → soc/008-soc/rtl/ |
|---|---|
| core-irq | miriscv_core.sv + miriscv_*.sv + include/*.sv (без miriscv_top_wrapper) |
| bram-ram | bram_ram.sv |
| vga-axi | vga_axi_top.sv, vga_axi_slave.sv, vga_axi_pixwriter.sv, vga_ctrl.sv, upscaler.sv, fb_ram.sv, axi_async_fifo.sv, reset_sync.sv |
| audio-axi | audio_ctrl_axi.sv, axi4_2_axi4lite.sv, axi4lite_slave.sv, dds_sine.sv, fifo.sv, pwm.sv, reset_sync.sv, sine_rom.sv |
| apb-timer | apb_timer.sv, timer.sv |
| sd-axi | sd_axi_top.sv, sd_reader.v (+sdcmd_ctrl.v при необходимости) |
| ddr2-axi | ddr2_axi_top.sv, ddr2_axi_bridge.sv, mem_example.v, ff_sync.v, flag_sync.v, ip/(mig.xci и sim-источники), tb-модели (ddr2_model.v, ddr2_model_parameters.vh, io_def.vh) |
| work/ps2/RTL | PS2Receiver.sv, ps2_sb_ctrl.sv (дословно) |

## 2. Новые модули 008 (rtl/)

- `core_axi_bridge.sv` — simple data-шина → AXI4 master, single-beat (FR-4),
  декодер регионов: `addr[31:28]==0` → BRAM порт 1 (иначе AXI).
- `axi_lite_apb_bridge.sv` — AXI4-Lite master → APB (FR-10).
- `ps2_axi.sv` — AXI4-Lite slave + инстанс ps2_sb_ctrl (FR-9).
- `soc_top.sv` — топ: core + bram_ram + мост + интерконнект + 6 слейвов + clk_wiz +
  reset_sync ×3 + IRQ-mux + 2FF.

## 3. Тактирование (единая система от CLK100MHZ)

| Домен | Частота | Потребители |
|---|---|---|
| clk_sys | 100 МГц | ядро, BRAM, мост, interconnect SI + MI(vga aclk, sd, timer, ps2) |
| pixel_clk | 39.941 МГц | vga_axi_top (pixel-домен) |
| clk_audio | 49.15865 МГц | audio_ctrl_axi (MI-порт интерконнекта, clock converter) |
| ui_clk | из MIG | MI-порт ddr2 + мост 005 (clock converter; ui_clk вывести из ddr2_axi_top) |

clk_wiz: CLK100MHZ → 100 / 39.941 / 49.15865 МГц. MIG: sys_clk_i = CLK100MHZ.

## 4. Структура TB

```
soc/008-soc/tb/
  tb_soc.sv        — системный TB (FR-13): soc_top + ddr2_model + sd_model + ps2-стимул
  sd_model.sv      — из ветки sd-axi (006), если готова; иначе — реализовать в 008
  ddr2_model.v, ddr2_model_parameters.vh, io_def.vh — копии из 005
  fw/prog.mem      — прошивка (ручная ассемблировка, RV32I, smoke) для $readmemh
  run_sim.ps1      — xvlog -sv → xelab → xsim -R; PASS = «ALL TESTS PASSED», exit 0
```

Прошивка `fw/prog.mem` (без тулчейна): минимальная RV32I-программа: init регистров →
audio (CTRL write/read, IRQ_EN), timer (0x00/0x04/0x08), vga (запись пикселя в окно),
ps2 (чтение SCANCODE/STATUS после стимула), sd (RSECTOR+start, ожидание rdone, чтение DATA),
ddr2 (запись/чтение слова по 0x8000_0000), финал — бесконечный цикл. Каждый этап помечается
записью-маркером (сохраняется в BRAM/TB-наблюдаемый регион) для контроля порядка TB.

## 5. Vivado

- `vivado/build_008.tcl`: проект, part xc7a100tcsg324-1; create_ip: clk_wiz (3 такта),
  AXI Interconnect (1 SI/6 MI, протоколы/такты по п.3), MIG (копия .xci из 005);
  адресная карта IP — по п.2.7; единый `soc_top.xdc`; synth_design → write_checkpoint;
  impl_design (default flow) → report_timing_summary/report_utilization → write_bitstream.

## 6. Риски

- 005/006 RTL незавершены (TB их веток не проходят): линт/синтез копий может падать —
  минимальные фиксы в копиях 008 с фиксацией; критичные дефекты — в spec/defects.json.
- CDC ddr2: порт interconnect на ui_clk (не clk_sys); ui_clk стабилен после калибровки MIG;
  проверить сброс порта (ui_clk_sync_rst) — интерконнект не должен висеть до окончания калибровки
  (запросы в этот период: BRESP SLVERR или ожидание — зафиксировать решение в tasks.md).
- MIG-калибровка в симуляции: run_sim с большим таймаутом; при неприемлемой длительности —
  параметр TB `SKIP_DDR2` (заглушка на месте ddr2_axi_top) + отдельный прогон DDR2-сценария.
- Ручная ассемблировка прошивки — риск ошибок кодирования; TB сверяет маркеры/RVFI.
- PS/2 пины: выбрать свободные Pmod-пины по board-файлу Nexys A7 из установки Vivado
  (коллизии с DDR2/SD/VGA исключить); PULLUP обязателен.
- Тайминг 100 МГц: при WNS<0 — register slice на SI/MI интерконнекта (обосновать в tasks.md).