# add_clkout4.tcl : добавить 4-й выход (200 МГц) в soc_clk_av и регенерировать.
# Используется для sys_clk_i MIG (mig_a.prj: InputClkFreq 200.02).

set proj C:/WorkProjects/hack_lab_soc/.kilo/worktrees/soc-008/soc/008-soc/vivado/soc_008/soc_008.xpr
open_project $proj

set ipm soc_clk_av
set_property -dict [list \
    CONFIG.CLKOUT4_USED {true} \
    CONFIG.CLKOUT4_REQUESTED_OUT_FREQ {200.0} \
] [get_ips $ipm]

reset_target all [get_ips $ipm]
generate_target all [get_ips $ipm]
set_property generate_synth_checkpoint true [get_files [glob -nocomplain -directory $proj ../ip/*/*.xci]]

# пересобрать синтез-ран с новым выходом
reset_run synth_1 -quiet

close_project
puts "=REPORT= clk_out4 (200 MHz) added and regenerated"