# check_elab.tcl : T7 — добавление RTL 008 в проект + полная поведенческая
# элаборация soc_top (xelab через launch_simulation -scripts_only), 0 ошибок.
#
# Запуск: vivado -mode batch -source vivado/check_elab.tcl
# (проект предварительно создан create_ips.tcl).

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize "$script_dir/.."]
set rtl_dir    "$root_dir/rtl"

open_project $script_dir/soc_008/soc_008.xpr

# ---- RTL-источники (идемпотентно: только те, что ещё не в проекте) ----
set have [get_files -quiet -of_objects [get_filesets sources_1] *]
proc add_src {file} {
    if {[lsearch -exact [get_files -quiet -of_objects [get_filesets sources_1] *] $file] < 0} {
        add_files -norecurse $file
    }
}
foreach f [glob -nocomplain -dir $rtl_dir *.sv] { add_src $f }
foreach f [glob -nocomplain -dir $rtl_dir *.v]  { add_src $f }
foreach f [glob -nocomplain -dir $rtl_dir/include *.sv] { add_src $f }
foreach f [glob -nocomplain -dir $rtl_dir/uart *.vhd] { add_src $f }

set_property include_dirs [list "$rtl_dir/include"] [get_filesets sources_1]
set_property top soc_top [current_fileset]

# ---- IP: MIG должен присутствовать (создан create_ips.tcl) ----
if {[llength [get_ips -quiet mig]] == 0} {
    read_ip $root_dir/ip/mig/mig.xci
    upgrade_ip -quiet [get_ips mig]
}
generate_target all [get_ips mig]

# ---- TB в sim-файлсет ----
set tb_dir "$root_dir/tb"
set tb_file "$tb_dir/tb_soc.sv"
if {[lsearch -exact [get_files -quiet -of_objects [get_filesets sim_1] *] $tb_file] < 0} {
    add_files -norecurse -fileset sim_1 $tb_file
}
# модели стенда в sim-файлсет (DDR2/K2, SD/опц.)
foreach m [glob -nocomplain -dir $tb_dir *.v] {
    if {[lsearch -exact [get_files -quiet -of_objects [get_filesets sim_1] *] $m] < 0} {
        add_files -norecurse -fileset sim_1 $m
    }
}
foreach m [glob -nocomplain -dir $tb_dir *.sv] {
    if {$m ne $tb_file} {
        if {[lsearch -exact [get_files -quiet -of_objects [get_filesets sim_1] *] $m] < 0} {
            add_files -norecurse -fileset sim_1 $m
        }
    }
}
set_property include_dirs [list "$rtl_dir/include" "$tb_dir"] [get_filesets sim_1]
set_property top tb_soc [get_filesets sim_1]

update_compile_order -fileset sources_1

# ---- поведенческая элаборация (scripts_only — только генерация скриптов) ----
launch_simulation -mode behavioral -scripts_only

close_project