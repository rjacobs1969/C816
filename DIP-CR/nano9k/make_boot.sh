#!/bin/sh
# Builds boot_rom.v from boot.s. Needs cc65 (ca65, ld65) and Python 3.
set -e
cd "$(dirname "$0")"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
ca65 -o "$t/boot.o" boot.s
ld65 -C boot.cfg -o "$t/boot.bin" "$t/boot.o"
python3 - "$t/boot.bin" > "$t/boot_rom.v" <<'P'
import sys
data = open(sys.argv[1], "rb").read()
assert len(data) == 2048
print("// Made by make_boot.sh from boot.s. Do not edit.")
print("// All 2048 bytes are listed, so that the tools use a block RAM for it.")
print("module boot_rom (input wire clk, input wire [10:0] a,\n"
      "    (* syn_romstyle = \"block_rom\", rom_style = \"block\" *) output reg [7:0] q);")
print("    always @(posedge clk) case (a)")
for i, b in enumerate(data):
    print(f"        11'h{i:03X}: q <= 8'h{b:02X};")
print("        default: q <= 8'hFF;\n    endcase\nendmodule")
P
mv "$t/boot_rom.v" boot_rom.v
