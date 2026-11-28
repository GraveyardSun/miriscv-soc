# soc_top.xdc : единый файл ограничений 008-soc (T6).
#
# Пины платы Nexys-4-DDR (Rev. C). Строки взяты из базового XDC
# (mfp_nexys4_ddr.xdc) и демо-проектов веток 001-007 (audio_nexys_a7.xdc,
# Nexys-4-DDR-pins.xdc, vga_ctrl_demo.xdc).
#
# DDR2-пины в топе НЕ назначаются: они закреплены в IP-ограничениях MIG
# (ip/mig/mig/user_design/constraints/mig.xdc, добавляются проектом автоматически).

## ---------------- Clock ----------------
set_property -dict { PACKAGE_PIN E3    IOSTANDARD LVCMOS33 } [get_ports { i_clk_100 }]; #IO_L12P_T1_MRCC_35 Sch=clk100mhz
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports { i_clk_100 }];

## ---------------- CPU Reset Button ----------------
set_property -dict { PACKAGE_PIN C12   IOSTANDARD LVCMOS33 } [get_ports { i_btn_cpu_resetn }]; #IO_L3P_T0_DQS_AD1P_15 Sch=cpu_resetn

## ---------------- VGA Connector ----------------
set_property -dict { PACKAGE_PIN A3    IOSTANDARD LVCMOS33 } [get_ports { o_vga_r[0] }]; #IO_L8N_T1_AD14N_35 Sch=vga_r[0]
set_property -dict { PACKAGE_PIN B4    IOSTANDARD LVCMOS33 } [get_ports { o_vga_r[1] }]; #IO_L7N_T1_AD6N_35 Sch=vga_r[1]
set_property -dict { PACKAGE_PIN C5    IOSTANDARD LVCMOS33 } [get_ports { o_vga_r[2] }]; #IO_L1N_T0_AD4N_35 Sch=vga_r[2]
set_property -dict { PACKAGE_PIN A4    IOSTANDARD LVCMOS33 } [get_ports { o_vga_r[3] }]; #IO_L8P_T1_AD14P_35 Sch=vga_r[3]
set_property -dict { PACKAGE_PIN C6    IOSTANDARD LVCMOS33 } [get_ports { o_vga_g[0] }]; #IO_L1P_T0_AD4P_35 Sch=vga_g[0]
set_property -dict { PACKAGE_PIN A5    IOSTANDARD LVCMOS33 } [get_ports { o_vga_g[1] }]; #IO_L3N_T0_DQS_AD5N_35 Sch=vga_g[1]
set_property -dict { PACKAGE_PIN B6    IOSTANDARD LVCMOS33 } [get_ports { o_vga_g[2] }]; #IO_L2N_T0_AD12N_35 Sch=vga_g[2]
set_property -dict { PACKAGE_PIN A6    IOSTANDARD LVCMOS33 } [get_ports { o_vga_g[3] }]; #IO_L3P_T0_DQS_AD5P_35 Sch=vga_g[3]
set_property -dict { PACKAGE_PIN B7    IOSTANDARD LVCMOS33 } [get_ports { o_vga_b[0] }]; #IO_L2P_T0_AD12P_35 Sch=vga_b[0]
set_property -dict { PACKAGE_PIN C7    IOSTANDARD LVCMOS33 } [get_ports { o_vga_b[1] }]; #IO_L4N_T0_35 Sch=vga_b[1]
set_property -dict { PACKAGE_PIN D7    IOSTANDARD LVCMOS33 } [get_ports { o_vga_b[2] }]; #IO_L6N_T0_VREF_35 Sch=vga_b[2]
set_property -dict { PACKAGE_PIN D8    IOSTANDARD LVCMOS33 } [get_ports { o_vga_b[3] }]; #IO_L4P_T0_35 Sch=vga_b[3]
set_property -dict { PACKAGE_PIN B11   IOSTANDARD LVCMOS33 } [get_ports { o_vga_hs }]; #IO_L4P_T0_15 Sch=vga_hs
set_property -dict { PACKAGE_PIN B12   IOSTANDARD LVCMOS33 } [get_ports { o_vga_vs }]; #IO_L3N_T0_DQS_AD1N_15 Sch=vga_vs

## ---------------- PWM Audio Amplifier ----------------
set_property -dict { PACKAGE_PIN A11   IOSTANDARD LVCMOS33 } [get_ports { o_aud_pwm }]; #IO_L4N_T0_15 Sch=aud_pwm
set_property -dict { PACKAGE_PIN D12   IOSTANDARD LVCMOS33 } [get_ports { o_aud_en }];   #IO_L6P_T0_15 Sch=aud_sd

## ---------------- Micro SD Connector ----------------
set_property -dict { PACKAGE_PIN E2    IOSTANDARD LVCMOS33 } [get_ports { o_sd_pwr_n }]; #IO_L14P_T2_SRCC_35 Sch=sd_resetn
set_property -dict { PACKAGE_PIN B1    IOSTANDARD LVCMOS33 } [get_ports { o_sd_clk }];   #IO_L9P_T1_DQS_AD7P_35 Sch=sd_sck
set_property -dict { PACKAGE_PIN C1    IOSTANDARD LVCMOS33 } [get_ports { io_sd_cmd }];  #IO_L16N_T2_35 Sch=sd_cmd
set_property -dict { PACKAGE_PIN C2    IOSTANDARD LVCMOS33 } [get_ports { i_sd_dat0 }];  #IO_L16P_T2_35 Sch=sd_dat[0]
set_property PULLUP true [get_ports { io_sd_cmd }]

## ---------------- USB HID (PS/2) ----------------
set_property -dict { PACKAGE_PIN F4    IOSTANDARD LVCMOS33 } [get_ports { i_ps2_clk }];  #IO_L13P_T2_MRCC_35 Sch=ps2_clk
set_property -dict { PACKAGE_PIN B2    IOSTANDARD LVCMOS33 } [get_ports { i_ps2_data }]; #IO_L10N_T1_AD15N_35 Sch=ps2_data
set_property PULLUP true [get_ports { i_ps2_clk }]
set_property PULLUP true [get_ports { i_ps2_data }]

## ---------------- USB-UART (FTDI; К3) ----------------
set_property -dict { PACKAGE_PIN C4    IOSTANDARD LVCMOS33 } [get_ports { i_uart_rx }]; #IO_L7P_T1_AD6P_35 Sch=uart_txd_in (FTDI TXD -> FPGA RX)
set_property -dict { PACKAGE_PIN D4    IOSTANDARD LVCMOS33 } [get_ports { o_uart_tx }]; #IO_L11N_T1_SRCC_35 Sch=uart_rxd_out (FPGA TX -> FTDI RXD)