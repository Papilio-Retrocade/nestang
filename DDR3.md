# NES on the module DDR3 (test build)

Branch `feature/ddr3`, from the NES Retrocade release v0.1.0-retrocade (d50f428). Nothing here is merged, tagged or released.

## What it is
All NES memories (PRG ROM, CHR, PRG RAM / battery RAM) live in the DDR3 of the Tang Primer 20K module. The carrier SDRAM
pins are gone from `src/retrocade_ddr3/nestang.cst`.

- PLL, PHY, training and self test: the ones of the SNES DDR3 build (snescore `release/ddr3-beta`), from nand2mario's
  ddr3-tang-primer-20k (Apache-2.0, `src/retrocade_ddr3/LICENSE-ddr3-tang-primer-20k`).
- One PLL: CK 345.6 MHz, pclk 86.4 MHz = 4 x the NES clock (21.6 MHz). The NES clock comes from a register and a BUFG on pclk,
  so there is no clock crossing.
- `sdram_nes_ddr3.v`: the scheduler is new. One access at a time: ACT, then READ or WRITE with auto precharge one pclk later,
  next ACT 8 pclk after the last. Priority PPU, CPU, loader. Refresh (10 pclk) only when nothing waits, at most 8 owed, forced at 7.
  PRG ROM bank 0, CHR bank 1 (address bit 21), PRG RAM bank 2 (address bits 21:18 all 1). Deadlines worked out from the core:
  PPU about 32 pclk, CPU about 48 pclk; the late counters in the debug overlay check them.
- Reports itself as `NES-DDR3` (XML menu, core id 0), menu title "NES (DDR3 test)".
- Build: `gw_sh build_retrocade_ddr3.tcl` with Gowin 1.9.11.03, `place_option 1`, `route_option 1`; runs the Retrocade
  unplaced-pin check at the end. `RETROCADE_DEBUG` in `src/retrocade_ddr3/config.vh` shows the self-test rows over the picture.

## Build numbers (Dec 31 2026, Gowin 1.9.11.03)
| | SDRAM build (v0.1.0-retrocade, Dec 21) | DDR3, release config | DDR3, debug overlay |
|---|---|---|---|
| Logic | 10,501 (51%) | 11,401 (55%) | 11,659 (57%) |
| Register | | 5,887 (37%) | 6,130 (38%) |
| CLS | 71% | 77% | |
| BSRAM | 31/46 | 32/46 | 32/46 |
| rPLL | 2/4 | 2/4 | 2/4 |

Fmax, release config: pclk 93.0 MHz (target 86.4), mclk 34.3 MHz (21.6), ck 373.2 MHz (345.6), hclk 85.3 MHz (74.25).
Setup met everywhere; worst setup slack +0.321 ns (`stop_l -> u_gate_l/CE`, ck). "pclk Hold -21.6 ns, 2 endpoints" is the DQS HOLD
check and is in every DDR3 build (same as SNES). A hold path of -1.3 ns is listed from the `mclk_r` register to itself (clock
generation loop; not in the TNS summary).
Debug overlay build: pclk 91.5, mclk 33.8, ck 310.5 MHz; `stop_l/stop_b -> gate CE` miss by 0.49 / 0.42 ns (ck setup TNS -0.9 ns, 2
endpoints). These two paths are only used while the DDR3 starts; the SNES beta had the same kind of miss.

## Draft release notes (pre-release `v0.2.0-ddr3-beta.1`, not published)
**Test version.** The NES core for the Papilio Retrocade, running entirely from the DDR3 memory on the Tang module. The SDRAM
chip on the carrier board is not used. The normal version is still v0.1.0-retrocade.

Install: on the Cores page choose **DDR3 (test version)** on the NES card, or write `nes_ddr3.bin` with the Papilio Loader. The
menu title says "NES (DDR3 test)".

Tested on one board: TO BE FILLED IN after the bench test (self-test rows, Super Mario Bros., MMC1 and MMC3 games, a 10-minute run,
battery save across a reset).

Not tested: anything not listed above, a warm board, other boards, start after a real power-off.

Report problems on community.papilioworks.com with the game, what happened and after how long, and whether the SDRAM version does
the same. You supply your own game files.

## Draft Cores page change (papilio-loader `cores.json`, NES entry), not applied
```json
"variantLabel": "SDRAM",
"variants": [
  {
    "id": "nesddr3",
    "label": "DDR3 (test version)",
    "tagPattern": "-ddr3(-|$)",
    "assetPattern": "nes_ddr3\\.bin$",
    "xmlName": "NES-DDR3",
    "note": "Test version: runs from the Tang module's DDR3 memory instead of the SDRAM chip. Same games, same menu. If a game hangs, glitches or sounds wrong, try it on the SDRAM version too and tell us at community.papilioworks.com."
  }
]
```
Also needed in the Loader: the NES card currently has a built-in Companion menu (core id 7); the DDR3 build uses core id 0 with an
XML menu, like the SNES ones, so the Loader's `companion` entry for the DDR3 variant must be `{ "coreId": 0, "xmlName": "NES-DDR3" }`
and `load_game` needs a `nesddr3` core name.

## Draft docs change
NES page: one paragraph "A DDR3 test version is available: it needs no SDRAM chip on the carrier. Pick it on the Cores page. Same
games, same saves folder. Please report differences." plus the numbers above on the DDR3 roadmap page (which cores need no DDR3 build:
see Papilio-Retrocade/retrocade-ddr3 `docs/core-memory-audit.md`).

## Bench result (Dec 31 2026): DDR3 start fails, NES not running yet

Loaded to SRAM only on the shared bench board. The released SNES DDR3 beta starts and shows Hello World on the same board, so the DDR3 itself works. The NES build does not: init_done stays 0. Sticky flags from the debug overlay: PHY ready and write leveling complete, the training runs through all read latencies and gate positions, but no position reads all eight words back right (training quality 0), so every retry fails. The boot, PHY and PLL source is identical to the SNES ddr3only module, the DDR3 pin report is identical, and the SDC has the same exceptions.

Tried without effect: place/route options 0/1, 0/2 and 1/1; ignoring the NES reset in the DDR3 reset; SNES-style `-use_ready_as_gpio 0 -use_done_as_gpio 0 -multi_boot 1`; parking the carrier SDRAM pins; moving the HDMI PLL to PLL_R[0]. Still open: the NES top puts sys_clk on a global buffer (sys_clk_d) before the PLLs, the SNES top does not; the PLL, DLL and clock routing differ in detail. Nothing else tested. No game has run.
