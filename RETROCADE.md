# NESTang on the Papilio Retrocade

NESTang (nand2mario, GPL-3.0) NES core and mappers, unchanged, wrapped in the Retrocade shell from
[snescore](https://github.com/Papilio-Retrocade/snescore) (branch `retrocade`): ESP32-S3 FPGA-Companion link,
`.nes` loading from the SD card inside the FPGA, 16-bit external SDRAM, HDMI 720p.

Status: **works on the board** (Dec 19 2026, SRAM load): Super Mario Bros. plays with an Xbox BLE pad. Audio, other mappers and flash are untested.

## Build

Gowin 1.9.11.03 (Education), `gw_sh build_retrocade.tcl` (about 4 minutes). Output: `impl/pnr/nestang_retrocade.bin`
(907,418 bytes). Load the **.bin** to SRAM first (`fpga_target: sram`), flash only after it works.

| | Nano 20K baseline (upstream target) | Retrocade |
|---|---|---|
| Logic | 50% | 52% |
| Registers | 31% | 33% |
| BSRAM | 29/46 | 31/46 |
| fclk (64.8 MHz) | 129 MHz | 143 MHz |
| clk (21.6 MHz) | 29.8 MHz | 29.9 MHz |
| hclk (74.25 MHz) | 78.9 MHz | 74.8 MHz in the last build (0.5 MHz of slack: check HDMI after every build) |

The Nano baseline needs one pin-file change under this Gowin version (`s1` gets `IO_TYPE=LVCMOS33`), otherwise place and
route stops at a bank 3 voltage conflict.

## What was added (`src/retrocade/`, `src/mistle/`)

| File | What |
|---|---|
| `nestang_retrocade_top.sv` | Top: PLLs, NES, GameLoader, Companion, pads, video. Palette test pattern until the first ROM is loaded |
| `companion_nes.v`, `nes_rom_feeder.v` | Companion link and the ROM feeder: reads the file sector by sector into a 512 byte buffer and offers one byte at a time when `dout_ready` is high |
| `sdram_nes.v` | NESTang's 2-port SDRAM controller with the RISC-V port replaced by a loader port using a toggle request/acknowledge handshake (the old edge-detected Port B lost bytes) |
| `gowin_pll_nes.v`, `gowin_pll_hdmi.v` | `DEVICE` changed to GW2A-18C; 64.8 / 21.6 MHz and 371.25 MHz |
| `nestang.cst`, `nestang.sdc` | Pins as snescore (SDRAM chip select L14) |
| `src/mistle/*` | From snescore. `sysctrl.v` reports **core id 7** (Companion's built-in NES menu), no XML |
| `config.vh` | `RETROCADE_DEBUG`: status boxes in the top left corner (green 1, red 0) |

## Use

SD card: `.nes` files (for example in a `nes/` folder). Pick a file in the OSD, Companion mounts it, the FPGA reads it.
Pads: Companion's two pads, button order fixed to 0 (`sysctrl.v`). On an Xbox BLE pad: **A = NES A, B or X = NES B, View = Select,
right stick click = Start**, D-pad moves (Y, LB, RB also act as directions: Companion's mapping). Companion never forwards Menu
(it opens the OSD), so Start is a stopgap; no turbo. The proper fix belongs in FPGA-Companion (hid.c, core_nes.c). v2.2.9 has the NES menu.
No data in flash. DDR3 not used.

## Debug boxes (top left, off by default)

Uncomment `RETROCADE_DEBUG` in `src/retrocade/config.vh`.

Row 1: SDRAM ready, NES PLL lock, HDMI PLL lock, loading seen, loader done, ROM present.
Row 2: SD busy seen, SD data seen, SD done seen, byte offered seen, loader error, NES running.

## Simulation

`sim/tb_loader.sv`: SD sector source, feeder, GameLoader, request/acknowledge and `sdram_nes` against an SDRAM model; checks
all 40,960 bytes of a test ROM land at the right addresses (PRG at 0, CHR at 0x200000) and read back through both ports.
Command is in the file header. It needs a copy of `game_loader.v` with the `state` declaration moved up (iverilog).

## Not done

Saves, FDS, Zapper, turbo buttons, audio check, mapper coverage beyond NROM (MMC1/3/5 carts), flash entry.
