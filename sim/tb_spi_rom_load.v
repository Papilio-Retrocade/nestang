`timescale 1ns/1ps
// ============================================================================
// tb_spi_rom_load.v
// Tests the SPI target-4 ROM streaming path:
//   ESP32 SPI master → mcu_spi.v → SROM FSM → byte-hold gate → loader
//
// Three test scenarios:
//   TEST_A: no ram_busy   (baseline, must pass)
//   TEST_B: ram_busy = 4  (realistic SDRAM ~4 cycles per write)
//   TEST_C: ram_busy = 20 (long busy — reveals byte overwrite bug if present)
//
// SPI: MODE1 (CPOL=0, CPHA=1), 10 MHz.  FPGA clock: ~21.7 MHz.
// A byte arrives every 17 FPGA clocks.
// ============================================================================

module tb_spi_rom_load;

// ---- clock / reset ---------------------------------------------------------
parameter CLK_HALF   = 23;   // ~21.7 MHz  (46 ns period)
parameter SPI_HALF   = 50;   // 10 MHz SPI (100 ns period)

reg clk = 0;  always #CLK_HALF clk = ~clk;

reg resetn = 0;
initial begin #300; @(posedge clk); resetn = 1; end

// ---- SPI bus (testbench = ESP32 master) ------------------------------------
reg spi_ss   = 1;   // active-low chip-select
reg spi_clk  = 0;   // idle LOW for MODE1
reg spi_mosi = 0;
wire spi_miso;

// ---- mcu_spi instantiation -------------------------------------------------
wire       mcu_stream_strobe;
wire [7:0] mcu_dout;

mcu_spi u_mcu_spi (
    .clk              (clk),
    .reset            (~resetn),
    .spi_io_ss        (spi_ss),
    .spi_io_clk       (spi_clk),
    .spi_io_din       (spi_mosi),
    .spi_io_dout      (spi_miso),
    .mcu_sys_strobe   (),
    .mcu_hid_strobe   (),
    .mcu_osd_strobe   (),
    .mcu_sdc_strobe   (),
    .mcu_stream_strobe(mcu_stream_strobe),
    .mcu_start        (),
    .mcu_sys_din      (8'h00),
    .mcu_hid_din      (8'h00),
    .mcu_osd_din      (8'h00),
    .mcu_sdc_din      (8'h00),
    .mcu_stream_din   (8'h00),
    .mcu_dout         (mcu_dout)
);

// ---- SROM FSM (inlined from iosys_retrocade.v) -----------------------------
localparam SROM_IDLE    = 2'd0;
localparam SROM_SIZE    = 2'd1;
localparam SROM_LOADING = 2'd2;

reg [1:0]  srom_state       = SROM_IDLE;
reg [31:0] srom_size        = 0;
reg [31:0] srom_bytes_sent  = 0;
reg [1:0]  srom_size_cnt    = 0;

reg        rom_loading   = 0;
reg [7:0]  rom_do        = 0;
reg        rom_do_valid  = 0;

// mcu_stream_strobe byte counter for diagnostics
integer spi_byte_count = 0;

always @(posedge clk) begin
    if (~resetn) begin
        srom_state      <= SROM_IDLE;
        srom_size       <= 0;
        srom_bytes_sent <= 0;
        srom_size_cnt   <= 0;
        rom_loading     <= 0;
        rom_do          <= 0;
        rom_do_valid    <= 0;
    end else begin
        rom_do_valid <= 1'b0;   // default: cleared every cycle

        case (srom_state)
        SROM_IDLE: begin
            if (mcu_stream_strobe) begin
                spi_byte_count  <= spi_byte_count + 1;
                srom_size       <= 0;
                srom_size_cnt   <= 0;
                srom_bytes_sent <= 0;
                rom_loading     <= 1'b1;   // early reset trigger
                srom_state      <= SROM_SIZE;
                $display("T=%0t: SROM_IDLE -> SROM_SIZE (cmd byte 0x%02x received)", $time, mcu_dout);
            end
        end

        SROM_SIZE: begin
            if (mcu_stream_strobe) begin
                spi_byte_count <= spi_byte_count + 1;
                srom_size      <= {srom_size[23:0], mcu_dout};
                srom_size_cnt  <= srom_size_cnt + 1;
                if (srom_size_cnt == 2'd3) begin
                    srom_state <= SROM_LOADING;
                    $display("T=%0t: SROM_SIZE -> SROM_LOADING (size = %0d bytes)",
                             $time, {srom_size[23:0], mcu_dout});
                end
            end
        end

        SROM_LOADING: begin
            rom_loading <= 1'b1;
            if (mcu_stream_strobe) begin
                spi_byte_count  <= spi_byte_count + 1;
                rom_do          <= mcu_dout;
                rom_do_valid    <= 1'b1;
                srom_bytes_sent <= srom_bytes_sent + 1;
                if (srom_bytes_sent + 1 >= srom_size) begin
                    rom_loading <= 1'b0;
                    srom_state  <= SROM_IDLE;
                    $display("T=%0t: SROM_LOADING done (%0d bytes streamed)", $time, srom_bytes_sent+1);
                end
            end
        end

        default: srom_state <= SROM_IDLE;
        endcase
    end
end

// ---- loading_started (rising-edge detect on rom_loading) -------------------
reg  rom_loading_prev = 0;
always @(posedge clk) rom_loading_prev <= rom_loading;
wire loading_started = rom_loading && !rom_loading_prev;

// ---- byte-hold gate (inlined from nes_tang20k.v) ---------------------------
//  Holds one byte between the SROM FSM and the loader, gated by !ram_busy.
reg [7:0] byte_held  = 0;
reg       byte_ready = 0;
wire      loader_clk;

// ram_busy model: configurable busy cycles per write
reg [4:0]  busy_cnt     = 0;
reg [4:0]  busy_setting = 0;   // set by test task
wire       ram_busy     = (busy_cnt != 0);

wire loader_write_wire;   // from byte consumption (used to trigger ram_busy)

always @(posedge clk) begin
    if (~resetn || loading_started) begin
        byte_ready <= 1'b0;
    end else begin
        if (rom_do_valid) begin
            byte_held  <= rom_do;
            byte_ready <= 1'b1;
        end else if (byte_ready && !ram_busy) begin
            byte_ready <= 1'b0;
        end
    end
end

assign loader_clk = byte_ready && !ram_busy;

// ram_busy fires for busy_setting cycles after each loader_clk
always @(posedge clk) begin
    if (~resetn)
        busy_cnt <= 0;
    else if (loader_clk && busy_setting != 0)
        busy_cnt <= busy_setting;
    else if (busy_cnt != 0)
        busy_cnt <= busy_cnt - 1;
end

// ---- test tracking ----------------------------------------------------------
integer  bytes_received    = 0;
integer  overwrite_count   = 0;
integer  bytes_received_val[0:255];  // store received byte values

always @(posedge clk) begin
    // Detect real overwrite: new byte arrives while old byte stuck (ram_busy)
    if (rom_do_valid && byte_ready && ram_busy) begin
        overwrite_count <= overwrite_count + 1;
        $display("T=%0t: *** OVERWRITE: byte_ready=1, ram_busy=1 when byte 0x%02x arrives (dropping 0x%02x)",
                 $time, rom_do, byte_held);
    end

    if (loader_clk) begin
        bytes_received_val[bytes_received] <= byte_held;
        bytes_received <= bytes_received + 1;
    end
end

// ---- SPI send task (MODE1: MOSI valid at falling CLK edge) -----------------
// MODE1 (CPOL=0, CPHA=1): MOSI changes on (or after) rising edge and is
// sampled by the slave on the FALLING edge.  We set MOSI at the rising edge
// so that it is stable for the full CLK-high half-period and is definitely
// captured correctly at the falling edge.  The next MOSI change only happens
// at the NEXT rising edge — no race with the negedge always block.
integer bytes_sent = 0;

task spi_send_byte;
    input [7:0] b;
    integer j;
    begin
        for (j = 7; j >= 0; j = j - 1) begin
            spi_clk  = 1;      // rising edge
            spi_mosi = b[j];   // MOSI stable for whole CLK-high period
            #SPI_HALF;
            spi_clk  = 0;      // falling edge — FPGA samples spi_mosi = b[j]
            #SPI_HALF;         // CLK-low idle before next rising edge
        end
        bytes_sent = bytes_sent + 1;
    end
endtask

// ---- Run one complete test transaction -------------------------------------
// Sends: target(0x04), cmd(0x01), size[3:0], then N data bytes.
// Inter-byte gap models the CPU scheduling overhead between spi_device_polling_transmit() calls.
parameter TEST_BYTES     = 32;
parameter INTERBYTE_GAP  = 100; // ns gap between bytes (reflects CPU overhead)

reg [7:0] test_data   [0:255];
reg [7:0] expect_data [0:255];
integer   i, n_data_bytes;

task run_transaction;
    input integer n;         // number of data bytes to send
    input [31:0] size_val;   // size field (may differ from n for boundary tests)
    integer k;
    begin
        n_data_bytes = n;

        // Reset counters
        bytes_sent     = 0;
        bytes_received = 0;
        overwrite_count = 0;

        // Begin SPI transaction (CS low)
        spi_ss = 0;
        #INTERBYTE_GAP;

        // Target byte (0x04 = stream target)
        spi_send_byte(8'h04);
        #INTERBYTE_GAP;

        // Command byte (0x01)
        spi_send_byte(8'h01);
        #INTERBYTE_GAP;

        // Size: 4 bytes big-endian
        spi_send_byte((size_val >> 24) & 8'hFF);
        #INTERBYTE_GAP;
        spi_send_byte((size_val >> 16) & 8'hFF);
        #INTERBYTE_GAP;
        spi_send_byte((size_val >>  8) & 8'hFF);
        #INTERBYTE_GAP;
        spi_send_byte(size_val & 8'hFF);
        #INTERBYTE_GAP;

        // Data bytes
        for (k = 0; k < n; k = k + 1) begin
            spi_send_byte(test_data[k]);
            #INTERBYTE_GAP;
        end

        // End SPI transaction (CS high)
        spi_ss = 1;

        // Wait for all bytes to drain through byte-hold gate
        // (worst case: last byte waits for ram_busy to clear)
        repeat (busy_setting + 20) @(posedge clk);
    end
endtask

// ---- check results ----------------------------------------------------------
task check_results;
    input integer expected_bytes;
    input [255*8-1:0] test_name;
    integer k, pass;
    begin
        pass = 1;
        if (bytes_received !== expected_bytes) begin
            $display("[%s] FAIL: expected %0d bytes at loader, got %0d",
                     test_name, expected_bytes, bytes_received);
            pass = 0;
        end
        for (k = 0; k < expected_bytes && k < bytes_received; k = k + 1) begin
            if (bytes_received_val[k] !== expect_data[k]) begin
                $display("[%s] FAIL: byte[%0d] expected=0x%02x got=0x%02x",
                         test_name, k, expect_data[k], bytes_received_val[k]);
                pass = 0;
            end
        end
        if (overwrite_count > 0) begin
            $display("[%s] FAIL: %0d byte overwrite(s) detected", test_name, overwrite_count);
            pass = 0;
        end
        if (pass)
            $display("[%s] PASS (%0d bytes correct, 0 overwrites)", test_name, bytes_received);
    end
endtask

// ---- main -------------------------------------------------------------------
initial begin
    $dumpfile("tb_spi_rom_load.vcd");
    $dumpvars(0, tb_spi_rom_load);

    // Build test data: known pattern
    for (i = 0; i < 256; i = i + 1)
        test_data[i]   = 8'hA0 ^ (i & 8'hFF);

    // Expected at loader output = same bytes (no reordering should occur)
    for (i = 0; i < 256; i = i + 1)
        expect_data[i] = test_data[i];

    wait (resetn == 1);
    repeat(5) @(posedge clk);

    $display("=================================================================");
    $display("SPI ROM LOAD SIMULATION");
    $display("SPI: 10 MHz, FPGA: ~21.7 MHz, SPI byte period: ~17 FPGA clocks");
    $display("=================================================================");

    // -----------------------------------------------------------------------
    // TEST A: no ram_busy (baseline — must always pass)
    // -----------------------------------------------------------------------
    $display("");
    $display("--- TEST A: ram_busy = 0 (baseline) ---");
    busy_setting = 0;
    run_transaction(TEST_BYTES, TEST_BYTES);
    check_results(TEST_BYTES, "TEST_A");

    // wait for FSM to return to idle
    repeat(20) @(posedge clk);

    // -----------------------------------------------------------------------
    // TEST B: ram_busy = 4 cycles (realistic SDRAM, per memory_controller.v)
    // At 10 MHz SPI: bytes arrive every ~17 FPGA clocks.
    // ram_busy = 4 << 17, so NO overlap expected.
    // -----------------------------------------------------------------------
    $display("");
    $display("--- TEST B: ram_busy = 4 cycles (realistic SDRAM) ---");
    busy_setting = 4;
    run_transaction(TEST_BYTES, TEST_BYTES);
    check_results(TEST_BYTES, "TEST_B");

    repeat(20) @(posedge clk);

    // -----------------------------------------------------------------------
    // TEST C: ram_busy = 20 cycles (> SPI byte period of 17 clocks).
    // This is the failure scenario: the byte-hold latch CANNOT drain before
    // the next byte arrives, causing an overwrite and byte loss.
    // -----------------------------------------------------------------------
    $display("");
    $display("--- TEST C: ram_busy = 20 cycles (> SPI byte period 17 clocks) ---");
    $display("    Expected: BYTE LOSS due to spi_byte_held overwrite");
    busy_setting = 20;
    run_transaction(TEST_BYTES, TEST_BYTES);
    if (bytes_received < TEST_BYTES || overwrite_count > 0) begin
        $display("[TEST_C] CONFIRMED BUG: %0d/%0d bytes reached loader, %0d overwrites",
                 bytes_received, TEST_BYTES, overwrite_count);
        $display("[TEST_C]   Root cause: spi_byte_held overwritten before !ram_busy clears byte_ready");
        $display("[TEST_C]   Fix needed: flow-control or FIFO between SROM FSM and GameLoader");
    end else begin
        $display("[TEST_C] PASS (no byte loss even with 20-cycle ram_busy)");
    end

    repeat(20) @(posedge clk);

    // -----------------------------------------------------------------------
    // TEST D: ram_busy = 15 cycles (just under SPI byte period).
    // Borderline case: should just barely pass.
    // -----------------------------------------------------------------------
    $display("");
    $display("--- TEST D: ram_busy = 15 cycles (just under 17-clock SPI byte period) ---");
    busy_setting = 15;
    run_transaction(TEST_BYTES, TEST_BYTES);
    check_results(TEST_BYTES, "TEST_D");

    repeat(20) @(posedge clk);

    // -----------------------------------------------------------------------
    // TEST E: ram_busy = 17 cycles (equal to SPI byte period - edge case).
    // -----------------------------------------------------------------------
    $display("");
    $display("--- TEST E: ram_busy = 17 cycles (equals SPI byte period) ---");
    busy_setting = 17;
    run_transaction(TEST_BYTES, TEST_BYTES);
    if (bytes_received < TEST_BYTES || overwrite_count > 0)
        $display("[TEST_E] FAIL: %0d/%0d bytes, %0d overwrites", bytes_received, TEST_BYTES, overwrite_count);
    else
        $display("[TEST_E] PASS");

    repeat(20) @(posedge clk);

    // -----------------------------------------------------------------------
    // Summary
    // -----------------------------------------------------------------------
    $display("");
    $display("=================================================================");
    $display("SIMULATION COMPLETE");
    $display("=================================================================");
    $finish;
end

// Watchdog: abort if simulation runs too long
initial begin
    #10_000_000;
    $display("WATCHDOG: simulation timeout");
    $finish;
end

endmodule
