#!/usr/bin/env python3
"""Simulates four pictures of the text display and compares every pixel.
Usage: sim/run_video.py [folder for the pictures]   Needs Icarus Verilog.
SCREEN=file shows a memory dump of block RAM 3, made by tb.v with +screen=file."""
import os, random, re, shlex, struct, subprocess, sys, tempfile, zlib

here = os.path.dirname(os.path.abspath(__file__)) + "/.."
iverilog = shlex.split(os.environ.get("IVERILOG", "iverilog"))
vvp = shlex.split(os.environ.get("VVP", "vvp"))
PALETTE = ["000000", "0000AA", "00AA00", "00AAAA", "AA0000", "AA00AA", "AA5500", "AAAAAA",
           "555555", "5555FF", "55FF55", "55FFFF", "FF5555", "FF55FF", "FFFF55", "FFFFFF"]
init = re.findall(r"INIT_RAM_..\(256'h(\w+)\)", open(here + "/font_ram.v").read())
font = bytearray(b"".join(bytes.fromhex(x)[::-1] for x in init))
assert len(font) == 4096


def draw(screen, top=0, cursor=None, block=False):
    out = []
    for y in range(480):
        row = (y // 16 + top) % 30
        for x in range(640):
            ch, attr = screen[row * 160 + x // 8 * 2], screen[row * 160 + x // 8 * 2 + 1]
            on = font[ch * 16 + y % 16] >> (7 - x % 8) & 1
            if cursor == (x // 8, y // 16) and (block or y % 16 >= 14):
                on = 1
            out.append(PALETTE[attr & 15 if on else attr >> 4])
    return out


def png(path, px):
    rows = b"".join(b"\0" + bytes.fromhex("".join(px[y * 640:y * 640 + 640])) for y in range(480))
    part = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", 640, 480, 8, 2, 0, 0, 0))
                           + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b""))


keep = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else None
given = os.environ.get("SCREEN")
if given:
    text = re.sub(r"//.*|@\w+", "", open(given).read())
    # bytes that were never written: as after clearing the screen
    screen = bytes([0x20, 0x07][i & 1] if "x" in v.lower() else int(v, 16) for i, v in enumerate(text.split()))
    assert len(screen) == 8192
else:
    screen = random.Random(816).randbytes(8192)
with tempfile.TemporaryDirectory() as t:
    open(t + "/screen.hex", "w").write(screen.hex("\n"))
    src = [f"{here}/{n}" for n in ("sim/tb_video.v", "sim/sdpb.v", "text_display.v", "font_ram.v", "block_ram.v")]
    subprocess.run(iverilog + ["-g2012", "-s", "tb_video", "-o", t + "/v"] + src, check=True)
    log = subprocess.run(vvp + [t + "/v"], cwd=t, check=True, capture_output=True, text=True).stdout
    ok = "\n0 errors in the signal" in "\n" + log
    print(log.strip())
    want = [draw(screen)]
    for i in range(18):
        font[0x41 * 16 + i] = 0x81 + i
    want += [draw(screen, 7, (79, 29)), draw(screen, 29, (0, 0), True), ["000000"] * 307200]
    names = ["after a reset", "scrolled, line cursor, new characters", "block cursor", "picture off"]
    for n, (w, name) in enumerate(zip(want, names)):
        got = open(f"{t}/picture{n}.txt").read().upper().split()
        wrong = sum(g != x for g, x in zip(got, w)) + abs(len(got) - len(w))
        ok = ok and not wrong
        print(f"{'ok   ' if not wrong else 'WRONG'} {name}: {len(got)} pixels, {wrong} wrong")
        if keep and len(got) == 307200:
            png(f"{keep}/picture{n}.png", got)
print("All as expected." if ok else "Something is wrong, see above.")
sys.exit(not ok)
