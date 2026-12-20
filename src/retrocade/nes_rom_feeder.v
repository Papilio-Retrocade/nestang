//
// ROM feeder: reads the whole mounted file, 512 bytes at a time, into a sector buffer and
// hands the bytes to the NES game loader one at a time. A byte is only offered
// when dout_ready says the previous one has been stored.
//
module nes_rom_feeder (
    input         clk,
    input         resetn,

    // mounted file
    input         image_mounted,
    input  [23:0] image_size,

    // sd card sector interface
    output reg        sd_rd,
    output reg [31:0] sd_sector,
    input         sd_busy,
    input         sd_done,
    input         sd_outen,
    input  [8:0]  sd_outaddr,
    input  [7:0]  sd_outdata,

    // game loader side
    output [7:0]  dout,
    output reg    dout_valid,   // one clk pulse per byte
    input         dout_ready,   // the SDRAM write of the previous byte has been taken
    output reg    loading,
    output [3:0]  dbg_state
);

localparam [2:0] S_IDLE = 3'd0, S_READ = 3'd1, S_SETUP = 3'd2, S_OFFER = 3'd3,
                 S_GAP = 3'd4, S_FIN = 3'd5;
reg [2:0] state;
assign dbg_state = {1'b0, state};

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
reg        pend;            // a file was mounted and waits for the transfer in progress
reg [23:0] pend_size;

always @(posedge clk) begin
   dout_valid <= 1'b0;
   if(!resetn) begin
      state <= S_IDLE;
      sd_rd <= 1'b0;
      loading <= 1'b0;
      pend <= 1'b0;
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
      // A mount that arrives while a file is still being transferred is remembered and started once the
      // transfer has finished, so the SD card is never asked for a sector of the old file after the new
      // one has begun, and the game loader sees `loading` fall (which resets its parser) in between.
      if(image_mounted && image_size != 24'd0) begin
	 pend <= 1'b1;
	 pend_size <= image_size;
      end
      if(pend && state == S_IDLE && !loading && !sd_rd && !sd_busy) begin
	 pend <= 1'b0;
	 bytes_left <= pend_size;
	 sd_sector <= 32'd0;
	 sd_rd <= 1'b1;
	 loading <= 1'b1;
	 state <= S_READ;
      end
   end
end

endmodule

