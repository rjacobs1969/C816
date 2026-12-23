#!/usr/bin/env python3
"""Packs ROM files into one image for the 9K's flash chip.

    ./make_rom.py -o roms.bin basic.bin@00A000 kernal.bin@00E000

Each file goes to the SRAM address (hexadecimal) after the @. The computer then
starts at the address stored in $00FFFC, as a 65816 does after a reset.
README.md tells how to write the image to the flash."""
import argparse
import sys

FLASH_SIZE = 4 * 1024 * 1024
IO_START, IO_END = 0x00DD00, 0x00E000   # VIA, 20K and 9K registers: not memory
MAX_PART = 0x8000


def load(item):
    name, _, addr = item.rpartition("@")
    try:
        start = int(addr.removeprefix("$"), 16)
    except ValueError:
        start = -1
    if not name or start < 0:
        sys.exit(f"{item}: expected file@address, for example kernal.bin@00E000")
    try:
        with open(name, "rb") as f:
            data = f.read()
    except OSError as e:
        sys.exit(f"{name}: {e.strerror}")
    if not data:
        sys.exit(f"{name}: the file is empty")
    if start < 0x200:
        sys.exit(f"{name}: $000000-$0001FF is used by the boot program")
    if start + len(data) > 0x100000:
        sys.exit(f"{name}: goes past the end of the SRAM at $0FFFFF")
    if start + len(data) > 0x80000:
        print(f"Note: {name} needs the second SRAM chip")
    return start, data, name


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-o", "--output", required=True)
    p.add_argument("files", nargs="+", metavar="file@address")
    args = p.parse_args()

    files = sorted(load(item) for item in args.files)
    for (s1, d1, n1), (s2, _, n2) in zip(files, files[1:]):
        if s2 < s1 + len(d1):
            sys.exit(f"{n1} and {n2} overlap")
    vector = [d[0xFFFC + i - s] for i in (0, 1) for s, d, _ in files
              if s <= 0xFFFC + i < s + len(d)]
    if len(vector) != 2:
        sys.exit("No file covers $00FFFC-$00FFFD, so the computer would not know where to start")

    body = bytearray()
    for start, data, name in files:
        end = start + len(data)
        pieces = [(start, end)]
        if start < IO_END and end > IO_START:
            print(f"Note: skipping $00DD00-$00DFFF in {name}, because the I/O registers are there")
            pieces = [(start, min(end, IO_START)), (max(start, IO_END), end)]
        for first, last in pieces:
            while first < last:
                n = min(MAX_PART, last - first)
                body += n.to_bytes(2, "little") + first.to_bytes(3, "little")
                body += data[first - start:first - start + n]
                first += n
    body += bytes(2)
    image = b"C816" + body + (sum(body) & 0xFFFF).to_bytes(2, "little")
    if len(image) > FLASH_SIZE:
        sys.exit("The image is larger than the 4 MB flash chip")
    with open(args.output, "wb") as f:
        f.write(image)
    print(f"{args.output}: {len(image)} bytes, starts at ${vector[0] + 256 * vector[1]:04X}")


if __name__ == "__main__":
    main()
