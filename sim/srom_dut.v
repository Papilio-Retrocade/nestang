// srom_dut.v - Minimal DUT for SROM FSM simulation
//
// Wraps mcu_spi.v + the SROM_FSM extracted verbatim from iosys_retrocade.v.
// The LD_FSM is omitted since NES never triggers it (sdc.c skips sdc_image_inserted).
//
// Compile alongside ../src/misc/mcu_spi.v using -g2012 (SystemVerilog local vars).
`timescale 1ns / 1ps

module srom_dut (
    input            clk,        // 21.6 MHz FPGA clock
    input            resetn,

    // SPI bus (MODE 1: CPOL=0, CPHA=1 — sample on falling CLK edge)
    input            spi_io_ss,   // active-low chip select
    input            spi_io_clk,
    input            spi_io_din,  // MOSI (MCU -> FPGA)
    output           spi_io_dout, // MISO (not checked in this test)

    // ROM loader outputs
    output reg       rom_loading,
    output reg [7:0] rom_do,
    output reg       rom_do_valid
);

    wire mcu_stream_strobe;
    wire [7:0] mcu_dout;
    wire reset = ~resetn;

    // =========================================================================
    // mcu_spi: byte-level SPI protocol routing
    // =========================================================================
    mcu_spi mcu_spi_inst (
        .clk              (clk),
        .reset            (reset),
        .spi_io_ss        (spi_io_ss),
        .spi_io_clk       (spi_io_clk),
        .spi_io_din       (spi_io_din),
        .spi_io_dout      (spi_io_dout),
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

    // =========================================================================
    // ROM Stream FSM (SPI target 4) — verbatim from iosys_retrocade.v
    //
    // Protocol (single CS-low SPI transaction from ESP32):
    //   [target=4, 0x01, size_b3, size_b2, size_b1, size_b0, byte0, byte1, ...]
    // FPGA state:
    //   SROM_IDLE     : wait for first byte on target 4 (command byte, value ignored)
    //   SROM_SIZE     : accumulate 4 size bytes (big-endian uint32)
    //   SROM_LOADING  : emit rom_do/rom_do_valid for each byte; count to size
    // =========================================================================
    reg [1:0]  srom_state;
    localparam SROM_IDLE    = 2'd0;
    localparam SROM_SIZE    = 2'd1;
    localparam SROM_LOADING = 2'd2;

    reg [31:0] srom_size;
    reg [31:0] srom_bytes_sent;
    reg [1:0]  srom_size_cnt;

    always @(posedge clk) begin
        if (~resetn) begin
            srom_state      <= SROM_IDLE;
            srom_size       <= 32'h0;
            srom_bytes_sent <= 32'h0;
            srom_size_cnt   <= 2'd0;
            rom_loading     <= 1'b0;
            rom_do          <= 8'h00;
            rom_do_valid    <= 1'b0;
        end else begin
            rom_do_valid <= 1'b0;   // default: deassert every cycle

            case (srom_state)
            SROM_IDLE: begin
                if (mcu_stream_strobe) begin
                    srom_size       <= 32'h0;
                    srom_size_cnt   <= 2'd0;
                    srom_bytes_sent <= 32'h0;
                    // Assert rom_loading early on the command byte so GameLoader
                    // is held in reset before any ROM data arrives.
                    rom_loading     <= 1'b1;
                    srom_state      <= SROM_SIZE;
                end
            end

            SROM_SIZE: begin
                if (mcu_stream_strobe) begin
                    srom_size     <= {srom_size[23:0], mcu_dout};  // shift in big-endian
                    srom_size_cnt <= srom_size_cnt + 2'd1;
                    if (srom_size_cnt == 2'd3) begin
                        // All 4 size bytes received — start streaming
                        srom_state <= SROM_LOADING;
                    end
                end
            end

            SROM_LOADING: begin
                rom_loading <= 1'b1;
                if (mcu_stream_strobe) begin
                    rom_do       <= mcu_dout;
                    rom_do_valid <= 1'b1;
                    srom_bytes_sent <= srom_bytes_sent + 32'h1;
                    if (srom_bytes_sent + 32'h1 >= srom_size) begin
                        rom_loading <= 1'b0;
                        srom_state  <= SROM_IDLE;
                    end
                end
            end

            default: srom_state <= SROM_IDLE;
            endcase
        end
    end

endmodule
