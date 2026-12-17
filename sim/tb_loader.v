// tb_loader.v - End-to-end SPI → GameLoader verification
//
// This testbench proves the spi_active fix in nes_tang20k.v:
//   SPI ROM stream -> SROM_FSM -> spi_active mux -> GameLoader -> stub RAM
//                                                              -> loader_done HIGH
//
// ROOT CAUSE BEING TESTED:
//   In iosys_retrocade.v SROM_LOADING state, on the final byte:
//     rom_do_valid <= 1'b1 and rom_loading <= 1'b0 are set on the SAME cycle.
//   Without the fix, spi_active = spi_rom_loading, which deasserts before
//   spi_byte_ready fires, so loader_clk never pulses for the last byte.
//   GameLoader stays at bytes_left=1, loader_done never fires, NES stays in reset.
//
// FIX BEING VALIDATED:
//   spi_active = spi_rom_loading || spi_byte_ready
//   extends the SPI mux selection until spi_byte_ready drains,
//   guaranteeing the last byte reaches GameLoader.
//
// Expected result (battlecity.nes, 24592 bytes):
//   - GameLoader state 0 -> 1 -> 2 -> done
//   - 24576 writes (16384 PRG + 8192 CHR; header bytes not written to RAM)
//   - loader_done = 1
//   - PASS message printed
//
// Compile:
//   iverilog -g2012 -o tb_loader.vvp tb_loader.v srom_dut.v ^
//            ../src/misc/mcu_spi.v ../src/game_loader.v
// Run:
//   vvp tb_loader.vvp +rom=C:/Users/jackg/Downloads/nes/battlecity.nes
// Or run via:
//   powershell -File run_loader_sim.ps1

