# build_bitstream.tcl : T9 — синтез + импл + write_bitstream для 008-soc.
#
# Открывает существующий проект soc_008 (создан create_ips.tcl), регенерирует
# IP (clk_wiz + MIG), опционально линкует обновлённый RTL, затем:
#   synth_design (top soc_top, part из проекта)
#   opt_design / place_design / phys_opt_design / route_design
#   write_bitstream (.bit)
# Печатает отчёт по утилизации BRAM/RAMB36 на каждом этапе и тайминг после route.
#
# Запуск: vivado -mode batch -source vivado/build_bitstream.tcl
#
# Вердикт: exit 0 и файл soc_008.bit при WNS >= 0.

set script_dir [file dirname [file normalize [info script]]]
set proj_dir   "$script_dir/soc_008"
set xpr        "$proj_dir/soc_008.xpr"
set run_dir    "$proj_dir/soc_008.runs"
set top        soc_top
set part       xc7a100tcsg324-1

open_project $xpr

# ---- гарантируем наличие топ-ограничений (constrs/soc_top.xdc) ----
set xdc "$script_dir/constrs/soc_top.xdc"
if {[lsearch -exact [get_files -quiet -of_objects [get_filesets sources_1] *] $xdc] < 0} {
    add_files -norecurse -fileset constrs_1 $xdc
}
set_property used_in_synthesis true [get_files $xdc]
set_property used_in_implementation true [get_files $xdc]

# ---- регенерация IP (оба: clk_wiz + MIG), reset OOC синтеза IP ----
set ipList [get_ips]
if {[llength $ipList] > 0} {
    reset_target all $ipList
    generate_target all $ipList
    puts "=IP= targets regenerated for: $ipList"
}
# сброс OOC/топ synth-ранов (чтобы IP netlist пересобрались)
reset_run soc_clk_av_synth_1 -quiet
reset_run mig_synth_1 -quiet
set_property source_mgmt_mode All [current_project]

# ---- синтез ----
# NOTE: после структурного изменения (новый clk_out4 200МГц, перенос sys_clk_i) 
# инкрементальный синтез/импл по ПРЕЖНЕМУ netlist НЕ применяется (архитектура изменилась).
# Для повторных прогонов при стабильном RTL переключите USE_INCR в 1.
set USE_INCR 0
update_compile_order -fileset sources_1
reset_run synth_1 -quiet
set prev_synth "$run_dir/synth_1/soc_top.dcp"
if {$USE_INCR && [file exists $prev_synth]} {
    set_property STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS "--incremental ${prev_synth}" [get_runs synth_1]
    puts "=INCR= synth incremental guide: $prev_synth"
} else {
    puts "=INCR= synth full"
}
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "synthesis failed"
}

open_run synth_1 -name netlist_1
report_utilization -file $run_dir/synth_util.rpt

# ---- импл ----
set prev_impl "$run_dir/impl_1/soc_top_routed.dcp"
if {$USE_INCR && [file exists $prev_impl]} {
    set_property STEPS.PLACE_DESIGN.ARGS.MORE OPTIONS "-incremental ${prev_impl}" [get_runs impl_1]
    puts "=INCR= impl incremental guide: $prev_impl"
} else {
    puts "=INCR= impl full"
}
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "implementation failed"
}

open_run impl_1
report_timing_summary -delay_type min_max -max_paths 10 -file $run_dir/impl_timing.rpt
report_utilization -file $run_dir/impl_util.rpt
report_utilization -hierarchical -file $run_dir/impl_util_hier.rpt

# ---- статус ----
set wns [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set bit "$run_dir/impl_1/soc_top.bit"
puts "=REPORT= WNS = $wns"
puts "=REPORT= bit = $bit"
if {[llength $wns] == 0} {
    puts "=REPORT= TIMING : no constraint violated (no paths)"
} elseif {$wns < 0} {
    puts "=REPORT= TIMING : FAIL (WNS=$wns)"
} else {
    puts "=REPORT= TIMING : PASS (WNS=$wns)"
}
if {[file exists $bit]} {
    puts "=REPORT= BITSTREAM : OK ($bit)"
} else {
    puts "=REPORT= BITSTREAM : MISSING ($bit)"
}

close_project