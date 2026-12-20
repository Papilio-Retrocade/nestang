//
// NESTang top level for the Papilio Retrocade
//
// NES core and mappers are NESTang's (nand2mario, GPL-3.0), unchanged. The wrapper follows
// snescore's Retrocade shell: ESP32-S3 FPGA-Companion over SPI (menu, OSD, pads), ROM read
// from the SD card inside the FPGA, 16-bit external SDRAM, HDMI 720p.
//
// With no ROM loaded the NES is held in reset and a palette test pattern is shown instead,
// so HDMI can be checked before any cartridge exists.
//

import configPackage::*;

module nestang_retrocade_top (
    input sys_clk,                      // 27 MHz

    input s0_n,                         // Key1, active low: reset

    // HDMI TX
    output       tmds_clk_p,
    output       tmds_clk_n,
    output [2:0] tmds_d_p,
    output [2:0] tmds_d_n,

    // MicroSD
    output      sdclk,
    inout       sdcmd,
    inout [3:0] sddat,

    // FPGA Companion (ESP32-S3)
    input  mcu_din,
    output mcu_dout,
    input  mcu_clk,
    input  mcu_ss,
    output mcu_intn,

    // SDRAM
    output O_sdram_clk,
    output O_sdram_cke,
    output O_sdram_cs_n,
    output O_sdram_cas_n,
    output O_sdram_ras_n,
    output O_sdram_wen_n,
    inout  [SDRAM_DATA_WIDTH-1:0] IO_sdram_dq,
    output [SDRAM_ROW_WIDTH-1:0]  O_sdram_addr,
    output [1:0]                  O_sdram_ba,
    output [SDRAM_DATA_WIDTH/8-1:0] O_sdram_dqm
);

///////////////////////////
// Clocks and reset
///////////////////////////

wire clk;       // 21.6 MHz NES clock
wire fclk;      // 3x clk, SDRAM clock
wire hclk;      // 720p pixel clock: 74.25 MHz
wire hclk5;     // 5x pixel clock: 371.25 MHz
wire pll_nes_lock, pll_hdmi_lock;

gowin_pll_nes pll_nes(.clkin(sys_clk), .clkout(fclk), .clkoutd3(clk), .clkoutp(O_sdram_clk), .lock(pll_nes_lock));
gowin_pll_hdmi pll_hdmi(.clkin(sys_clk), .clkout(hclk5), .lock(pll_hdmi_lock));

CLKDIV #(.DIV_MODE(5)) div5 (
    .CLKOUT(hclk),
    .HCLKIN(hclk5),
    .RESETN(pll_hdmi_lock),
    .CALIB(1'b0)
);

wire s0 = ~s0_n;
reg sys_resetn = 0;
reg [7:0] reset_cnt = 255;      // hold reset for 255 clocks after the PLLs lock
always @(posedge clk) begin
    if (!pll_nes_lock || !pll_hdmi_lock || s0) begin
        reset_cnt <= 255;
        sys_resetn <= 0;
    end else begin
        reset_cnt <= reset_cnt == 0 ? 0 : reset_cnt - 1;
        if (reset_cnt == 0) sys_resetn <= 1;
    end
end

///////////////////////////
// NES
///////////////////////////

wire [1:0] system_type = 2'b0;

reg reset_nes = 1;
reg clkref;
wire [5:0] color;
wire [15:0] sample;
wire [8:0] scanline;
wire [8:0] cycle;
wire [2:0] joypad_out;
wire joypad_strobe = joypad_out[0];
wire [1:0] joypad_clock;
wire [4:0] joypad1_data, joypad2_data;
wire [1:0] nes_ce;

wire [21:0] memory_addr_cpu, memory_addr_ppu;
wire memory_read_cpu, memory_read_ppu;
wire memory_write_cpu, memory_write_ppu;
wire [7:0] memory_din_cpu, memory_din_ppu;
wire [7:0] memory_dout_cpu, memory_dout_ppu;

reg [7:0] joypad_bits, joypad_bits2;
reg [1:0] last_joypad_clock;

wire int_audio, ext_audio;

reg  [63:0] mapper_flags;
wire [63:0] loader_flags;

