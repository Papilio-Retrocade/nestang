// Papilio Retrocade: 27 MHz oscillator. NES clocks come from gowin_pll_nes (27 * 12 / 5 = 64.8 MHz, /3 = 21.6 MHz).
create_clock -name sys_clk -period 37.037 -waveform {0 18.518} [get_ports {sys_clk}]
create_generated_clock -name fclk -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 12 -divide_by 5 [get_nets {fclk}]
create_generated_clock -name clk -source [get_nets {fclk}] -master_clock fclk -divide_by 3 [get_nets {clk}]

// HDMI PLL: 27 * 55 / 4 = 371.25 MHz; CLKDIV divides by five.
create_generated_clock -name hclk5 -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 55 -divide_by 4 [get_nets {hclk5}]
create_generated_clock -name hclk -source [get_nets {hclk5}] -master_clock hclk5 -divide_by 5 [get_nets {hclk}]

create_clock -name mcu_clk -period 50 -waveform {0 25} [get_ports {mcu_clk}] -add

// NES/loader to SDRAM, 3 fclk cycles (as in NESTang's own constraints)
set_multicycle_path 3 -end -setup -from [get_clocks {clk}] -to [get_clocks {fclk}]
set_multicycle_path 2 -end -hold -from [get_clocks {clk}] -to [get_clocks {fclk}]

// SDRAM to NES, 2 fclk cycles
set_multicycle_path 2 -start -setup -from [get_clocks {fclk}] -to [get_clocks {clk}]
set_multicycle_path 1 -start -hold -from [get_clocks {fclk}] -to [get_clocks {clk}]

// Video: the frame buffer, OSD overlay and audio words cross between the NES and pixel clock domains by design
set_clock_groups -asynchronous -group [get_clocks {sys_clk clk fclk}] -group [get_clocks {hclk hclk5}]
