//
// NEStang interface to the FPGA Companion (ESP32-S3 on the Papilio Retrocade)
//
// Based on snescore's src/mistle/companion.v (SNEStang, GPL-3.0). The SNES header
// handling is gone: a .nes file is read sector by sector and every byte goes to the
// NES game loader through a 512 byte buffer, so the loader can hold the stream off
// with dout_ready while the SDRAM write is still in flight (nothing is dropped).
//


module companion_nes #(
    parameter [7:0] CORE_ID = 8'h07   // Companion built-in menu: 7 = NES
) (
    input	  clk,
    input	  resetn,

    // sd card
    output	  sd_clk,
    inout	  sd_cmd,
    inout [3:0]	  sd_dat,

`ifdef VERILATOR
    // This interface is only exposed in simulation when there
    // is no spi bus and the sd card interface is driven directly
    input	  mcu_sdc_strobe,
    input	  mcu_data_start,
    input [7:0]	  mcu_data_out,	// from mcu
    output [7:0]  sdc_data_out,	// to mcu
    output	  sdc_int,
    input	  sdc_iack,
`else
    // FPGA Companion
    input	  mcu_din,
    output	  mcu_dout,
    input	  mcu_clk,
    input	  mcu_ss,
    output	  mcu_intn,
    input	  mcu_spare,

`ifdef MCU_ALT
    // Alternate Companion SPI interface
    // e.g. for the bl616 on the tang nano 20k
    input   mcu_alt_din,
    output  mcu_alt_dout,
    input   mcu_alt_clk,
    input   mcu_alt_ss,
    output  mcu_alt_intn,
`endif

     // OSD video overlay
    input	  osd_clk,
    output	  osd_enable,
    input [7:0]	  osd_x,
    input [7:0]	  osd_y,
    output [14:0] osd_color,

    input [1:0]	  buttons,

    output [11:0] joy1_btns,
    output [11:0] joy2_btns,

    output	  system_reset,
`endif

    // rom loader interface
    output [7:0]  dout,
    output reg	  dout_valid,   // one clk pulse per byte
    input	  dout_ready,   // the SDRAM write of the previous byte has been taken
    output reg	  loading
`ifdef RETROCADE_DEBUG
    , output [7:0] dbg   // bring-up status: {state, sd_done, sd_outen, sd_busy, sd_rd}
`endif
);

`ifndef VERILATOR
`ifdef LATTICE
// filter companion SPI clock
wire [15:0] mcu_clk_i_d = { mcu_clk_i_d[14:0], mcu_clk } /* synthesis syn_keep=1 */ /* synthesis syn_dont_touch=1 */;
wire        mcu_clk_i   = ( mcu_clk_i && mcu_clk_i_d != 16'h0000) ||
                          (!mcu_clk_i && mcu_clk_i_d == 16'hffff) /* synthesis syn_keep=1 */ /* synthesis syn_dont_touch=1 */;
`else
wire mcu_clk_i = mcu_clk;
`endif

// 0=xy/ab, 1=yx/ba
wire       system_buttons_order;

wire       mcu_data_strobe;
wire	   mcu_data_start;
wire [7:0] mcu_data_in;
wire [7:0] mcu_data_out;

wire       mcu_sys_strobe;        // mcu message byte valid for sysctrl
wire       mcu_hid_strobe;        // -"- hid
wire       mcu_osd_strobe;        // -"- osd

wire [7:0] sys_data_out;
wire [7:0] hid_data_out;
wire [7:0] osd_data_out = 8'h55;  // OSD actually has no data output

`ifndef VERILATOR
// these are driven externally in simulation
wire       mcu_sdc_strobe;        // -"- sdc
wire [7:0] sdc_data_out;
`endif

`ifdef MCU_ALT
// intn and dout are outputs driven by the FPGA to the MCU
// din, ss and clk are inputs coming from the MCU
// onboard connection to on-board BL616 only newer 3921 assemblies
assign mcu_alt_intn = mcu_intn;
assign mcu_alt_dout = mcu_dout;

// by default the alternate mcu is being used. Once there is
// a select from the main mcu, then the connection is
// being switched
reg mcu_active_main;
always @(posedge clk) begin
    if(!resetn)
        mcu_active_main = 1'b0;
    else begin
        // mcu_active_main is activated once the regulatar/external companion
        // drives ss low. This means that the external companion
        // is connected and the FPGA switches its inputs to the
        // main ones. Until then the inputs of the alternate companion are
        // being used.
        if(mcu_ss == 1'b0)
            mcu_active_main = 1'b1;
    end
end

// switch between internal SPI connected to the on-board bl616
// or to the external one possibly connected to a M0S Dock
wire mcu_active_din = mcu_active_main?mcu_din:mcu_alt_din;
wire mcu_active_ss = mcu_active_main?mcu_ss:mcu_alt_ss;
wire mcu_active_clk = mcu_active_main?mcu_clk:mcu_alt_clk;
`endif

mcu_spi mcu (
  .clk(clk),
  .reset(!resetn),

  // SPI interface to FPGA Companion
`ifdef MCU_ALT
  .spi_io_ss (mcu_active_ss),
  .spi_io_clk(mcu_active_clk),
  .spi_io_din(mcu_active_din),
`else
  .spi_io_ss (mcu_ss),
  .spi_io_clk(mcu_clk),
  .spi_io_din(mcu_din),
`endif
  .spi_io_dout(mcu_dout),

  // byte wide data in/out to the submodules
  .mcu_sys_strobe(mcu_sys_strobe),
  .mcu_hid_strobe(mcu_hid_strobe),
  .mcu_osd_strobe(mcu_osd_strobe),
  .mcu_sdc_strobe(mcu_sdc_strobe),
  .mcu_start(mcu_data_start),
  .mcu_dout(mcu_data_out),
  .mcu_sys_din(sys_data_out),
  .mcu_hid_din(hid_data_out),
  .mcu_osd_din(osd_data_out),
  .mcu_sdc_din(sdc_data_out)
);

wire [7:0] int_ack;
`ifndef VERILATOR
// these are provided externally in simulation
wire sdc_iack = int_ack[3];
wire sdc_int;
`endif

hid hid (
  .clk(clk),
  .reset(!resetn),

  .data_in_strobe(mcu_hid_strobe),
  .data_in_start(mcu_data_start),
  .data_in(mcu_data_out),
  .data_out(hid_data_out),

  .buttons_order(system_buttons_order),
  .joystick0(joy1_btns),
  .joystick1(joy2_btns)
);


// the osd can be opened via select+start
wire osd_combo = joy1_btns == 12'b0000_0000_1100;

sysctrl #(.CORE_ID(CORE_ID)) sysctrl (
        .clk(clk),
        .reset(!resetn),

         // interface to send and receive generic system control
        .data_in_strobe(mcu_sys_strobe),
        .data_in_start(mcu_data_start),
        .data_in(mcu_data_out),
        .data_out(sys_data_out),

        // values controlled by the OSD
        .system_reset(system_reset),
	.system_buttons_order(system_buttons_order),

        .int_out_n(mcu_intn),
        .int_in( { 4'b0000, sdc_int, 3'b000 }),
        .int_ack( int_ack ),

        .buttons( { buttons[1] || osd_combo, buttons[0] } ),
        .color()
);

