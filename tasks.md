# Задачи: 008-soc

- [x] T0. Создать soc/008-soc/{rtl,tb,vivado,ip,tb/fw}; скопировать RTL по п.1 плана;
      зафиксировать SHA веток-источников (README/tasks.md).
      - SHA источников: core-irq b884bec4, bram-ram ddf21dc2, vga-axi a40125c9,
        audio-axi 761144f6, apb-timer 0899ffd7, sd-axi 957d2865, ddr2-axi 9e1627ff.
        Полные SHA — в README.md. miriscv_top.sv (=miriscv_top_wrapper) НЕ копируется.
      - Копии: rtl/ 50 файлов + rtl/include/ 9 файлов; ip/mig/ (mig.xci+mig_sim_netlist.v+stub);
        tb/: ddr2_model.v, ddr2_model_parameters.vh, io_def.vh, sd_model.sv (из 006).
      - Карта адресов/IRQ согласована: см. README.md (BRAM 0x0, AUDIO 0x1000_0000,
        PS2 0x2000_0000, VGA 0x3000_0000, SD 0x4000_0000, TIMER 0x5000_0000, DDR2 0x8000_0000).
- [x] T1. core_axi_bridge (simple data → AXI4 single-beat, декодер BRAM/периферия).
- [x] T2. axi_lite_apb_bridge + ps2_axi (копии PS2Receiver/ps2_sb_ctrl дословно).
- [x] T3. clk_wiz (100/39.941/49.15865) + AXI Interconnect (1 SI/6 MI, адреса п.2.7 спеки,
      такты MI по плану п.3).
      - КОРРЕКТИРОВКА К1: ядро переведено на 80 МГц (clk_out3 MMCM).
        MMCM: VCO 960 МГц (DIVCLK=5, MULT=48); clk_out1=audio 49.2308 МГц
        (960/19.5), clk_out2=pixel 40.000 МГц (960/24), clk_out3=clk_sys
        80.000 МГц (960/12) — все точные.
      - ЗАМЕНА интерконнекта: AXI Interconnect 2024.2 доступен только внутри IPI/BD, а
        адресные CONFIG-параметры BD-интерконнекта read-only (BD 41-737). Реализован
        собственный soc_axi_xbar (1 SI -> 6 MI, single-beat, декодер окон; CDC-порты
        audio/ddr2 — почтовые ящики на axi_async_fifo, см. soc_axi_xbar_cdc).
      - MIG: в 2024.2 нет универсального 'mig' — только mig_7series:4.2. XML_INPUT_FILE
        со старым дампом роняет генератор (EXCEPTION_ACCESS_VIOLATION); работает
        read_ip КОНФИГУРИРОВАННОГО xci (356 КБ, из work/mig_example) + upgrade_ip.
        Регенерирован в 2024.2 (mig.xci/xml/veo/bmstub обновлены, mig_a.prj сохранён).
      - vivado/create_ips.tcl: проект + soc_clk_av (import_ip xci) + mig; BD не используется.
- [x] T4. ddr2_axi_top: вывести ui_clk/ui_clk_sync_rst наружу (минимальная правка копии).
- [x] T5. soc_top: ядро + bram_ram (INIT_FILE) + мост + интерконнект + слейвы + reset_sync×4
      + IRQ-mux/2FF; xvlog-линт всего RTL — 0 ошибок (п.4: soc_top.sv).
      - sdcard_pwr_n в sd_axi_top отсутствует — в топе assign 1'b0 (питание вкл, как fpga_top.v).
      - ps2_axi: sb_* объявления перенесены выше assign (VRFC 10-3380).
      - Оставляется на T8: прошивка fw/prog.mem (ручная сборка, RV32I smoke).
- [x] T6. Единый vivado/soc_top.xdc (база + SD + DDR2 + PS/2 + UART (К3) + create_clock;
      только существующие порты; неиспользуемые порты базового XDC зафиксированы в топе).
- [x] T7. Линт: xvlog -sv + xelab (весь RTL 008) — 0 ошибок; предупреждения фиксировать.
      - xvlog всего rtl/ + generated soc_clk_av + user_design/mig: 0 ошибок (правки: ps2_axi sb_*,
        удалён mem_example.v). xelab standalone упирается в secureip (SIP_PHY_CONTROL) —
        элаборация выполнена ПРОЕКТНЫМ флоу: vivado/check_elab.tcl (RTL + TB в sim_1,
        launch_simulation -scripts_only) + compile.bat/elaborate.bat в xsim/ — snapshot
        tb_soc_behav собран, 0 ошибок.
      - tb/tb_soc.sv — каркас TB (такты/сброс/watchdog); полный smoke — T8.
- [ ] T8. Системный TB (tb_soc.sv + модели + run_sim.ps1): прогон, дебаг до
      «ALL TESTS PASSED» (exit 0); исправления TB фиксировать в tasks.md.
      (Включает smoke UART 115200 8N1 — К3, и доступ DDR2 после калибровки — К2.)
- [ ] T9. Синтез + импл (WNS ≥ 0 @80 МГц — К1) + write_bitstream; отчёты в vivado/.
- [ ] T10. spec/contract.json (топ, адреса, IRQ; создан при К1-К3) + validate_contract + manifest;
      итоговая проверка (git status чист, отчёты/bit на месте), git-коммиты после каждого шага (§2.3).

## Корректировки владельца (25.10.2026, после T7) — обозначены в spec/contract.json («corrections»)

- [x] К1. Ядро на 80 МГц: clk_sys = clk_out3 MMCM (80.000 МГц, VCO 640 МГц);
      rst_sys от clk_av_locked; МИГ неизменен (sys_clk_i = i_clk_100, ui_clk из MIG).
- [x] К2. DDR2 заменён на обновлённую версию из корневой папки (worktree `ddr2-axi`,
      soc/005-ddr2-axi/rtl/ddr2_axi_bridge.sv — некоммиченная рабочая копия 25.10.2026,
      unit 47/47 PASS): добавлена поддержка одиночных 32-бит слов (len=0) + 128-бит
      burst (len=3); `ddr2_axi_adapt` УДАЛЁН (мост принимает single-word напрямую).
- [x] К3. UART на подобие примера запуска ядра (miriscv testsoc): APB UART 16750
      (VHDL, `rtl/uart/`, копия `work/miriscv/testsoc/apb_uart` дословно).
      Окно 0x6000_0000 (M06 xbar), AXI4-Lite → APB (второй axi_lite_apb_bridge),
      IRQ[7], пины C4 (i_uart_rx) / D4 (o_uart_tx), 115200 8N1 (DLL=43 @80 МГц).