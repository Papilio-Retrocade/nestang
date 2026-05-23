#!/usr/bin/env python3
"""
NESTang Python loader — replaces loader.exe for ROM upload + debug print.

Protocol (one packet per chunk, up to 256 data bytes):
    byte 0 : -cksum (mod 256)
    byte 1 : address (command)
    byte 2 : n & 0xFF   (n=256 -> 0x00)
    byte 3.. : n data bytes
    cksum  = (address + n + sum(data)) & 0xFF

Commands used here:
    0x35 : loader_conf (bit0 = reset). Write 1 then 0 to pulse loader_reset.
    0x37 : ROM byte stream (each byte advances loader_clk).

Usage:
    python nes.py -c COM13 [-b 921600] [-r] path\\to\\game.nes
        -r    after upload, print FPGA debug stream until Ctrl+C
"""
import sys, time, argparse, threading
try:
    import serial
except ImportError:
    sys.exit("Missing dependency: pip install pyserial")


def format_packet(address: int, data: bytes) -> bytes:
    """Match formatPacket() in loader/util.cpp exactly."""
    out = bytearray()
    i = 0
    while i < len(data) or (len(data) == 0 and i == 0):
        chunk = data[i:i + 256]
        if not chunk and len(data) != 0:
            break
        n = len(chunk)
        cksum = (address + n + sum(chunk)) & 0xFF
        out.append((-cksum) & 0xFF)
        out.append(address & 0xFF)
        out.append(n & 0xFF)              # 256 -> 0
        out.extend(chunk)
        i += n
        if len(data) == 0:
            break
    return bytes(out)


def write_packet(ser, address: int, data: bytes):
    pkt = format_packet(address, data)
    ser.write(pkt)


def reader_thread(ser, stop_evt):
    while not stop_evt.is_set():
        try:
            data = ser.read(256)
        except Exception:
            return
        if data:
            try:
                sys.stdout.write(data.decode("ascii", errors="replace"))
                sys.stdout.flush()
            except Exception:
                pass


def main():
    ap = argparse.ArgumentParser(description="NESTang Python loader")
    ap.add_argument("-c", "--com", required=True,
                    help="COM port (e.g. COM13 or /dev/ttyUSB0)")
    ap.add_argument("-b", "--baud", type=int, default=921600)
    ap.add_argument("-r", "--read", action="store_true",
                    help="after upload, print FPGA debug stream")
    ap.add_argument("rom", help="path to .nes ROM file")
    args = ap.parse_args()

    with open(args.rom, "rb") as f:
        rom = f.read()
    print(f"ROM: {args.rom}  ({len(rom)} bytes)")

    # pyserial accepts COMxx natively; no \\.\ prefix games needed.
    ser = serial.Serial(args.com, args.baud, timeout=0.1, write_timeout=5)
    print(f"Opened {args.com} @ {args.baud} 8N1")

    # Pulse loader_reset: write 1 then 0 to address 0x35.
    write_packet(ser, 0x35, b"\x01")
    write_packet(ser, 0x35, b"\x00")

    # Stream ROM in 16 KB blocks (formatPacket internally splits to 256 B).
    chunk = 16384
    sent = 0
    t0 = time.time()
    while sent < len(rom):
        block = rom[sent:sent + chunk]
        write_packet(ser, 0x37, block)
        sent += len(block)
        pct = 100.0 * sent / len(rom)
        print(f"\r  uploading: {sent}/{len(rom)}  ({pct:5.1f}%)", end="", flush=True)
    ser.flush()
    elapsed = time.time() - t0
    print(f"\nDone in {elapsed:.2f}s ({len(rom)/elapsed/1024:.1f} KB/s)")

    if args.read:
        print("--- FPGA debug stream (Ctrl+C to quit) ---")
        stop = threading.Event()
        t = threading.Thread(target=reader_thread, args=(ser, stop), daemon=True)
        t.start()
        try:
            while True:
                time.sleep(0.5)
        except KeyboardInterrupt:
            stop.set()
            time.sleep(0.2)

    ser.close()


if __name__ == "__main__":
    main()
