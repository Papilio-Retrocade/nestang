#!/usr/bin/env python3
"""
Extract PRG and CHR ROM from a NES iNES file and write Verilog $readmemh hex files.
Usage: python extract_rom_hex.py <rom.nes> <prg_out.hex> <chr_out.hex>
"""
import sys
import os

def extract(nes_path, prg_out, chr_out):
    with open(nes_path, 'rb') as f:
        data = f.read()

    if data[:4] != b'NES\x1a':
        print("ERROR: Not a valid iNES file")
        sys.exit(1)

    prg_banks = data[4]
    chr_banks = data[5]
    flags6    = data[6]
    prg_size  = prg_banks * 16384
    chr_size  = chr_banks * 8192
    mapper    = ((flags6 >> 4) & 0xF) | (data[7] & 0xF0)
    trainer   = bool(flags6 & 0x04)
    header_size = 16 + (512 if trainer else 0)

    print(f"ROM: {os.path.basename(nes_path)}")
    print(f"  Mapper:     {mapper}")
    print(f"  PRG banks:  {prg_banks} ({prg_size} bytes)")
    print(f"  CHR banks:  {chr_banks} ({chr_size} bytes)")
    print(f"  Trainer:    {trainer}")

    prg_data = data[header_size:header_size + prg_size]
    chr_data = data[header_size + prg_size:header_size + prg_size + chr_size]

    if len(prg_data) != prg_size:
        print(f"ERROR: PRG truncated (got {len(prg_data)}, expected {prg_size})")
        sys.exit(1)

    with open(prg_out, 'w') as f:
        for b in prg_data:
            f.write(f'{b:02x}\n')
    print(f"  Written PRG → {prg_out}")

    if chr_size > 0:
        with open(chr_out, 'w') as f:
            for b in chr_data:
                f.write(f'{b:02x}\n')
        print(f"  Written CHR → {chr_out}")
    else:
        # CHR RAM: write zeros
        with open(chr_out, 'w') as f:
            for _ in range(8192):
                f.write('00\n')
        print(f"  CHR RAM (no CHR ROM) → {chr_out} (zeroed)")

if __name__ == '__main__':
    if len(sys.argv) != 4:
        print("Usage: extract_rom_hex.py <rom.nes> <prg.hex> <chr.hex>")
        sys.exit(1)
    extract(sys.argv[1], sys.argv[2], sys.argv[3])
