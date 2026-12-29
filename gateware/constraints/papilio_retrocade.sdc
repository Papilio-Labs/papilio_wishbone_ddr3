// Timing constraints for papilio_wishbone_ddr3 on the Papilio Retrocade (Gowin GW2A-18C), reference PLL profile 0:
//   27 MHz in, fclk = 398.25 MHz (DDR3 CK), pclk = 99.56 MHz.   (profile 1: -multiply_by 64 -divide_by 5, 345.6 / 86.4 MHz)
// The net and register patterns use wildcards so that the file works for any instance path above the library modules.
// The clock port is called clk_27mhz as in papilio-project-template; change it if yours is not.
create_clock -name sys_clk -period 37.037037 -waveform {0 18.518519} [get_ports {clk_27mhz}]
create_generated_clock -name ck -source [get_ports {clk_27mhz}] -master_clock sys_clk -multiply_by 59 -divide_by 4 [get_pins {*u_init/g_pll.pll/rpll_inst/CLKOUT}]
create_generated_clock -name pclk -source [get_pins {*u_init/g_pll.pll/rpll_inst/CLKOUT}] -master_clock ck -divide_by 4 [get_pins {*u_init/g_pll.pll/rpll_inst/CLKOUTD}]

// The bus clock side (papilio_ddr3_wb) and the DDR3 side talk through toggles with two flip-flops each way.
set_clock_groups -asynchronous -group [get_clocks {sys_clk}] -group [get_clocks {ck pclk}]

// DDR3 clock gates (DHCEN) sit on HCLK, about 2.3 ns ahead of the fclk registers that drive them, so CE belongs to the second
// falling edge after launch. The hold check stays on the first one: CE must land between the two, for both gates.
set_multicycle_path 2 -setup -end -from [get_clocks {ck}] -to [get_pins {*u_ddr3/u_gate_b/CE *u_ddr3/u_gate_l/CE}]
// DQS HOLD, driven from pclk: the same, for both byte lanes.
set_multicycle_path 2 -setup -end -from [get_clocks {pclk}] -to [get_pins {*u_ddr3/gen_dqs_controller[0].u_dqs/HOLD *u_ddr3/gen_dqs_controller[1].u_dqs/HOLD}]
set_multicycle_path 1 -hold -end -from [get_clocks {pclk}] -to [get_pins {*u_ddr3/gen_dqs_controller[0].u_dqs/HOLD *u_ddr3/gen_dqs_controller[1].u_dqs/HOLD}]
// Static while the clock restarts: the SERDES reset is released while fclk is stopped, and the clock phase is chosen while the PHY is in reset.
set_false_path -from [get_regs {*u_init/stop_ph_*}]
set_false_path -from [get_regs {*u_ddr3/serdes_rst_*}]
