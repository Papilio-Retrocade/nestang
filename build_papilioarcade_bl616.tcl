# build_papilioarcade_bl616.tcl — Gowin build script for nestang on Papilio Retrocade
#                                  using iosys_bl616 (UART) instead of iosys_retrocade (SPI)
#
# Target: GW2A-LV18PG256C8/I7 (GW2A-18C, Tang Primer 20K core)
# IO System: ESP32-S3 UART at 2 Mbps via FPGA pins E14 (uart_rx) / C9 (uart_tx)
# SDRAM: IS42S16160J-7, 16-bit, 32MB
#
# Usage:
#   gw_sh build_papilioarcade_bl616.tcl
#
# Output: impl/pnr/nestang_papilioarcade_bl616.fs

cd [file dirname [file normalize [info script]]]

set_device GW2A-LV18PG256C8/I7 -device_version C

# Board config: defines MCU_BL616, RES_720P, PLL_R, LED2, configPackage
# NOTE: PAPILIO_ARCADE is intentionally NOT defined (see papilioarcade_bl616.v).
# nestang_top.sv uses `ifdef PAPILIO_ARCADE: undefined → iosys_bl616 path is taken.
add_file src/boards/papilioarcade_bl616.v
add_file -type cst "src/boards/papilioarcade_bl616.cst"
add_file -type sdc "src/boards/nano20k.sdc"

# PLL files for GW2A-18C (rPLL, same parameters as nano20k but DEVICE=GW2A-18C)
add_file -type verilog "src/pllr_papilio/gowin_pll_hdmi.v"
add_file -type verilog "src/pllr_papilio/gowin_pll_nes.v"

# BL616 UART IO system and support modules
add_file -type verilog "src/iosys/iosys_bl616.v"
add_file -type verilog "src/iosys/uart_fixed.v"
add_file -type verilog "src/iosys/uart_fractional.v"
add_file -type verilog "src/iosys/textdisp.v"
add_file -type verilog "src/iosys/gowin_dpb_menu.v"

# NES core sources (same as SPI build)
add_file -type verilog "src/apu.v"
add_file -type verilog "src/autofire.v"
add_file -type verilog "src/cart.sv"
add_file -type verilog "src/compat.v"
add_file -type verilog "src/controller_snes.v"
add_file -type verilog "src/controller_ds2.sv"
add_file -type verilog "src/dpram.v"
add_file -type verilog "src/dualshock_controller.v"
add_file -type verilog "src/EEPROM_24C0x.sv"
add_file -type verilog "src/game_loader.v"
add_file -type verilog "src/hdmi2/audio_clock_regeneration_packet.sv"
add_file -type verilog "src/hdmi2/audio_info_frame.sv"
add_file -type verilog "src/hdmi2/audio_sample_packet.sv"
add_file -type verilog "src/hdmi2/auxiliary_video_information_info_frame.sv"
add_file -type verilog "src/hdmi2/hdmi.sv"
add_file -type verilog "src/hdmi2/packet_assembler.sv"
add_file -type verilog "src/hdmi2/packet_picker.sv"
add_file -type verilog "src/hdmi2/serializer.sv"
add_file -type verilog "src/hdmi2/source_product_description_info_frame.sv"
add_file -type verilog "src/hdmi2/tmds_channel.sv"
add_file -type verilog "src/mappers/generic.sv"
add_file -type verilog "src/mappers/iir_filter.v"
add_file -type verilog "src/mappers/JYCompany.sv"
add_file -type verilog "src/mappers/misc.sv"
add_file -type verilog "src/mappers/MMC1.sv"
add_file -type verilog "src/mappers/MMC2.sv"
add_file -type verilog "src/mappers/MMC3.sv"
add_file -type verilog "src/mappers/MMC5.sv"
add_file -type verilog "src/mappers/Namco.sv"
add_file -type verilog "src/mappers/Sachen.sv"
add_file -type verilog "src/mappers/Sunsoft.sv"
add_file -type verilog "src/nes.v"
add_file -type verilog "src/nes2hdmi.sv"
add_file -type verilog "src/nestang_top.sv"
add_file -type verilog "src/ppu.v"
add_file -type verilog "src/sdram_nes.v"
add_file -type verilog "src/t65/T65.v"
add_file -type verilog "src/t65/T65_ALU.v"
add_file -type verilog "src/t65/T65_MCode.v"
add_file -type verilog "src/t65/T65_Pack.v"
add_file -type verilog "src/uart_tx_V2.v"

set_option -synthesis_tool gowinsynthesis
set_option -top_module nestang_top
set_option -verilog_std sysv2017
set_option -rw_check_on_ram 1
set_option -use_mspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -multi_boot 1
set_option -place_option 2
set_option -output_base_name nestang_papilioarcade_bl616

run all
