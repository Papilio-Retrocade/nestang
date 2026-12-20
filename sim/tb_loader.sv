// Testbench: SD sector source -> nes_rom_feeder -> GameLoader -> request/ack -> sdram_nes -> SDRAM model.
// Checks that every ROM byte lands at the right SDRAM address (PRG at 0, CHR at 0x200000) with the loader
// held off by dout_ready, and that CPU/PPU reads after the load return the same data.
// Run from the repo root (oss-cad-suite):
//   iverilog -g2012 -o tb.vvp src/retrocade/config.v sim/tb_loader.sv src/retrocade/nes_rom_feeder.v src/retrocade/sdram_nes.v src/game_loader.v && vvp tb.vvp
`timescale 1ns/1ps
import configPackage::*;

module tb_loader;

reg fclk = 0;
always #7.716 fclk = ~fclk;             // 64.8 MHz
reg [1:0] div = 0;
reg clk = 0;
always @(posedge fclk) begin            // clk = fclk / 3
    div <= div == 2 ? 0 : div + 1;
    if (div == 2) clk <= 1; else if (div == 0) clk <= 0;
end

reg resetn = 0;
initial begin #500 resetn = 1; end

// ---- ROM image ----
localparam PRG = 2, CHR = 1;
localparam SIZE = 16 + PRG*16384 + CHR*8192;
reg [7:0] rom [0:SIZE-1];
reg [7:0] rom2 [0:SIZE-1];      // a second, different image
reg sel = 0;                    // which image the SD card model serves
integer i;
initial begin
    for (i = 0; i < SIZE; i = i + 1) rom[i] = (i * 7 + (i >> 8) * 13 + 5) & 8'hff;
    for (i = 0; i < SIZE; i = i + 1) rom2[i] = rom[i] ^ 8'h5A;
    rom[0] = 8'h4E; rom[1] = 8'h45; rom[2] = 8'h53; rom[3] = 8'h1A;
    rom[4] = PRG; rom[5] = CHR; rom[6] = 0; rom[7] = 0;
    for (i = 8; i < 16; i = i + 1) rom[i] = 0;
    for (i = 0; i < 16; i = i + 1) rom2[i] = rom[i];
end

// ---- SD card model: sector read takes ~2 us, then bytes come out at one per 2 clk ----
reg image_mounted = 0;
reg [23:0] image_size = 0;
wire sd_rd; wire [31:0] sd_sector;
reg sd_busy = 0, sd_done = 0, sd_outen = 0;
reg [8:0] sd_outaddr = 0; reg [7:0] sd_outdata = 0;
integer k;
always @(posedge clk) begin
    sd_done <= 0;
    sd_outen <= 0;
    if (sd_rd && !sd_busy) begin
        sd_busy <= 1;
        k = 0;
    end else if (sd_busy) begin
        k = k + 1;
        if (k > 100 && k < 100 + 1026 && (k % 2 == 0)) begin
            sd_outen <= 1;
            sd_outaddr <= (k - 100) / 2 - 1 + 1;
            sd_outaddr <= (k - 102) / 2;
            sd_outdata <= (sd_sector * 512 + (k - 102) / 2 < SIZE) ? (sel ? rom2[sd_sector * 512 + (k - 102) / 2] : rom[sd_sector * 512 + (k - 102) / 2]) : 8'hEE;
        end
        if (k == 100 + 1026 + 4) begin sd_busy <= 0; sd_done <= 1; end
    end
end

wire [7:0] loader_do; wire loader_do_valid, loader_do_ready, loading;
wire [3:0] dbg_state;
nes_rom_feeder feeder (
    .clk(clk), .resetn(resetn),
    .image_mounted(image_mounted), .image_size(image_size),
    .sd_rd(sd_rd), .sd_sector(sd_sector), .sd_busy(sd_busy), .sd_done(sd_done),
    .sd_outen(sd_outen), .sd_outaddr(sd_outaddr), .sd_outdata(sd_outdata),
    .dout(loader_do), .dout_valid(loader_do_valid), .dout_ready(loader_do_ready), .loading(loading),
    .dbg_state(dbg_state)
);

// ---- same glue as the top ----
reg loading_r; always @(posedge clk) loading_r <= loading;
integer loads = 0; always @(posedge clk) if (loading & ~loading_r) loads = loads + 1;
wire loader_reset = loading & ~loading_r;
wire [21:0] loader_addr; wire [7:0] loader_write_data; wire loader_write;
wire loader_done, loader_busy, loader_fail; wire [63:0] loader_flags;
GameLoader loader(
    .clk(clk), .reset(~resetn | loader_reset), .downloading(loading),
    .filetype(8'b0000_0010), .is_bios(1'b0), .invert_mirroring(1'b0),
    .indata(loader_do), .indata_clk(loader_do_valid),
    .mem_addr(loader_addr), .mem_data(loader_write_data), .mem_write(loader_write),
    .bios_download(), .mapper_flags(loader_flags), .busy(loader_busy), .done(loader_done),
    .error(loader_fail), .rom_loaded()
);
reg ld_req = 0, ld_pend = 0; wire ld_ack; reg [21:0] ld_addr; reg [7:0] ld_data;
always @(posedge clk) begin
    if (!resetn) begin ld_req <= 0; ld_pend <= 0; end
    else begin
        if (loader_write) begin ld_addr <= loader_addr; ld_data <= loader_write_data; ld_pend <= 1; end
        if (ld_pend) begin ld_pend <= 0; ld_req <= ~ld_req; end
    end
end
wire sdram_busy;
assign loader_do_ready = ~ld_pend & ~loader_write & (ld_req == ld_ack) & ~sdram_busy;

// ---- SDRAM ----
wire [15:0] dq; wire [12:0] sa; wire [1:0] sba, sdqm; wire scs, swe, sras, scas, scke;
reg clkref = 0;
always @(posedge clk) clkref <= ~clkref;
reg [21:0] addrA = 0, addrB = 0; reg oeA = 0, oeB = 0;
wire [7:0] doutA, doutB;
sdram_nes sdram (
    .clk(fclk), .clkref(clkref), .resetn(resetn), .busy(sdram_busy),
    .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_BA(sba), .SDRAM_nCS(scs), .SDRAM_nWE(swe), .SDRAM_nRAS(sras),
    .SDRAM_nCAS(scas), .SDRAM_CKE(scke), .SDRAM_DQM(sdqm),
    .addrA(addrA), .weA(1'b0), .dinA(8'h00), .oeA(oeA), .doutA(doutA),
    .addrB(addrB), .weB(1'b0), .dinB(8'h00), .oeB(oeB), .doutB(doutB),
    .ld_addr(ld_addr), .ld_din(ld_data), .ld_req(ld_req), .ld_req_ack(ld_ack)
);

// minimal W9825G6 model: 4 banks, CL2, burst 1, auto precharge
reg [15:0] mem [0:(1<<21)-1];
reg [12:0] row [0:3]; reg act [0:3];
reg [15:0] rd_pipe [0:2]; reg rd_en [0:2];
reg [15:0] dq_drv; reg dq_oe;
assign dq = dq_oe ? dq_drv : 16'hzzzz;
integer errors = 0, writes = 0;
wire [3:0] cmd = {scs, sras, scas, swe};
always @(posedge fclk) begin
    dq_oe <= 0;
    rd_en[0] <= 0;
    if (rd_en[0]) begin dq_oe <= 1; dq_drv <= rd_pipe[0]; end   // CL2: data visible one edge after the one that samples the command
    case (cmd)
    4'b0011: begin  // activate
        if (act[sba]) begin $display("ERR: activate of an open bank %0d at %0t", sba, $time); errors = errors + 1; end
        act[sba] <= 1; row[sba] <= sa;
    end
    4'b0100: begin  // write
        if (!act[sba]) begin $display("ERR: write to closed bank at %0t", $time); errors = errors + 1; end
        if (!sdqm[0]) mem[{sba[0], row[sba][10:0], sa[8:0]}][7:0]  <= dq[7:0];
        if (!sdqm[1]) mem[{sba[0], row[sba][10:0], sa[8:0]}][15:8] <= dq[15:8];
        act[sba] <= 0;  // auto precharge
        writes = writes + 1;
    end
    4'b0101: begin  // read
        if (!act[sba]) begin $display("ERR: read from closed bank at %0t", $time); errors = errors + 1; end
        rd_pipe[0] <= mem[{sba[0], row[sba][10:0], sa[8:0]}]; rd_en[0] <= 1;
        act[sba] <= 0;
    end
    default: ;
    endcase
end
initial begin act[0]=0; act[1]=0; act[2]=0; act[3]=0; end

// ---- run ----
function [7:0] mem_byte(input [21:0] a);
    reg [15:0] w;
    begin w = mem[{a[21], a[20:10], a[9:1]}]; mem_byte = a[0] ? w[15:8] : w[7:0]; end
endfunction

integer n, bad, readbad;
reg [7:0] got;
initial begin
    wait (resetn);
    wait (!sdram_busy);
    repeat (50) @(posedge clk);
    @(negedge clk); image_size = SIZE; image_mounted = 1; @(negedge clk); image_mounted = 0;
    wait (loading);
    // a second image is mounted while the first is still being transferred: it must wait its turn
    repeat (3000) @(posedge clk);
    if (!loading) $fatal(1, "first load ended too early to test a replacement mount");
    @(negedge clk); sel = 1; image_mounted = 1; @(negedge clk); image_mounted = 0;
    wait (loads == 2 && !loading);
    repeat (50) @(posedge clk);
    bad = 0;
    for (n = 0; n < PRG*16384; n = n + 1)
        if (mem_byte(n) !== rom2[16+n]) begin if (bad < 5) $display("PRG mismatch at %0d: %h vs %h", n, mem_byte(n), rom2[16+n]); bad = bad + 1; end
    for (n = 0; n < CHR*8192; n = n + 1)
        if (mem_byte(22'h200000 + n) !== rom2[16+PRG*16384+n]) begin if (bad < 5) $display("CHR mismatch at %0d", n); bad = bad + 1; end
    $display("loaded %0d bytes in SDRAM writes=%0d, mismatches=%0d, done=%b fail=%b flags[7:0]=%0d", SIZE-16, writes, bad, loader_done, loader_fail, loader_flags[7:0]);
    // reads through port B (CPU) and port A (PPU), one at a time, like the NES does
    readbad = 0;
    for (n = 0; n < 200; n = n + 1) begin
        @(posedge clk); while (!clkref) @(posedge clk);
        addrB = n * 97 % (PRG*16384); oeB = 1;
        repeat (4) @(posedge clk);
        got = doutB; oeB = 0;
        if (got !== rom2[16 + addrB]) begin readbad = readbad + 1; if (readbad < 4) $display("CPU read mismatch at %h: %h vs %h", addrB, got, rom2[16+addrB]); end
        @(posedge clk); while (!clkref) @(posedge clk);
        addrA = 22'h200000 + n * 31 % (CHR*8192); oeA = 1;
        repeat (4) @(posedge clk);
        got = doutA; oeA = 0;
        if (got !== rom2[16 + PRG*16384 + (addrA - 22'h200000)]) begin readbad = readbad + 1; if (readbad < 4) $display("PPU read mismatch at %h: %h vs %h", addrA, got, rom2[16 + PRG*16384 + (addrA - 22'h200000)]); end
    end
    $display("read mismatches=%0d  protocol errors=%0d", readbad, errors);
    if (bad == 0 && readbad == 0 && errors == 0 && loader_done && !loader_fail) begin $display("PASS"); $finish; end
    else $fatal(1, "FAIL");
end
initial begin #60_000_000 $fatal(1, "TIMEOUT loading=%b state=%0d", loading, dbg_state); end
endmodule
