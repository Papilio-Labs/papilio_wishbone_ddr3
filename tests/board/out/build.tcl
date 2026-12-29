set_device GW2A-LV18PG256C8/I7 -device_version C
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/tests/board/top.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/tests/board/ddr3_bist_driver.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_phy.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_pll.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_init.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_ctrl.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_verify.v"
add_file -type verilog "C:/development/ddr3lib-work/papilio_wishbone_ddr3/gateware/papilio_ddr3_wb.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/papilio_hdmi_wb.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/video_top_modular.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/hdmi_phy_720p.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/hdmi_timing.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/wb_video_testpattern.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/wb_video_text.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/wb_video_framebuffer.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/testpattern.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/TMDS_rPLL.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/simple_hdmi_tx.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/tmds_encoder.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/framebuffer_ram.v"
add_file -type verilog "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware/char_ram_8x8.v"
add_file -type cst "C:/development/ddr3lib-work/papilio_wishbone_ddr3/tests/board/out/top.cst"
add_file -type sdc "C:/development/ddr3lib-work/papilio_wishbone_ddr3/tests/board/out/top.sdc"
set_option -output_base_name top
set_option -top_module top
set_option -verilog_std sysv2017
set_option -bit_format bin
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_cpu_as_gpio 1
run all
exit
