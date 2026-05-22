// retrocade.v — Papilio Retrocade board config for nestang
//
// Derived from src/boards/console60k.v at TangCore-pinned commit c2450818
// ("upgrade iosys", 2025-05-01).
//
// Differences from console60k:
//   - Target FPGA:  GW2A-LV18PG256C8/I7 (GW2A-18C)   [was GW5AT-LV60PG484AC1/I0]
//   - PLL family:   rPLL (PLL_R) via src/pllr_retrocade/  [was GW5A PLL via src/plla/]
//   - IO bridge:    BL616/ESP32 over UART (MCU_BL616) — same as console60k
//   - SDRAM:        IS42S16160J-7 — geometry identical to Tang SDRAM v1.2, no changes
//
// Pin map: src/boards/retrocade.cst
// Build:   gw_sh build.tcl retrocade ds2

`define RES_720P
`define GW_IDE

`define PLL_R               // rPLL primitive family (GW2A/GW2AR)
`define MCU_BL616           // ESP32/BL616 UART IO bridge (matches console60k iosys)
`define SD_PASSTHROUGH      // ESP32 SPI <-> FPGA <-> Tang Primer 20K SD slot (pure wires)

`define USB1                // Retrocade has 1 USB-C port (D+ G11, D- H12)
// `define USB2             // Retrocade has no second USB port

// CONTROLLER_DS2 disabled: Retrocade exposes only 8 PMOD pins, and PMOD_IOB1 (M6)
// overlaps HDMI_D1_P. After reserving 8 pins for led[7:0] there is no room for
// two DS2 controllers. Joypad input will come through the BL616/ESP32 UART HID
// channel (handled inside iosys_bl616). Re-enable here once a PMOD pin budget
// is decided.
// `define CONTROLLER_DS2

package configPackage;

    // IS42S16160J-7 SDRAM (Retrocade onboard).
    // Geometry matches console60k's "Tang SDRAM v1.2": 2B × 8K × 512 × 4 = 32MB.
    localparam SDRAM_DATA_WIDTH = 16;     // 2 bytes per word
    localparam SDRAM_ROW_WIDTH  = 13;     // 8K rows
    localparam SDRAM_COL_WIDTH  = 9;      // 512 cols
    localparam SDRAM_BANK_WIDTH = 2;      // 4 banks

endpackage
