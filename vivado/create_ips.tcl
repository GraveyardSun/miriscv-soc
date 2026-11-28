# create_ips.tcl : создание проекта soc_008 + IP (T3, К1).
#
# IP:
#   - soc_clk_av  : clk_wiz, MMCM VCO 640 МГц (DIVCLK=5, MULT=32, вход 100 МГц)
#                   -> clk_out1 = 49.2308 МГц (аудио-домен; было 49.15865, +0.15%)
#                    -> clk_out2 = 40.000 МГц (pixel; было 39.941, +0.15%)
#                    -> clk_out3 = 80.000 МГц (clk_sys, ядро) — КОРРЕКТИРОВКА К1.
#                   create_ip + явные CONFIG (import_ip старого xci + upgrade_ip
#                   сбрасывает CLKOUTx_USED — num_out_clk=1).
#   - mig         : DDR2-контроллер MIG 7Series 4.2 (xilinx.com:ip:mig_7series:
#                   4.2; универсального 'mig' в 2024.2 нет). Источник —
#                   КОНФИГУРИРОВАННЫЙ xci из work/mig_example (2021-era,
#                   ddr2_dq[15:0], app 64-бит) + mig_a.prj + mig.xml рядом.
#                   XML_INPUT_FILE НЕ используется (формат старого дампа
#                   роняет генератор 2024.2 — EXCEPTION_ACCESS_VIOLATION).
#
# Интерконнект — собственным RTL (soc_axi_xbar, см. задачи T3/T5): AXI
# Interconnect 2024.2 доступен только внутри IPI/BD, а адресные CONFIG-параметры
# BD read-only (BD 41-737).

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize "$script_dir/.."]
set part       xc7a100tcsg324-1

create_project soc_008 $script_dir/soc_008 -part $part -force
set_property target_language Verilog [current_project]

# ---- такты: clk_wiz (100 -> 49.2308 + 40.000 + 80.000) ----
# К1: запрашиваем ТОЛЬКО выходные частоты (MMCM_* делители disabled —
# управляются движком IP). Получено: VCO 960 МГц (M=48.000, D=5):
# 960/19.5=49.2308 (дробный CLKOUT0), 960/24=40.000, 960/12=80.000.
create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 -module_name soc_clk_av
set_property -dict [list \
    CONFIG.PRIM_SOURCE {Single_ended_clock_capable_pin} \
    CONFIG.PRIMITIVE {MMCM} \
    CONFIG.CLKIN1_JITTER_PS {100.0} \
    CONFIG.CLKOUT1_USED {true} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT3_USED {true} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {49.2308} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {40.000} \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ {80.000} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
    CONFIG.USE_RESET {true} \
] [get_ips soc_clk_av]

# ---- DDR2: MIG 7Series (read_ip конфигурированного xci ветки 005) ----
read_ip $root_dir/ip/mig/mig.xci
upgrade_ip -quiet [get_ips mig]

generate_target all [get_ips]

close_project