NES nes(
    .clk(clk), .reset_nes(reset_nes), .cold_reset(1'b0),
    .sys_type(system_type), .nes_div(nes_ce),
    .mapper_flags(mapper_flags),
    .sample(sample), .color(color),
    .joypad_out(joypad_out), .joypad_clock(joypad_clock),
    .joypad1_data(joypad1_data), .joypad2_data(joypad2_data),

    .fds_busy(), .fds_eject(), .diskside_req(), .diskside(),        // disk system
    .audio_channels(5'b11111),  // enable all channels

    .cpumem_addr(memory_addr_cpu),
    .cpumem_read(memory_read_cpu),
    .cpumem_din(memory_din_cpu),
    .cpumem_write(memory_write_cpu),
    .cpumem_dout(memory_dout_cpu),
    .ppumem_addr(memory_addr_ppu),
    .ppumem_read(memory_read_ppu),
    .ppumem_write(memory_write_ppu),
    .ppumem_din(memory_din_ppu),
    .ppumem_dout(memory_dout_ppu),

    .bram_addr(), .bram_din(), .bram_dout(), .bram_write(), .bram_override(),

    .cycle(cycle), .scanline(scanline),
    .int_audio(int_audio),
    .ext_audio(ext_audio),

    .apu_ce(), .gg(), .gg_code(), .gg_avail(), .gg_reset(), .emphasis(), .save_written()
);

assign int_audio = 1;
assign ext_audio = (mapper_flags[7:0] == 19) | (mapper_flags[7:0] == 24) | (mapper_flags[7:0] == 26);

///////////////////////////
// ROM loading
///////////////////////////

wire sdram_busy;
wire sdram_ready = ~sdram_busy;

wire loading;
wire [7:0] loader_do;
wire loader_do_valid;
wire loader_do_ready;

reg loading_r;
always @(posedge clk) loading_r <= loading;
wire loader_reset = loading & ~loading_r;

wire [21:0] loader_addr;
wire [7:0]  loader_write_data;
wire loader_write;
wire loader_busy, loader_done, loader_fail;

// ROM parser: iNES header -> byte addresses in the SDRAM
GameLoader loader(
    .clk(clk), .reset(~sys_resetn | loader_reset), .downloading(loading),
    .filetype({4'b0000, 1'b0, 1'b0, 1'b1, 1'b0}),      // NES file
    .is_bios(1'b0), .invert_mirroring(1'b0),
    .indata(loader_do), .indata_clk(loader_do_valid),

    .mem_addr(loader_addr), .mem_data(loader_write_data), .mem_write(loader_write),
    .bios_download(),
    .mapper_flags(loader_flags), .busy(loader_busy), .done(loader_done),
    .error(loader_fail), .rom_loaded()
);

always @(posedge clk)
    if (loader_done) mapper_flags <= loader_flags;

// Every byte the parser writes becomes one toggle request to the SDRAM. Address and data are registered
// first and the request toggles one clk later, so the SDRAM never sees the request before its data. The
// companion offers the next byte only when nothing is pending and ld_req == ld_ack again, so nothing is lost.
reg ld_req = 0;
reg ld_pend = 0;
wire ld_ack;
reg [21:0] ld_addr;
reg [7:0]  ld_data;
always @(posedge clk) begin
    if (!sys_resetn) begin
        ld_req <= 1'b0;
        ld_pend <= 1'b0;
    end else begin
        if (loader_write) begin
            ld_addr <= loader_addr;
            ld_data <= loader_write_data;
            ld_pend <= 1'b1;
        end
        if (ld_pend) begin
            ld_pend <= 1'b0;
            ld_req  <= ~ld_req;
        end
    end
end
assign loader_do_ready = ~ld_pend & ~loader_write & (ld_req == ld_ack) & sdram_ready;

// A ROM was loaded without error. Cleared when a new load starts, so a failed or truncated file
// leaves the NES in reset (test pattern) instead of running on half-overwritten SDRAM.
reg rom_present = 0;
always @(posedge clk) begin
    if (!sys_resetn || loader_reset) rom_present <= 0;
    else if (loading_r && !loading && loader_done && !loader_fail) rom_present <= 1;
end

///////////////////////////
// SDRAM
///////////////////////////

sdram_nes sdram (
    .clk(fclk), .clkref(clkref), .resetn(sys_resetn), .busy(sdram_busy),

    .SDRAM_DQ(IO_sdram_dq), .SDRAM_A(O_sdram_addr), .SDRAM_BA(O_sdram_ba),
    .SDRAM_nCS(O_sdram_cs_n), .SDRAM_nWE(O_sdram_wen_n), .SDRAM_nRAS(O_sdram_ras_n),
    .SDRAM_nCAS(O_sdram_cas_n), .SDRAM_CKE(O_sdram_cke), .SDRAM_DQM(O_sdram_dqm),

    // PPU (idle while a ROM is loading)
    .addrA(memory_addr_ppu), .weA(memory_write_ppu & ~loading), .dinA(memory_dout_ppu),
    .oeA(memory_read_ppu & ~loading), .doutA(memory_din_ppu),

    // CPU
    .addrB(memory_addr_cpu), .weB(memory_write_cpu & ~loading), .dinB(memory_dout_cpu),
    .oeB(memory_read_cpu & ~loading), .doutB(memory_din_cpu),

    // ROM loader
    .ld_addr(ld_addr), .ld_din(ld_data), .ld_req(ld_req), .ld_req_ack(ld_ack)
);

// NES reset: held while loading, until a ROM has been loaded, and while the OSD says reset
wire osd_reset;
always @(posedge clk) begin
    clkref <= ~clkref;
    if (~sys_resetn | ~rom_present | osd_reset | loading)
        reset_nes <= 1;
    else begin
        reset_nes <= 0;
        if (reset_nes) clkref <= 1;     // start the NES on a clean clkref phase
    end
end

///////////////////////////
// Companion link, OSD, pads
///////////////////////////

wire [11:0] joy1, joy2;
wire        overlay_c;
wire [14:0] overlay_color_c;
wire [7:0]  overlay_x, overlay_y;
wire [7:0]  dbg_comp;

companion_nes #(.CORE_ID(8'h07)) companion (
    .clk(clk), .resetn(sys_resetn),

    .sd_clk(sdclk), .sd_cmd(sdcmd), .sd_dat(sddat),

    .mcu_din(mcu_din), .mcu_dout(mcu_dout), .mcu_clk(mcu_clk), .mcu_ss(mcu_ss),
    .mcu_intn(mcu_intn), .mcu_spare(1'b0),

    .osd_clk(hclk),
    .osd_enable(overlay_c),
    .osd_color(overlay_color_c),
    .osd_x(overlay_x),
    .osd_y(overlay_y),

    .buttons({1'b0, s0}),
    .system_reset(osd_reset),

    .joy1_btns(joy1),
    .joy2_btns(joy2),

    .dout(loader_do), .dout_valid(loader_do_valid), .dout_ready(loader_do_ready),
    .loading(loading)
`ifdef RETROCADE_DEBUG
    , .dbg(dbg_comp)
`endif
);

// Joypads, as FPGA-Companion delivers an Xbox BLE pad with the button order fixed to 0 (see sysctrl.v):
// joy[8] = A button (and Xbox button), joy[0] = B button and left stick click, joy[1] = X button,
// joy[9] = right stick click, joy[2] = View, joy[4..7] = up/down/left/right. Menu opens the OSD and is not forwarded.
// NES A = joy[8], NES B = joy[0] | joy[1], Start = joy[9] (stopgap until Companion's pad mapping is fixed), Select = joy[2].
// No turbo buttons for now.
wire auto_a, auto_b, auto_a2, auto_b2;
Autofire af_a  (.clk(clk), .resetn(sys_resetn), .btn(1'b0), .out(auto_a));
Autofire af_b  (.clk(clk), .resetn(sys_resetn), .btn(1'b0), .out(auto_b));
Autofire af_a2 (.clk(clk), .resetn(sys_resetn), .btn(1'b0), .out(auto_a2));
Autofire af_b2 (.clk(clk), .resetn(sys_resetn), .btn(1'b0), .out(auto_b2));

always @(posedge clk) begin
    if (joypad_strobe) begin
        joypad_bits  <= {joy1[7:4], joy1[3] | joy1[9], joy1[2], joy1[0] | joy1[1] | auto_b, joy1[8] | auto_a};
        joypad_bits2 <= {joy2[7:4], joy2[3] | joy2[9], joy2[2], joy2[0] | joy2[1] | auto_b2, joy2[8] | auto_a2};
    end
    if (!joypad_clock[0] && last_joypad_clock[0])
        joypad_bits <= {1'b1, joypad_bits[7:1]};
    if (!joypad_clock[1] && last_joypad_clock[1])
        joypad_bits2 <= {1'b1, joypad_bits2[7:1]};
    last_joypad_clock <= joypad_clock;
end
assign joypad1_data[0] = joypad_bits[0];
assign joypad2_data[0] = joypad_bits2[0];
assign joypad1_data[4:1] = 4'b0;
assign joypad2_data[4:1] = 4'b0;

///////////////////////////
// Video
///////////////////////////

// Palette test pattern: 16 x 4 swatches of the NES palette, one pixel per clock. It stands in for the
// PPU until the first ROM has been loaded.
reg [8:0] tp_cycle = 0, tp_scanline = 0;
always @(posedge clk) begin
    if (tp_cycle == 9'd255) begin
        tp_cycle <= 0;
        tp_scanline <= (tp_scanline == 9'd239) ? 9'd0 : tp_scanline + 9'd1;
    end else
        tp_cycle <= tp_cycle + 9'd1;
end
wire [5:0] tp_color = {tp_scanline[7:6], tp_cycle[7:4]};

wire [5:0] v_color    = rom_present ? color    : tp_color;
wire [8:0] v_cycle    = rom_present ? cycle    : tp_cycle;
wire [8:0] v_scanline = rom_present ? scanline : tp_scanline;

// Overlay: OSD from the Companion, plus bring-up status boxes in the corner
wire overlay;
wire [14:0] overlay_color;
`ifdef RETROCADE_DEBUG
// green = 1, red = 0. Row 1: 0 sdram_ready, 1 nes pll lock, 2 hdmi pll lock, 3 loading seen, 4 loader done, 5 rom present
// Row 2: 0 sd_busy seen, 1 sd_outen seen, 2 sd_done seen, 3 byte offered seen, 4 loader fail, 5 NES running
reg dbg_loading_seen = 1'b0, dbg_busy_seen = 1'b0, dbg_outen_seen = 1'b0, dbg_done_seen = 1'b0, dbg_byte_seen = 1'b0;
always @(posedge clk) begin
    if (loading) dbg_loading_seen <= 1'b1;
    if (dbg_comp[1]) dbg_busy_seen <= 1'b1;
    if (dbg_comp[2]) dbg_outen_seen <= 1'b1;
    if (dbg_comp[3]) dbg_done_seen <= 1'b1;
    if (loader_do_valid) dbg_byte_seen <= 1'b1;
end
wire [5:0] dbg_bits  = {rom_present, loader_done, dbg_loading_seen, pll_hdmi_lock, pll_nes_lock, sdram_ready};
wire [5:0] dbg_bits2 = {~reset_nes, loader_fail, dbg_byte_seen, dbg_done_seen, dbg_outen_seen, dbg_busy_seen};
wire [7:0] dbg_xo = overlay_x - 8'd4;
wire [2:0] dbg_idx = (dbg_xo >= 8'd144) ? 3'd7 : 3'(dbg_xo / 8'd24);
wire dbg_col_ok = overlay_x >= 8'd4 && (dbg_xo % 8'd24) < 8'd20 && dbg_idx < 3'd6;
wire dbg_row1 = overlay_y >= 8'd4  && overlay_y < 8'd20 && dbg_col_ok;
wire dbg_row2 = overlay_y >= 8'd24 && overlay_y < 8'd40 && dbg_col_ok;
wire dbg_in_box = dbg_row1 | dbg_row2;
wire dbg_val = dbg_row1 ? dbg_bits[dbg_idx] : dbg_bits2[dbg_idx];
assign overlay       = overlay_c | dbg_in_box;
assign overlay_color = dbg_in_box ? (dbg_val ? 15'h03E0 : 15'h7C00) : overlay_color_c;
`else
assign overlay       = overlay_c;
assign overlay_color = overlay_color_c;
`endif

nes2hdmi u_hdmi (
    .clk(clk), .resetn(sys_resetn),
    .color(v_color), .cycle(v_cycle),
    .scanline(v_scanline), .sample(sample >> 1),
    .aspect_8x7(1'b0),
    .overlay(overlay), .overlay_x(overlay_x), .overlay_y(overlay_y),
    .overlay_color(overlay_color),
    .clk_pixel(hclk), .clk_5x_pixel(hclk5),
    .tmds_clk_n(tmds_clk_n), .tmds_clk_p(tmds_clk_p),
    .tmds_d_n(tmds_d_n), .tmds_d_p(tmds_d_p)
);

endmodule
