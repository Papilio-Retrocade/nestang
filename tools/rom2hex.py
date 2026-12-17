#!/usr/bin/env python3
"""
rom2hex.py — Convert an iNES .nes ROM file to a `$readmemh`-compatible hex
text file for v0.4's `EMBED_GAME` flow.

Usage:
    python tools/rom2hex.py <input.nes> <output.hex> [--pad N]

Produces one byte per line, two hex digits, uppercase. If --pad N is given,
the output is zero-padded out to exactly N bytes (the size of the v0.4
GameData INES buffer is 24720).
"""

import argparse
import sys
from pathlib import Path


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("input", type=Path, help="Input .nes ROM file")
    p.add_argument("output", type=Path, help="Output .hex text file")
    p.add_argument(
        "--pad",
        type=int,
        default=24720,
        help="Pad output to this many bytes with 0x00 (default: 24720 = v0.4 INES buffer)",
    )
    args = p.parse_args()

    data = args.input.read_bytes()
    if len(data) > args.pad:
        sys.exit(
            f"ERROR: {args.input.name} is {len(data)} bytes but --pad is {args.pad}. "
            f"Increase the GameData INES buffer in nes_tang20k.v."
        )

    pad_bytes = args.pad - len(data)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="\n") as f:
        for b in data:
            f.write(f"{b:02X}\n")
        for _ in range(pad_bytes):
            f.write("00\n")

    print(
        f"Wrote {args.output} : {len(data)} bytes from ROM + {pad_bytes} zero-pad bytes "
        f"= {args.pad} total"
    )


if __name__ == "__main__":
    main()
