#!/bin/bash
# Runs the bus simulation in several situations at the same time.
# Needs Python 3 and Icarus Verilog (CachyOS/Arch: sudo pacman -S iverilog).
cd "$(dirname "$0")/.." || exit 1
IVERILOG=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT

# A ROM image with parts that cross two blocks, a bank, the I/O area and the boot
# ROM, and one in the second SRAM. The ROM at $FF00 shows 2A on the LEDs.
python3 - "$t" <<'P' || exit 1
import random, re, subprocess, sys
t = sys.argv[1]; rnd = random.Random(816)
parts = {0x001FA0: 200, 0x01FF80: 300, 0x00DCF0: 0x320, 0x00F7C0: 0x80, 0x00FF00: 0x100, 0x0812F0: 40}
mem, args = {}, []
for a, n in parts.items():
    d = bytearray(rnd.randbytes(n))
    if a == 0x00FF00:
        d[0:7] = bytes.fromhex("A92A8D01DF80FE")
        d[0xFC:0xFE] = b"\x00\xFF"
    open(f"{t}/{a:x}.bin", "wb").write(d); args.append(f"{t}/{a:x}.bin@{a:06x}")
    mem.update({a + i: b for i, b in enumerate(d) if not 0xDD00 <= a + i < 0xE000})
subprocess.run(["./make_rom.py", "-o", f"{t}/roms.bin", *args], check=True, stdout=subprocess.DEVNULL)
# The boot ROM as a table: the same bytes, but much faster to simulate
rom = re.findall(r"11'h(\w+): q <= 8'h(\w+);", open("boot_rom.v").read())
assert len(rom) == 2048
rom[0x7D6:0x7D8] = [("7D6", "20"), ("7D7", "72")]     # clear only the last row of the screen
open(f"{t}/boot_rom.v", "w").write(
    "module boot_rom (input wire clk, input wire [10:0] a, output reg [7:0] q);\n"
    "reg [7:0] rom [0:2047];\ninitial begin\n"
    + "".join(f"rom[11'h{a}] = 8'h{b};\n" for a, b in rom)
    + "end\nalways @(posedge clk) q <= rom[a];\nendmodule\n")
# The smallest damaged image, for cases that need no boot program
body = bytes.fromhex("0400FCFF000001000000") + bytes(2)
open(f"{t}/short.hex", "w").write((b"C816" + body + b"\0\0").hex("\n"))
image = bytearray(open(f"{t}/roms.bin", "rb").read())
open(f"{t}/good.hex", "w").write(image.hex("\n"))
image[400] ^= 0x10
open(f"{t}/bad.hex", "w").write(image.hex("\n"))
open(f"{t}/expect.hex", "w").write("".join(f"@{a:x} {b:02x}\n" for a, b in mem.items()))
P
good="IMAGE=1 +flash=$t/good.hex +expect=$t/expect.hex"; damaged="IMAGE=2 +flash=$t/bad.hex"; quick="IMAGE=2 +flash=$t/short.hex"

one() {  # expected result, name, parameters...
    want=$1; name=$2; shift 2; par=(); plus=(); rom=$t/boot_rom.v
    [ "$name" = "no image, 6 MHz" ] && rom=boot_rom.v     # once with the real file
    for a; do [ "${a:0:1}" = + ] && plus+=("$a") || par+=("-Ptb.$a"); done; f="$t/$BASHPID"
    $IVERILOG -g2012 -DSLEEP -s tb -o "$f" "${par[@]}" sim/tb.v ../nano20k/cpu_bus.v ../nano20k/video_memory.v \
        ../nano20k/sdram.v ../nano20k/sim/sdram_chip.v sim/models.v sim/sdpb.v bus_controller.v block_ram.v \
        text_display.v font_ram.v psram_dma.v sim/psram.v "$rom" || exit 1
    log=$($VVP "$f" "${plus[@]}"); out=$(grep -E '^(PASS|FAIL)' <<< "$log" | head -1)
    r=WRONG; [ "${out%%:*}" = "$want" ] && r=ok
    if [ "${out%%:*}" != PASS ]; then
        out="FAIL, first: $(grep -m1 -E '^  [0-9]+ |^FAIL' <<< "$log" | sed -E 's/^ +[0-9]+ +//')"
    fi
    printf '%-6s %-44s %s\n' "$r" "$name" "$out"
    [ $r = ok ]
}
# One case per processor core at a time (at most 8), the slowest first
max=$(nproc); [ "$max" -gt 8 ] && max=8
bad=0; n=0
run() { [ $n -ge "$max" ] && { wait -n || bad=1; n=$((n - 1)); }; one "$@" & n=$((n + 1)); }
fast="MHZ=16 MAX=16 K=0.2"
run PASS "no image, 6 MHz"                       CYCLES=1000
run PASS "ROM image from flash, 1 MHz"           $good CYCLES=500 MHZ=1
run PASS "ROM image from flash, 6 MHz"           $good CYCLES=2000
run PASS "ROM image, clock pin early"            $good CYCLES=2000 D_PHI=4.0 D_OUT=7.0 D_IN=5.0
run PASS "ROM image, clock pin late"             $good CYCLES=2000 D_PHI=7.0 D_OUT=4.0 D_IN=2.0
run PASS "ROM image, 16 MHz, very fast chips"    $good $fast CYCLES=2000
run PASS "damaged ROM image is noticed"          $damaged CYCLES=2000
run PASS "no image, 1 MHz"                       MHZ=1 MAX=1 CYCLES=4000
run PASS "speed test: chips at half the times"   $quick CYCLES=50 SPEEDTEST=1 K=0.5 WANT=12 WANTTIME=4
run PASS "speed test: chips at 40% of the times"   $quick CYCLES=50 SPEEDTEST=1 K=0.4 WANT=14 WANTTIME=3
run PASS "speed test: wrong data from 9 MHz"     $quick CYCLES=50 SPEEDTEST=2 FLIP=9 K=0.2 WANT=8 WANTTIME=6
run PASS "speed test: 55 ns SRAM, fast rest"     $quick CYCLES=50 SPEEDTEST=1 K=0.2 TAA=275 WANT=16 WANTTIME=6
run PASS "speed test: wrong data at 6 MHz"       $quick CYCLES=50 SPEEDTEST=2 FLIP=1 K=0.2 WANT=63
run PASS "no image, PSRAM does not answer"       CYCLES=100 NOPSRAM=1
run PASS "speeds 1-6, datasheet chips" $quick
run PASS "speeds 1-6, other random numbers"      SEED=7 $quick
run PASS "speeds 1-6, clock pin early, others late" D_PHI=4.0 D_OUT=7.0 D_IN=5.0 $quick
run PASS "speeds 1-6, clock pin late, others early" D_PHI=7.0 D_OUT=4.0 D_IN=2.0 $quick
run PASS "speeds 1-16, very fast chips"          $fast $quick
run FAIL "must fail: 20K with a 27 MHz clock"   AV_CLK=37.037 CYCLES=100 $quick
run FAIL "must fail: 85 ns SRAM"                 TAA=85
run FAIL "must fail: 10 MHz, datasheet chips"    MHZ=10 MAX=10
while [ $n -gt 0 ]; do wait -n || bad=1; n=$((n - 1)); done
[ $bad = 0 ] && echo "All as expected." || echo "Something is wrong, see above."
exit $bad
