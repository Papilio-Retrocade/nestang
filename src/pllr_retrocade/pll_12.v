//
// pll_12.v — 27 MHz → 12 MHz USB low-speed clock for Papilio Retrocade
//
// Interface matches the `pll_12` module used by nestang_top.sv (USB1 block):
//     pll_12 pll12(.clkin(sys_clk), .clkout0(clk12), .lock(pll_lock_12));
//
// Implemented with rPLL on GW2A-18C. Derived from src/plla/pll_12.v
// (which targets the GW5A PLLA primitive) by switching to rPLL and
// recomputing dividers for the 27 MHz Retrocade crystal.
//
//   CLKOUT = FCLKIN × FBDIV / IDIV          = 27 × 4 / 9   = 12 MHz
//   VCO    = CLKOUT × ODIV                  = 12 × 64      = 768 MHz   (in 500–1250)
//
module pll_12 (lock, clkout0, clkin);

output lock;
output clkout0;
input clkin;

wire clkoutp_o;
wire clkoutd_o;
wire clkoutd3_o;
wire gw_gnd;

assign gw_gnd = 1'b0;

rPLL rpll_inst (
    .CLKOUT(clkout0),
    .LOCK(lock),
    .CLKOUTP(clkoutp_o),
    .CLKOUTD(clkoutd_o),
    .CLKOUTD3(clkoutd3_o),
    .RESET(gw_gnd),
    .RESET_P(gw_gnd),
    .CLKIN(clkin),
    .CLKFB(gw_gnd),
    .FBDSEL({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .IDSEL({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .ODSEL({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .PSDA({gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .DUTYDA({gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .FDLY({gw_gnd,gw_gnd,gw_gnd,gw_gnd})
);

// CLKOUT = 27 × 4 / 9 = 12 MHz; VCO = 12 × 64 = 768 MHz.
defparam rpll_inst.FCLKIN = "27";
defparam rpll_inst.IDIV_SEL = 8;      // IDIV = IDIV_SEL+1 = 9
defparam rpll_inst.FBDIV_SEL = 3;     // FBDIV = FBDIV_SEL+1 = 4
defparam rpll_inst.ODIV_SEL = 64;

defparam rpll_inst.DYN_IDIV_SEL = "false";
defparam rpll_inst.DYN_FBDIV_SEL = "false";
defparam rpll_inst.DYN_ODIV_SEL = "false";
defparam rpll_inst.PSDA_SEL = "0000";
defparam rpll_inst.DYN_DA_EN = "false";
defparam rpll_inst.DUTYDA_SEL = "1000";
defparam rpll_inst.CLKOUT_FT_DIR = 1'b1;
defparam rpll_inst.CLKOUTP_FT_DIR = 1'b1;
defparam rpll_inst.CLKOUT_DLY_STEP = 0;
defparam rpll_inst.CLKOUTP_DLY_STEP = 0;
defparam rpll_inst.CLKFB_SEL = "internal";
defparam rpll_inst.CLKOUT_BYPASS = "false";
defparam rpll_inst.CLKOUTP_BYPASS = "false";
defparam rpll_inst.CLKOUTD_BYPASS = "false";
defparam rpll_inst.DYN_SDIV_SEL = 2;
defparam rpll_inst.CLKOUTD_SRC = "CLKOUT";
defparam rpll_inst.CLKOUTD3_SRC = "CLKOUT";
defparam rpll_inst.DEVICE = "GW2A-18C";

endmodule //pll_12
