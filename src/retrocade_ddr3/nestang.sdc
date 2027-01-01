// Papilio Retrocade NES, all memories in the module DDR3. 27 MHz oscillator.
create_clock -name sys_clk -period 37.037037 -waveform {0 18.518519} [get_ports {sys_clk}]

// One PLL inside sdram_nes_ddr3: CK 27 * 64 / 5 = 345.6 MHz, pclk = CK / 4 = 86.4 MHz (net pclk), the NES clock = pclk / 4 from a register.
create_generated_clock -name ck -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 64 -divide_by 5 [get_nets {sdram/fclk4}]
create_generated_clock -name pclk -source [get_nets {sdram/fclk4}] -master_clock ck -divide_by 4 [get_nets {sdram/pclk_pll}]
create_generated_clock -name mclk -source [get_nets {sdram/pclk_pll}] -master_clock pclk -divide_by 4 [get_nets {sdram/mclk_r}]

// HDMI PLL: 27 * 55 / 4 = 371.25 MHz; CLKDIV divides by five.
create_generated_clock -name hclk5 -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 55 -divide_by 4 [get_nets {hclk5}]
create_generated_clock -name hclk -source [get_nets {hclk5}] -master_clock hclk5 -divide_by 5 [get_nets {hclk}]

create_clock -name mcu_clk -period 50 -waveform {0 25} [get_ports {mcu_clk}] -add

// Video: the frame buffer, OSD overlay and audio words cross between the NES and pixel clock domains by design
set_clock_groups -asynchronous -group [get_clocks {sys_clk ck pclk mclk}] -group [get_clocks {hclk hclk5}]

// clk (mclk) -> pclk. The core's requests are looked at 3 pclk after the mclk edge that launches them (mph == 2).
set_multicycle_path 3 -setup -end -from [get_clocks {mclk}] -to [get_clocks {pclk}]
set_multicycle_path 2 -hold -end -from [get_clocks {mclk}] -to [get_clocks {pclk}]

// pclk -> mclk. Read data is in doutA and doutB at least 3 pclk before the core takes it (the late counters check this).
set_multicycle_path 3 -setup -start -from [get_clocks {pclk}] -to [get_clocks {mclk}]
set_multicycle_path 2 -hold -start -from [get_clocks {pclk}] -to [get_clocks {mclk}]
// The loader acknowledge changes 2 pclk before an mclk edge.
set_multicycle_path 2 -setup -start -from [get_regs {sdram/ld_req_ack_*}] -to [get_clocks {mclk}]
set_multicycle_path 1 -hold -start -from [get_regs {sdram/ld_req_ack_*}] -to [get_clocks {mclk}]

// DDR3 clock gates (DHCEN) sit on HCLK, about 2.3 ns ahead of the fclk4 registers that drive them, so CE belongs to the
// second falling edge after launch. The hold check stays on the first one: CE must land between the two, for both gates.
set_multicycle_path 2 -setup -end -from [get_clocks {ck}] -to [get_pins {sdram/u_ddr3/u_gate_b/CE sdram/u_ddr3/u_gate_l/CE}]
// DQS HOLD, driven from pclk: the same, for both byte lanes.
set_multicycle_path 2 -setup -end -from [get_clocks {pclk}] -to [get_pins {sdram/u_ddr3/gen_dqs_controller[0].u_dqs/HOLD sdram/u_ddr3/gen_dqs_controller[1].u_dqs/HOLD}]
// Static while the clock restarts; the SERDES reset is released while fclk is stopped.
set_false_path -from [get_regs {sdram/stop_ph_*}]
set_false_path -from [get_regs {sdram/u_ddr3/serdes_rst_*}]
