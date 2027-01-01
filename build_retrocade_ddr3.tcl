# NESTang for the Papilio Retrocade, DDR3 test build (module DDR3 instead of the carrier SDRAM) (Tang Primer 20K module GW2A-LV18PG256C8/I7, ESP32-S3 FPGA-Companion)
# Usage: gw_sh build_retrocade_ddr3.tcl
set_device GW2A-LV18PG256C8/I7 -device_version C

# build options and package first
add_file "src/retrocade_ddr3/config.vh"
add_file -type verilog "src/retrocade_ddr3/config.v"

add_file -type verilog "src/retrocade_ddr3/nestang_ddr3_top.sv"
add_file -type cst "src/retrocade_ddr3/nestang.cst"
add_file -type sdc "src/retrocade_ddr3/nestang.sdc"
add_file -type verilog "src/retrocade/gowin_pll_hdmi.v"
add_file -type verilog "src/retrocade_ddr3/sdram_nes_ddr3.v"
add_file -type verilog "src/retrocade_ddr3/ddr3_phy.v"
add_file -type verilog "src/retrocade_ddr3/ddr3only_pll.v"
add_file "src/retrocade_ddr3/nes_xml.hex"
add_file -type verilog "src/retrocade/companion_nes.v"
add_file -type verilog "src/retrocade/nes_rom_feeder.v"
add_file -type verilog "src/retrocade/sector_dpram.v"

# FPGA-Companion link (from snescore src/mistle)
add_file -type verilog "src/mistle/mcu_spi.v"
add_file -type verilog "src/mistle/sysctrl.v"
add_file -type verilog "src/mistle/hid.v"
add_file -type verilog "src/mistle/osd_u8g2.v"
add_file -type verilog "src/mistle/sd_card.v"
add_file -type verilog "src/mistle/sd_rw.v"
add_file -type verilog "src/mistle/sdcmd_ctrl.v"

# NES core, unchanged
add_file -type verilog "src/apu.v"
add_file -type verilog "src/autofire.v"
add_file -type verilog "src/cart.sv"
add_file -type verilog "src/compat.v"
add_file -type verilog "src/dpram.v"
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
add_file -type verilog "src/ppu.v"
add_file -type verilog "src/t65/T65.v"
add_file -type verilog "src/t65/T65_ALU.v"
add_file -type verilog "src/t65/T65_MCode.v"
add_file -type verilog "src/t65/T65_Pack.v"

set_option -output_base_name nestang_ddr3
set_option -synthesis_tool gowinsynthesis
set_option -top_module nestang_ddr3_top
set_option -verilog_std sysv2017
set_option -rw_check_on_ram 1
set_option -use_mspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -use_sspi_as_gpio 1
# place_option 1 and route_option 1 are what the SNES DDR3 build needed to meet timing (Gowin 1.9.11.03)
set_option -place_option 1
set_option -route_option 1

run all

# Every pin of the top level must be placed (the DDR3 control lines are easy to lose): Retrocade unplaced-pin check.
if {[info exists ::env(CHECK_PINS)]} {
    set check_pins $::env(CHECK_PINS)
} else {
    set check_pins "C:/development/papilio-works/tools/retrocade/check_pins.py"
}
if {[catch {exec python -I $check_pins [pwd]} pins_out]} {
    puts $pins_out
    puts "ERROR: check_pins.py failed: unplaced pins (or checker missing)"
    exit 1
}
puts $pins_out
