`timescale 1ns/1ps
// Minimal debug testbench: send 2 SPI bytes and trace mcu_spi internals.
// Pass/fail: does mcu_stream_strobe fire for the second byte?

module tb_spi_debug;
parameter CLK_HALF = 23;   // ~21.7 MHz
parameter SPI_HALF = 50;   // 10 MHz SPI

reg clk = 0; always #CLK_HALF clk = ~clk;
reg resetn = 0;
initial begin #300; resetn = 1; end

reg spi_ss = 1, spi_clk = 0, spi_mosi = 0;
wire spi_miso, mcu_stream_strobe;
wire [7:0] mcu_dout;

mcu_spi u_spi (
    .clk(clk), .reset(~resetn),
    .spi_io_ss(spi_ss), .spi_io_clk(spi_clk), .spi_io_din(spi_mosi),
    .spi_io_dout(spi_miso),
    .mcu_sys_strobe(), .mcu_hid_strobe(), .mcu_osd_strobe(), .mcu_sdc_strobe(),
    .mcu_stream_strobe(mcu_stream_strobe), .mcu_start(),
    .mcu_sys_din(8'h00), .mcu_hid_din(8'h00), .mcu_osd_din(8'h00),
    .mcu_sdc_din(8'h00), .mcu_stream_din(8'h00),
    .mcu_dout(mcu_dout)
);

// Trace internal signals (must match mcu_spi internals)
wire [3:0] dbg_spi_cnt     = u_spi.spi_cnt;
wire       dbg_din_ready   = u_spi.spi_data_in_ready;
wire [1:0] dbg_readyD      = u_spi.spi_data_in_readyD;
wire [3:0] dbg_in_cnt      = u_spi.spi_in_cnt;
wire [7:0] dbg_spi_data    = u_spi.spi_data_in;
wire [7:0] dbg_target      = u_spi.spi_target;

// Log every posedge clk (spammy but short simulation)
integer cycle = 0;
always @(posedge clk) begin
    cycle <= cycle + 1;
    if (cycle > 10 && cycle < 200)   // only log relevant cycles
        $display("CLK[%0d] T=%0t: ss=%b sclk=%b | cnt=%d din_rdy=%b readyD=%b in_cnt=%d target=%02x strobe=%b dout=%02x",
            cycle, $time, spi_ss, spi_clk, dbg_spi_cnt, dbg_din_ready,
            dbg_readyD, dbg_in_cnt, dbg_target, mcu_stream_strobe, mcu_dout);
end

// Send one byte (MSB first, MODE1: sample on falling edge)
// FIX: set MOSI on the rising edge so it is stable at the falling (sample) edge.
// Setting it before the rising edge causes a simulation race: both the negedge
// event and the next MOSI change land in the same delta cycle.
task send_bit;
    input b;
    begin
        spi_clk  = 1;   // rising edge
        spi_mosi = b;   // MOSI stable for entire CLK-high half-period
        #SPI_HALF;
        spi_clk  = 0;   // falling (FPGA samples b)
        #SPI_HALF;      // CLK stays low (idle / setup for next bit)
    end
endtask

task send_byte;
    input [7:0] val;
    integer i;
    begin
        for (i = 7; i >= 0; i = i-1)
            send_bit(val[i]);
    end
endtask

initial begin
    $dumpfile("tb_spi_debug.vcd");
    $dumpvars(0, tb_spi_debug);

    wait(resetn);
    repeat(15) @(posedge clk);

    $display("=== Sending target byte 0x04 ===");
    spi_ss = 0;
    #100;  // setup gap
    send_byte(8'h04);  // target = 4
    #200;

    $display("=== Sending command byte 0x01 ===");
    send_byte(8'h01);  // cmd
    #200;

    $display("=== Sending data byte 0xAB ===");
    send_byte(8'hAB);  // first data byte
    #500;

    spi_ss = 1;
    repeat(10) @(posedge clk);

    $display("=== FINAL STATE ===");
    $display("spi_in_cnt = %0d, spi_target = 0x%02x, mcu_dout = 0x%02x",
             dbg_in_cnt, dbg_target, mcu_dout);
    $display("mcu_stream_strobe = %b (should be 0 at end)", mcu_stream_strobe);

    if (dbg_target == 8'h04)
        $display("TARGET OK: 0x04 captured");
    else
        $display("TARGET FAIL: got 0x%02x, expected 0x04", dbg_target);

    $finish;
end

initial begin #50000; $display("WATCHDOG"); $finish; end

endmodule
