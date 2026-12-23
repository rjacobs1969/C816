#!/bin/bash
# Runs the simulation of the 20K with its SDRAM, with several pin delays.
# Needs Icarus Verilog (CachyOS/Arch: sudo pacman -S iverilog).
cd "$(dirname "$0")/.." || exit 1
IVERILOG=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
one() {  # expected result, name, parameters...
    want=$1; name=$2; shift 2; par=(); for a; do par+=("-Ptb.$a"); done; f="$t/$BASHPID"
    $IVERILOG -g2012 -s tb -o "$f" "${par[@]}" sim/tb_20k.v sim/sdram_chip.v nano20k_top.v \
        cpu_bus.v video_memory.v sdram.v || exit 1
    log=$($VVP "$f"); out=$(grep -E '^(PASS|FAIL)' <<< "$log" | head -1)
    r=WRONG; [ "${out%%:*}" = "$want" ] && r=ok
    printf '%-6s %-40s %s\n' "$r" "$name" "$out"
    [ $r = ok ]
}
pids=(); run() { one "$@" & pids+=($!); }
run PASS "typical pin delays"
run PASS "all pins fast"                      D_CLK=2.0 D_OUT=2.0 D_IN=1.0
run PASS "all pins slow"                      D_CLK=7.0 D_OUT=7.0 D_IN=5.0
run PASS "SDRAM clock early, others late"     D_CLK=4.0 D_OUT=7.0 D_IN=5.0
run PASS "SDRAM clock late, others early"     D_CLK=7.0 D_OUT=4.0 D_IN=2.0
run PASS "other random numbers, no video"     SEED=7 LOAD=0
run FAIL "must fail: SDRAM answers 10 ns late" SLOWER=10
run FAIL "must fail: 100 MB/s of video"       LOAD=100
bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done
[ $bad = 0 ] && echo "All as expected." || echo "Something is wrong, see above."
exit $bad
