set_property SRC_FILE_INFO {cfile:c:/WorkProjects/hack_lab_soc/.kilo/worktrees/soc-008/soc/008-soc/vivado/soc_008/soc_008.gen/sources_1/ip/soc_clk_sys/soc_clk_sys.xdc rfile:../soc_008/soc_008.gen/sources_1/ip/soc_clk_sys/soc_clk_sys.xdc id:1 order:EARLY scoped_inst:inst} [current_design]
current_instance inst
set_property src_info {type:SCOPED_XDC file:1 line:54 export:INPUT save:INPUT read:READ} [current_design]
set_input_jitter [get_clocks -of_objects [get_ports clk_in1]] 0.100
