/*
    mcu_spi.v
 
    SPI version of MCU interface 
*/

module mcu_spi (
  input        clk,
  input        reset,

  // SPI interface to MCU
  input        spi_io_ss,
  input        spi_io_clk,
  input        spi_io_din,
  output reg   spi_io_dout,

  // byte interface to the various core components
  output reg      mcu_sys_strobe,    // byte strobe for system control target
  output reg      mcu_hid_strobe,    // byte strobe for HID target
  output reg      mcu_osd_strobe,    // byte strobe for OSD target
  output reg      mcu_sdc_strobe,    // byte strobe for SD card target
  output reg      mcu_stream_strobe, // byte strobe for ROM stream target (4)
  output       mcu_start,
  input  [7:0] mcu_sys_din,
  input  [7:0] mcu_hid_din,
  input  [7:0] mcu_osd_din,
  input  [7:0] mcu_sdc_din,
  input  [7:0] mcu_stream_din,
  output [7:0] mcu_dout
);
   
// SPI runs in MODE1 
// -> idle state of data is low
// -> data is setup on rising clock edge
// -> data is read on falling clock edge

// Synchronize SPI signals into system clock domain (2-FF synchronizer).
// This eliminates the secondary spi_io_clk clock domain and the
// PR1014 "generic routing" warning from Gowin P&R.
reg [1:0] spi_clk_q  = 2'b00;
reg [1:0] spi_din_q  = 2'b00;
reg [1:0] spi_ss_q   = 2'b11;   // initialize deasserted (SS active-high)

always @(posedge clk) begin
    spi_clk_q <= { spi_clk_q[0], spi_io_clk };
    spi_din_q <= { spi_din_q[0], spi_io_din  };
    spi_ss_q  <= { spi_ss_q[0],  spi_io_ss   };
end

// Edge/level signals in system clock domain
wire spi_clk_fall = spi_clk_q[1] & ~spi_clk_q[0]; // falling edge (was 1, now 0)
wire spi_clk_rise = ~spi_clk_q[1] & spi_clk_q[0]; // rising edge  (was 0, now 1)
wire spi_ss_s     = spi_ss_q[1];                    // synchronized SS level
wire spi_din_s    = spi_din_q[1];                   // MOSI sampled when CLK was HIGH

// bit/byte counter
reg [3:0] spi_cnt          = 4'd0;

reg [7:0] spi_data_in      = 8'h0;
reg [6:0] spi_sr_in        = 7'h0;
reg       spi_data_in_ready = 1'b0;

// Read data on falling edge of SPI clock (MODE1: data valid on falling edge).
// All in posedge clk domain — no secondary clock, no CDC required.
always @(posedge clk) begin
    if (spi_ss_s) begin
        spi_cnt <= 4'd0;
    end else if (spi_clk_fall) begin
        // lower 3 bits count bits, upper bits count bytes
        spi_cnt <= spi_cnt + 4'd1;

        // shift bit in (spi_din_s was captured when CLK was still HIGH)
        spi_sr_in <= { spi_sr_in[5:0], spi_din_s };

        // byte ready?
        if (spi_cnt[2:0] == 3'd7) begin
            // latch byte and toggle ready flag
            spi_data_in       <= { spi_sr_in, spi_din_s };
            spi_data_in_ready <= !spi_data_in_ready;
        end
    end
end
   
reg [7:0] spi_in_data;
reg [7:0] spi_target;
reg [3:0] spi_in_cnt;

// 2-stage pipeline on spi_data_in_ready.
// Both are now in the posedge clk domain; this just adds 2 cycles of latency
// before the byte strobe fires (well within a 10 MHz SPI byte period).
reg [1:0] spi_data_in_readyD = 2'b00;

assign mcu_start = spi_in_cnt == 2;  
assign mcu_dout = spi_in_data;

always @(posedge clk) begin
   spi_data_in_readyD <= { spi_data_in_readyD[0], spi_data_in_ready };

   mcu_sys_strobe    <= 1'b0;
   mcu_hid_strobe    <= 1'b0;
   mcu_osd_strobe    <= 1'b0;
   mcu_sdc_strobe    <= 1'b0;
   mcu_stream_strobe <= 1'b0;
   
   if(spi_ss_s)
      spi_in_cnt <= 4'd0;
   else begin
      // parse incoming bit whenever ready toggles
      // if(spi_data_in_readyD == 2'b01) begin
      if(spi_data_in_readyD[1] ^ spi_data_in_readyD[0]) begin
	 // incoming SPI byte is now in local clock domain

	 // first byte is target id. Else send external trigger
	 if(spi_in_cnt == 4'd0)
           spi_target <= spi_data_in;
	 else begin      
	    if(spi_target == 8'd0) mcu_sys_strobe    <= 1'b1;
	    if(spi_target == 8'd1) mcu_hid_strobe    <= 1'b1;
	    if(spi_target == 8'd2) mcu_osd_strobe    <= 1'b1;
	    if(spi_target == 8'd3) mcu_sdc_strobe    <= 1'b1;
	    if(spi_target == 8'd4) mcu_stream_strobe <= 1'b1;
   
            spi_in_data <= spi_data_in;
	 end
	 
	 if(spi_in_cnt != 4'd15)
           spi_in_cnt <= spi_in_cnt + 4'd1;
      end
   end
end

wire [7:0] in_byte =
	   (spi_target == 8'd0)?mcu_sys_din:
	   (spi_target == 8'd1)?mcu_hid_din:
	   (spi_target == 8'd2)?mcu_osd_din:
	   (spi_target == 8'd3)?mcu_sdc_din:
	   (spi_target == 8'd4)?mcu_stream_din:
	   8'h00;
   
// Setup MISO on rising edge of SPI clock (synchronous edge-detection).
// Note: at 10 MHz SPI / 21.6 MHz system clock the detected rise fires ~2 system
// clock cycles after the actual edge. MISO is used for OSD readback; for ROM
// loading (MOSI-only) this path is not critical.
always @(posedge clk) begin
    if (spi_ss_s) begin
       spi_io_dout <= 1'b0;
    end else if (spi_clk_rise) begin
       spi_io_dout <= in_byte[~spi_cnt[2:0]];
    end
end

endmodule // osd_u8g2