osd_u8g2 osd_u8g2 (
        .clk(clk),
        .reset(!resetn),

        .data_in_strobe(mcu_osd_strobe),
        .data_in_start(mcu_data_start),
        .data_in(mcu_data_out),

        // OSD video overlay
        .osd_clk(osd_clk),
        .osd_enable(osd_enable),
        .osd_x(osd_x),
        .osd_y(osd_y),
        .osd_color(osd_color)
);

`endif

// -------------------------- rom loader --------------------------
// Reads the whole mounted file, 512 bytes at a time, into a sector buffer and
// hands the bytes to the NES game loader one at a time. A byte is only offered
// when dout_ready says the previous one has been stored.

localparam [2:0] S_IDLE = 3'd0, S_READ = 3'd1, S_SETUP = 3'd2, S_OFFER = 3'd3,
                 S_GAP = 3'd4, S_FIN = 3'd5;
reg [2:0] state;

wire [23:0] image_size;     // file size in bytes
wire image_mounted;

// IO requests to sd card
reg	   sd_rd;
reg [31:0] sd_sector;
wire	   sd_busy;
wire	   sd_done;

// data from sd card
wire sd_outen;
wire [8:0] sd_outaddr;
wire [7:0] sd_outdata;

// one sector, written by the SD card at its own speed, drained at the loader's speed
reg [7:0] sbuf [0:511];
always @(posedge clk) if (sd_outen) sbuf[sd_outaddr] <= sd_outdata;
reg [8:0] drain_addr;
reg [7:0] sbuf_q;
always @(posedge clk) sbuf_q <= sbuf[drain_addr];
assign dout = sbuf_q;

reg [23:0] bytes_left;      // bytes of the file not yet handed over
reg [8:0]  sector_left;     // bytes of this sector not yet handed over (1..512)
reg [1:0]  wait_cnt;

`ifdef RETROCADE_DEBUG
assign dbg = {2'b00, state[1:0], sd_done, sd_outen, sd_busy, sd_rd};
`endif

always @(posedge clk) begin
   dout_valid <= 1'b0;
   if(!resetn) begin
      state <= S_IDLE;
      sd_rd <= 1'b0;
      loading <= 1'b0;
   end else begin
      if(sd_busy)
	sd_rd <= 1'b0;

      case(state)
	S_IDLE: ;

	// wait for the sector from the SD card
	S_READ:
	  if(sd_done) begin
	     drain_addr <= 9'd0;
	     sector_left <= (bytes_left > 24'd512) ? 9'd511 : bytes_left[8:0] - 9'd1;   // count - 1
	     wait_cnt <= 2'd0;
	     state <= S_SETUP;
	  end

	// the buffer has a one clock read latency
	S_SETUP: begin
	   wait_cnt <= wait_cnt + 2'd1;
	   if(wait_cnt == 2'd2) state <= S_OFFER;
	end

	// offer the byte once the loader side is ready for it
	S_OFFER:
	  if(dout_ready) begin
	     dout_valid <= 1'b1;
	     bytes_left <= bytes_left - 24'd1;
	     wait_cnt <= 2'd0;
	     state <= S_GAP;
	  end

	// give the request time to show up in dout_ready, then step on
	S_GAP: begin
	   wait_cnt <= wait_cnt + 2'd1;
	   if(wait_cnt == 2'd2) begin
	      if(sector_left != 9'd0) begin
		 sector_left <= sector_left - 9'd1;
		 drain_addr <= drain_addr + 9'd1;
		 wait_cnt <= 2'd0;
		 state <= S_SETUP;
	      end else if(bytes_left != 24'd0) begin
		 sd_sector <= sd_sector + 32'd1;
		 sd_rd <= 1'b1;
		 state <= S_READ;
	      end else
		 state <= S_FIN;
	   end
	end

	// the last byte must be in the SDRAM before the NES is let go
	S_FIN:
	  if(dout_ready) begin
	     loading <= 1'b0;
	     state <= S_IDLE;
	  end

	default: state <= S_IDLE;
      endcase

      // A cartridge was selected. An eject is reported as a mount with size 0: ignore it.
      if(image_mounted && image_size != 24'd0) begin
	 bytes_left <= image_size;
	 sd_sector <= 32'd0;
	 sd_rd <= 1'b1;
	 loading <= 1'b1;
	 state <= S_READ;
      end
   end
end

sd_card #(
    .CLK_DIV(3'd0)                  // for 21 Mhz clock
`ifdef VERILATOR
    , .SIMULATE(1)
`endif
) sd_card (
    .rstn(resetn),                  // rstn active-low, 1:working, 0:reset
    .clk(clk),                      // clock

    // SD card signals
    .sdclk(sd_clk),
    .sdcmd(sd_cmd),
    .sddat(sd_dat),

    // mcu interface
    .data_strobe(mcu_sdc_strobe),
    .data_start(mcu_data_start),
    .data_out(sdc_data_out),
    .data_in(mcu_data_out),

    .irq(sdc_int),
    .iack(sdc_iack),

    .image_mounted(image_mounted),
    .image_size(image_size),           // length of image file

    // user read sector command interface (sync with clk32)
    .rstart(sd_rd),
    .wstart(1'b0),
    .rsector(sd_sector),
    .rbusy(sd_busy),
    .rdone(sd_done),

    // sector data output interface (sync with clk32)
    .inbyte(),
    .outen(sd_outen),       // when outen=1, a byte of sector content is read out from outbyte
    .outaddr(sd_outaddr),   // outaddr from 0 to 511, because the sector size is 512
    .outbyte(sd_outdata)    // a byte of sector content
);

endmodule
