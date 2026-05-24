# =============================================================================
# build_retrocade.tcl — gw_sh command-line build for the Papilio Retrocade
# carrier, based on the v0.4 (DDR3) NES core.
#
# Usage:   gw_sh build_retrocade.tcl
# Output:  impl/pnr/nestang_retrocade.fs
# =============================================================================

set_device GW2A-LV18PG256C8/I7 -name GW2A-18C

# --- Source files ---------------------------------------------------------
add_file -type verilog src/MicroCode.v
add_file -type verilog src/apu.v
add_file -type verilog src/compat.v
add_file -type verilog src/config.sv
add_file -type verilog src/cpu.v
add_file -type verilog src/ddr3_controller.v
add_file -type verilog src/ddr3_tester.v
add_file -type verilog src/dsp.v
add_file -type verilog src/game_loader.v
add_file -type verilog src/gowin_clkdiv/gowin_clkdiv.v
add_file -type verilog src/gowin_rpll_hdmi/gowin_rpll.v
add_file -type verilog src/gowin_rpll_nes/gowin_rpll.v
add_file -type verilog src/hdmi2/audio_clock_regeneration_packet.sv
add_file -type verilog src/hdmi2/audio_info_frame.sv
add_file -type verilog src/hdmi2/audio_sample_packet.sv
add_file -type verilog src/hdmi2/auxiliary_video_information_info_frame.sv
add_file -type verilog src/hdmi2/hdmi.sv
add_file -type verilog src/hdmi2/packet_assembler.sv
add_file -type verilog src/hdmi2/packet_picker.sv
add_file -type verilog src/hdmi2/serializer.sv
add_file -type verilog src/hdmi2/source_product_description_info_frame.sv
add_file -type verilog src/hdmi2/tmds_channel.sv
add_file -type verilog src/hw_sound.v
add_file -type verilog src/hw_uart.v
# --- FPGA-Companion SPI iosys subsystem (Phase 1: synth-only; outputs unused) -
add_file -type verilog src/iosys/iosys_retrocade.v
add_file -type verilog src/misc/mcu_spi.v
add_file -type verilog src/misc/hid.v
add_file -type verilog src/misc/sysctrl.v
add_file -type verilog src/misc/sd_card.v
add_file -type verilog src/misc/sdcmd_ctrl.v
add_file -type verilog src/misc/sd_rw.v
add_file -type verilog src/gowin_dpb/sector_dpram.v
add_file -type verilog src/memory_controller.v
add_file -type verilog src/mmu.v
add_file -type verilog src/nes.v
add_file -type verilog src/nes2hdmi.sv
add_file -type verilog src/nes_tang20k.v
add_file -type verilog src/ppu.v
add_file -type verilog src/sdram.v
add_file -type verilog src/uart_tx_V2.v

# --- Constraints ---------------------------------------------------------
add_file -type cst src/boards/retrocade.cst
add_file -type sdc src/nestang.sdc

# --- Build options -------------------------------------------------------
set_option -top_module NES_Tang20k
set_option -verilog_std sysv2017
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_reconfign_as_gpio 1
set_option -output_base_name nestang_retrocade

# (EMBED_GAME is defined directly in src/nes_tang20k.v for the Retrocade build.)

# --- Run synthesis / place & route ---------------------------------------
run all
