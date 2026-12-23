#!/bin/bash
# Simulates the DMA engine and the PSRAM with many different delays: FPGA pins out
# and in, and the PSRAM itself. Needs Icarus Verilog.
cd "$(dirname "$0")/.." || exit 1
IVERILOG=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
one() {
    f="$t/$BASHPID"; par=(); for a; do par+=("-Ptb_psram.$a"); done
    $IVERILOG -g2012 -s tb_psram -o "$f" "${par[@]}" sim/tb_psram.v sim/psram.v psram_dma.v block_ram.v || exit 1
    out=$($VVP "$f" | grep -vE 'finish| us$' | tail -1)
    [ "${out%%:*}" = PASS ] && r=ok || r=WRONG
    printf '%-6s %-52s %s\n' "$r" "$*" "$out"; [ $r = ok ]
}
max=$(nproc); [ "$max" -gt 8 ] && max=8
bad=0; n=0
run() { [ $n -ge "$max" ] && { wait -n || bad=1; n=$((n - 1)); }; one "$@" & n=$((n + 1)); }
seed=0
for out in 1.0 3.0 5.0 7.0 9.0; do for in in 1.0 3.3 5.7 8.0; do for ck in 1.0 3.0 5.0 7.0; do
    seed=$((seed + 1)); skew=$([ $((seed % 2)) = 0 ] && echo 0.8 || echo -0.8)
    run D_OUT=$out D_IN=$in TCKD=$ck SKEW=$skew SEED=$seed RUNS=24
done; done; done
run RUNS=400 SEED=816
run DEAD=1
while [ $n -gt 0 ]; do wait -n || bad=1; n=$((n - 1)); done
[ $bad = 0 ] && echo "All as expected." || echo "Something is wrong, see above."
exit $bad