`timescale 1ns / 1ps

module tb_loader;

  // =========================================================================
  // Timing parameters
  // =========================================================================
  parameter FPGA_CLK_HALF = 16;   // 32 ns period → ~31.25 MHz (≈ 32.25 MHz target)
  parameter SPI_CLK_HALF  = 50;   // 100 ns period → 10 MHz SPI

  // =========================================================================
  // Signal declarations
  // =========================================================================
  reg  clk, resetn;
  reg  spi_ss, spi_clk, spi_mosi;
  wire spi_miso;

  // SROM DUT outputs (mirrors iosys_retrocade spi_rom_* signals in nes_tang20k.v)
  wire       spi_rom_loading;
  wire [7:0] spi_rom_do;
  wire       spi_rom_do_valid;

  // =========================================================================
  // spi_active / spi_byte_held handshake — verbatim from nes_tang20k.v
  // This is THE FIX being tested.
  // =========================================================================
  reg  spi_rom_loading_prev;
  wire spi_loading_started = spi_rom_loading & ~spi_rom_loading_prev;

  reg [7:0] spi_byte_held;
  reg       spi_byte_ready;

  // Stub RAM: always ready, never busy
  wire ram_busy = 1'b0;

  always @(posedge clk) begin
    spi_rom_loading_prev <= spi_rom_loading;
    if (!resetn || spi_loading_started) begin
      spi_byte_ready <= 1'b0;
    end else begin
      if (spi_rom_do_valid) begin
        spi_byte_held  <= spi_rom_do;
        spi_byte_ready <= 1'b1;
      end else if (spi_byte_ready && !ram_busy) begin
        spi_byte_ready <= 1'b0;
      end
    end
  end

  wire spi_loader_clk = spi_byte_ready && !ram_busy;
  wire spi_active     = spi_rom_loading || spi_byte_ready;   // THE FIX

  wire [7:0] loader_input = spi_active ? spi_byte_held : 8'h00;
  wire       loader_clk   = spi_active ? spi_loader_clk : 1'b0;
  wire       loader_reset = spi_loading_started;  // loader_conf[0]=0 in sim

  // =========================================================================
  // SROM DUT (SPI bus → SROM_FSM → rom_do / rom_do_valid)
  // =========================================================================
  srom_dut dut (
    .clk         (clk),
    .resetn      (resetn),
    .spi_io_ss   (spi_ss),
    .spi_io_clk  (spi_clk),
    .spi_io_din  (spi_mosi),
    .spi_io_dout (spi_miso),
    .rom_loading (spi_rom_loading),
    .rom_do      (spi_rom_do),
    .rom_do_valid(spi_rom_do_valid)
  );

  // =========================================================================
  // GameLoader — parses iNES header, writes PRG+CHR to stub RAM
  // =========================================================================
  wire [21:0] loader_addr;
  wire [7:0]  loader_write_data;
  wire        loader_write;
  wire        loader_refresh;
  wire [31:0] mapper_flags;
  wire        loader_done;
  wire        loader_fail;
  wire [2:0]  loader_state;
  wire [21:0] loader_bytes_left;

  GameLoader game_loader_inst (
    .clk              (clk),
    .reset            (loader_reset),
    .indata           (loader_input),
    .indata_clk       (loader_clk),
    .mem_addr         (loader_addr),
    .mem_data         (loader_write_data),
    .mem_write        (loader_write),
    .mem_refresh      (loader_refresh),
    .mapper_flags     (mapper_flags),
    .done             (loader_done),
    .error            (loader_fail),
    .loader_state     (loader_state),
    .loader_bytes_left(loader_bytes_left)
  );

  // =========================================================================
  // Stub RAM: count writes, record last address (never drives busy)
  // =========================================================================
  integer write_count;
  reg [21:0] last_write_addr;

  always @(posedge clk) begin
    if (!resetn) begin
      write_count     <= 0;
      last_write_addr <= 22'd0;
    end else if (loader_write) begin
      write_count     <= write_count + 1;
      last_write_addr <= loader_addr;
    end
  end

  // =========================================================================
  // Clock generator
  // =========================================================================
  initial clk = 0;
  always #FPGA_CLK_HALF clk = ~clk;

  // =========================================================================
  // SPI task: send one byte MSB-first, MODE 1 (CPOL=0, CPHA=1)
  //   MOSI set 1 ns AFTER falling edge to avoid setup-time race in mcu_spi.v
  // =========================================================================
  task spi_byte;
    input [7:0] data;
    integer bi;
    begin
      for (bi = 7; bi >= 0; bi = bi - 1) begin
        #1;
        spi_mosi = data[bi];
        #(SPI_CLK_HALF - 1);
        spi_clk = 1'b1;
        #SPI_CLK_HALF;
        spi_clk = 1'b0;
      end
    end
  endtask

  // =========================================================================
  // Loader state transition monitoring
  // =========================================================================
  reg [2:0] last_loader_state;
  always @(posedge clk) begin
    if (loader_state !== last_loader_state) begin
      last_loader_state <= loader_state;
    end
  end

  // =========================================================================
  // Main test sequence
  // =========================================================================
  reg [1023:0] rom_path;
  integer fp, byte_val, ri, wait_cyc;
  integer rom_size;

  initial begin
    last_loader_state = 3'bx;

    // ROM path: override with +rom=<path>, default = battlecity.nes in CWD
    if (!$value$plusargs("rom=%s", rom_path))
      rom_path = "battlecity.nes";

    resetn   = 0;
    spi_ss   = 1;
    spi_clk  = 0;
    spi_mosi = 0;

    // Hold reset
    repeat (10) @(posedge clk);
    resetn = 1;
    repeat (5)  @(posedge clk);

    // battlecity.nes: 16 header + 16384 PRG + 8192 CHR = 24592 bytes
    rom_size = 24592;

    $display("[%0t] Opening ROM: %s (%0d bytes)", $time, rom_path, rom_size);
    fp = $fopen(rom_path, "rb");
    if (fp == 0) begin
      $display("FATAL: cannot open ROM file: %s", rom_path);
      $display("  Run with: vvp tb_loader.vvp +rom=<path/to/battlecity.nes>");
      $finish;
    end

    // -----------------------------------------------------------------------
    // SPI transaction: [target=0x04, cmd=0x01, size_b3..b0, <rom_size bytes>]
    //
    // Protocol: single CS-low transaction (same as ESP32 FPGA-Companion)
    //   target 4 → mcu_stream_strobe → SROM_FSM
    // -----------------------------------------------------------------------
    spi_ss = 0;
    #SPI_CLK_HALF;

    spi_byte(8'h04);   // SPI target: ROM stream
    spi_byte(8'h01);   // command byte → SROM_IDLE enters SROM_SIZE

    // Size = 24592 = 0x00006010 (big-endian)
    spi_byte(8'h00);
    spi_byte(8'h00);
    spi_byte(8'h60);
    spi_byte(8'h10);

    // Stream all ROM bytes from file
    for (ri = 0; ri < rom_size; ri = ri + 1) begin
      byte_val = $fgetc(fp);
      if (byte_val < 0) begin
        $display("FATAL: EOF at byte %0d (expected %0d)", ri, rom_size);
        $fclose(fp);
        $finish;
      end
      spi_byte(byte_val[7:0]);

      // Print progress every 4096 bytes to show simulation is running
      if ((ri % 4096) == 0)
        $display("[%0t] SPI progress: %0d / %0d bytes", $time, ri, rom_size);
    end

    $fclose(fp);
    // Hold SS low for one full SPI clock after the last bit to avoid the
    // posedge-SS / negedge-CLK same-timestep race in mcu_spi.v.
    // (tb_srom.v uses the same guard: #(SPI_CLK_HALF * 2) before spi_ss=1.)
    #(SPI_CLK_HALF * 2);
    spi_ss = 1;
    $display("[%0t] SPI stream complete: %0d bytes sent", $time, rom_size);

    // -----------------------------------------------------------------------
    // Wait for GameLoader to drain spi_byte_ready and assert loader_done.
    // With the spi_active fix, this should happen within a few clock cycles
    // after the last SPI byte is clocked in.
    // Without the fix, loader_done will NEVER assert (bytes_left stays at 1).
    // -----------------------------------------------------------------------
    wait_cyc = 0;
    while (!loader_done && wait_cyc < 1000) begin
      @(posedge clk);
      wait_cyc = wait_cyc + 1;
    end

    $display("========================================");
    if (loader_done) begin
      $display("RESULT: PASS");
      $display("  loader_done    = 1");
      $display("  write_count    = %0d  (expected 24576)", write_count);
      $display("  mapper_flags   = 0x%08h", mapper_flags);
      $display("  last_wr_addr   = 0x%06h", last_write_addr);
      $display("  waited_cycles  = %0d after SPI end", wait_cyc);
      if (write_count == 24576)
        $display("  byte count     = EXACT MATCH");
      else
        $display("  WARN: byte count mismatch (expected 24576, got %0d)", write_count);
    end else begin
      $display("RESULT: FAIL - loader_done did NOT assert within 1000 cycles");
      $display("  loader_state   = %0d", loader_state);
      $display("  bytes_left     = %0d", loader_bytes_left);
      $display("  spi_byte_ready = %b", spi_byte_ready);
      $display("  spi_active     = %b", spi_active);
      $display("  write_count    = %0d (expected 24576)", write_count);
      $display("");
      $display("  If bytes_left=1 and spi_byte_ready=0, the last byte was lost.");
      $display("  This means the spi_active fix is not working.");
    end
    $display("========================================");

    $finish;
  end

endmodule
