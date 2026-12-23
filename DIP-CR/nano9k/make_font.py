#!/usr/bin/env python3
"""Builds font_ram.v from unscii-16.hex (http://viznut.fi/unscii/, public domain).

256 characters of 8 x 16 pixels in the order of code page 437, the set of the
old PCs: ASCII, accented letters, line drawing and block characters.
Usage: ./make_font.py unscii-16.hex
"""
import sys

LOW = "☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼"
CODES = [0x20] + [ord(c) for c in LOW] + list(range(0x20, 0x7F)) + [0x2302] \
    + [ord(bytes([i]).decode("cp437")) for i in range(128, 256)]
# Four characters that unscii-16 does not have
EXTRA = {
    0x263C: "0000001818DB3CE7E73CDB1818000000",   # sun
    0x2302: "0000000010386CC6C6C6FE0000000000",   # house
    0x2310: "00000000000000FEC0C0C00000000000",   # reversed not sign
    0x2219: "00000000000000001818000000000000",   # small dot
}

glyphs = dict(EXTRA)
for line in open(sys.argv[1]):
    code, _, bits = line.strip().partition(":")
    if len(bits) == 32:
        glyphs[int(code, 16)] = bits
data = b"".join(bytes.fromhex(glyphs[c]) for c in CODES)
assert len(data) == 4096


def ram(n):
    part = data[2048 * n:2048 * (n + 1)]
    init = ",\n".join(f"        .INIT_RAM_{i:02X}(256'h{part[32 * i:32 * i + 32][::-1].hex().upper()})"
                      for i in range(64))
    return f"""
    // characters {128 * n} to {128 * n + 127}
    SDPB #(
        .READ_MODE(1'b0), .BIT_WIDTH_0(8), .BIT_WIDTH_1(8),
        .BLK_SEL_0(3'b000), .BLK_SEL_1(3'b000), .RESET_MODE("SYNC"),
{init}
    ) half{n} (
        .CLKA(clk_w), .CEA(we && a_w[11] == 1'b{n}), .RESETA(1'b0), .BLKSELA(3'b000),
        .ADA({{a_w[10:0], 3'b000}}), .DI({{24'd0, d_w}}),
        .CLKB(clk_r), .CEB(1'b1), .OCE(1'b1), .RESETB(1'b0), .BLKSELB(3'b000),
        .ADB({{a_r[10:0], 3'b000}}), .DO({{unused{n}, q{n}}})
    );
"""


open("font_ram.v", "w").write("""// Made by make_font.py from unscii-16 (public domain). Do not edit.
// 256 characters x 16 lines. Bit 7 is the left pixel. Data comes one clock after
// the address. Written as Gowin block RAM, so that every tool loads the font.
module font_ram (
    input  wire        clk_w,
    input  wire        we,
    input  wire [11:0] a_w,
    input  wire [7:0]  d_w,
    input  wire        clk_r,
    input  wire [11:0] a_r,
    output wire [7:0]  q
);
    wire [7:0]  q0, q1;
    wire [23:0] unused0, unused1;
    reg         half = 1'b0;
    always @(posedge clk_r) half <= a_r[11];
    assign q = half ? q1 : q0;
""" + ram(0) + ram(1) + "endmodule\n")
