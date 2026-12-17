// tb_srom.v - Testbench for SROM FSM in iosys_retrocade.v
//
// Simulates an ESP32 sending a battlecity.nes ROM via SPI target 4.
// Protocol: [0x04, 0x01, 0x00, 0x00, 0x00, 0x10, <16 iNES header bytes>]
//   - 0x04         = SPI target (ROM stream)
//   - 0x01         = command byte (triggers SROM_IDLE -> SROM_SIZE)
//   - 0x00000010   = size = 16 bytes (big-endian)
//   - 16 bytes     = first 16 bytes of battlecity.nes (iNES header)
//
// SPI MODE 1: CPOL=0 (CLK idle=LOW), CPHA=1 (sample on FALLING edge)
//   -> testbench sets MOSI before rising CLK edge; FPGA samples on falling edge
//
// Compile with:
//   iverilog -g2012 -o tb_srom.vvp tb_srom.v srom_dut.v ../src/misc/mcu_spi.v
// Run with:
//   vvp tb_srom.vvp
// View VCD:
//   python ..\..\..\dev_wishbone_bus\libs\papilio_dev_tools\scripts\parse_vcd.py tb_srom.vcd
`timescale 1ns / 1ps

module tb_srom;

    // =========================================================================
    // Timing parameters
    // =========================================================================
    parameter FPGA_CLK_HALF = 23;   // 46 ns period -> ~21.7 MHz (target: 21.6 MHz)
    parameter SPI_CLK_HALF  = 50;   // 100 ns period -> 10 MHz SPI

    // =========================================================================
    // Signal declarations
    // =========================================================================
    reg        clk;
    reg        resetn;
    reg        spi_ss;    // active-low chip select
    reg        spi_clk;   // SPI clock (CPOL=0: idle = LOW)
    reg        spi_mosi;  // MOSI (MCU -> FPGA)
    wire       spi_miso;  // MISO (not checked)

    wire       rom_loading;
    wire [7:0] rom_do;
    wire       rom_do_valid;

    // =========================================================================
    // DUT instantiation
    // =========================================================================
    srom_dut dut (
        .clk        (clk),
        .resetn     (resetn),
        .spi_io_ss  (spi_ss),
        .spi_io_clk (spi_clk),
        .spi_io_din (spi_mosi),
        .spi_io_dout(spi_miso),
        .rom_loading(rom_loading),
        .rom_do     (rom_do),
        .rom_do_valid(rom_do_valid)
    );

    // =========================================================================
    // FPGA clock generation: ~21.6 MHz
    // =========================================================================
    initial clk = 0;
    always #FPGA_CLK_HALF clk = ~clk;

    // =========================================================================
    // SPI task: send one byte MSB first (MODE 1)
    //   MOSI is set 1ns AFTER CLK falls (guard delay) so the negedge sampler
    //   in mcu_spi.v sees the correct bit before MOSI changes to the next bit.
    //   Without this guard, CLK falling and MOSI changing happen at the same
    //   simulation time step, causing a race condition.
    // =========================================================================
    task spi_byte;
        input [7:0] data;
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                #1;                      // 1ns guard: allow negedge handler to sample before MOSI changes
                spi_mosi = data[i];      // set MOSI for this bit
                #(SPI_CLK_HALF - 1);     // wait for rest of CLK-low period
                spi_clk  = 1'b1;         // rising edge
                #SPI_CLK_HALF;
                spi_clk  = 1'b0;         // falling edge - FPGA samples here
            end
        end
    endtask

    // =========================================================================
    // Monitoring
    // =========================================================================
    integer valid_count;
    integer errors;
    reg prev_rom_loading;

    // Expected ROM bytes (first 16 bytes of battlecity.nes iNES header)
    reg [7:0] expected_bytes [0:15];

    initial begin
        expected_bytes[0]  = 8'h4E;  // 'N'
        expected_bytes[1]  = 8'h45;  // 'E'
        expected_bytes[2]  = 8'h53;  // 'S'
        expected_bytes[3]  = 8'h1A;  // iNES magic
        expected_bytes[4]  = 8'h01;  // PRG ROM pages = 1 (16KB)
        expected_bytes[5]  = 8'h01;  // CHR ROM pages = 1 (8KB)
        expected_bytes[6]  = 8'h00;  // flags6
        expected_bytes[7]  = 8'h08;  // flags7
        expected_bytes[8]  = 8'h00;  // flags8
        expected_bytes[9]  = 8'h00;  // flags9
        expected_bytes[10] = 8'h00;  // flags10
        expected_bytes[11] = 8'h00;  // flags11
        expected_bytes[12] = 8'h00;  // flags12
        expected_bytes[13] = 8'h00;  // flags13
        expected_bytes[14] = 8'h00;  // flags14
        expected_bytes[15] = 8'h00;  // flags15
        valid_count = 0;
        errors      = 0;
        prev_rom_loading = 0;
    end

    // Track rom_loading transitions
    always @(posedge clk) begin
        if (rom_loading !== prev_rom_loading) begin
            $display("T=%0t  rom_loading changed to %b  (srom_state=%0d  srom_size=0x%08X  srom_bytes_sent=%0d)",
                     $time, rom_loading,
                     dut.srom_state, dut.srom_size, dut.srom_bytes_sent);
            prev_rom_loading = rom_loading;
        end
    end

    // Track mcu_stream_strobe pulses
    always @(posedge clk) begin
        if (dut.mcu_spi_inst.mcu_stream_strobe) begin
            $display("T=%0t  mcu_stream_strobe: byte=0x%02X  srom_state=%0d  spi_in_cnt=%0d",
                     $time,
                     dut.mcu_spi_inst.spi_in_data,
                     dut.srom_state,
                     dut.mcu_spi_inst.spi_in_cnt);
        end
    end

    // Debug: monitor SPI clock edges and spi_cnt/spi_data_in_ready
    always @(negedge spi_clk) begin
        $display("T=%0t  [negedge spi_clk] spi_cnt=%0d  spi_data_in_ready=%b  spi_mosi=%b  spi_ss=%b",
                 $time,
                 dut.mcu_spi_inst.spi_cnt,
                 dut.mcu_spi_inst.spi_data_in_ready,
                 spi_mosi, spi_ss);
    end

    // Debug: monitor spi_data_in_ready toggles and CDC propagation
    always @(dut.mcu_spi_inst.spi_data_in_ready) begin
        $display("T=%0t  [toggle] spi_data_in_ready=%b  spi_data_in=0x%02X  spi_in_cnt(posedge)=%0d",
                 $time,
                 dut.mcu_spi_inst.spi_data_in_ready,
                 dut.mcu_spi_inst.spi_data_in,
                 dut.mcu_spi_inst.spi_in_cnt);
    end

    // Track rom_do_valid pulses and verify byte values
    always @(posedge clk) begin
        if (rom_do_valid) begin
            if (valid_count < 16) begin
                if (rom_do !== expected_bytes[valid_count]) begin
                    $display("T=%0t  [FAIL] byte[%0d]: got 0x%02X, expected 0x%02X",
                             $time, valid_count, rom_do, expected_bytes[valid_count]);
                    errors = errors + 1;
                end else begin
                    $display("T=%0t  [OK]   byte[%0d] = 0x%02X", $time, valid_count, rom_do);
                end
            end else begin
                $display("T=%0t  [FAIL] extra byte[%0d] = 0x%02X (expected only 16)",
                         $time, valid_count, rom_do);
                errors = errors + 1;
            end
            valid_count = valid_count + 1;
        end
    end

    // =========================================================================
    // Main test sequence
    // =========================================================================
    initial begin
        $dumpfile("tb_srom.vcd");
        $dumpvars(0, tb_srom);

        // Initialize signals
        resetn   = 1'b0;
        spi_ss   = 1'b1;    // CS deasserted (idle)
        spi_clk  = 1'b0;    // CLK idle = LOW (CPOL=0)
        spi_mosi = 1'b0;

        // Reset for 10 FPGA clock cycles
        repeat (10) @(posedge clk);
        resetn = 1'b1;
        repeat (5) @(posedge clk);

        $display("==============================================");
        $display("SROM FSM Simulation - battlecity.nes (16 bytes)");
        $display("Protocol: [0x04, 0x01, 0x00, 0x00, 0x00, 0x10, <16 ROM bytes>]");
        $display("SPI: 10 MHz, FPGA: ~21.6 MHz, MODE 1");
        $display("==============================================");

        // Assert CS (begin SPI transaction)
        spi_ss = 1'b0;
        #10;  // brief setup after CS assert

        // --- Byte 0: Target byte = 0x04 (ROM stream target) ---
        $display("T=%0t  [TX] Target byte: 0x04", $time);
        spi_byte(8'h04);

        // --- Byte 1: Command byte = 0x01 -> triggers SROM_IDLE -> SROM_SIZE ---
        $display("T=%0t  [TX] Command byte: 0x01", $time);
        spi_byte(8'h01);

        // --- Bytes 2-5: ROM size = 0x00000010 (16 bytes, big-endian) ---
        $display("T=%0t  [TX] Size bytes: 0x00 0x00 0x00 0x10 (= 16)", $time);
        spi_byte(8'h00);  // size_b3 (MSB)
        spi_byte(8'h00);  // size_b2
        spi_byte(8'h00);  // size_b1
        spi_byte(8'h10);  // size_b0 (LSB) = 16

        // --- Bytes 6-21: iNES header (first 16 bytes of battlecity.nes) ---
        $display("T=%0t  [TX] ROM data: 16 iNES header bytes", $time);
        spi_byte(8'h4E);  // 'N'
        spi_byte(8'h45);  // 'E'
        spi_byte(8'h53);  // 'S'
        spi_byte(8'h1A);  // iNES magic
        spi_byte(8'h01);  // PRG ROM pages
        spi_byte(8'h01);  // CHR ROM pages
        spi_byte(8'h00);  // flags6
        spi_byte(8'h08);  // flags7
        spi_byte(8'h00);  // flags8-15
        spi_byte(8'h00);
        spi_byte(8'h00);
        spi_byte(8'h00);
        spi_byte(8'h00);
        spi_byte(8'h00);
        spi_byte(8'h00);
        spi_byte(8'h00);

        // Wait for CDC synchronizer to propagate the final byte (~3 FPGA clocks)
        #500;

        // Deassert CS (end SPI transaction)
        spi_ss = 1'b1;
        $display("T=%0t  [TX] CS deasserted (end of transaction)", $time);

        // Wait for FSM to finish processing
        repeat (20) @(posedge clk);

        // =====================================================================
        // Results
        // =====================================================================
        $display("==============================================");
        $display("RESULTS:");
        $display("  rom_do_valid pulses:  %0d  (expected 16)", valid_count);
        $display("  Final rom_loading:    %b   (expected 0)", rom_loading);
        $display("  Final srom_state:     %0d  (expected 0 = SROM_IDLE)", dut.srom_state);
        $display("  Final srom_size:      0x%08X  (expected 0x00000010)", dut.srom_size);
        $display("  Final srom_bytes_sent:%0d  (expected 16)", dut.srom_bytes_sent);
        $display("  Byte errors:          %0d", errors);
        if (valid_count == 16 && errors == 0 && rom_loading == 0)
            $display("PASS: SROM FSM completed successfully");
        else
            $display("FAIL: check log above for details");
        $display("==============================================");

        repeat (20) @(posedge clk);
        $finish;
    end

    // =========================================================================
    // Timeout watchdog: fail if simulation exceeds 300 us
    // =========================================================================
    initial begin
        #300000;
        $display("TIMEOUT: simulation exceeded 300 us — aborting");
        $finish;
    end

endmodule
