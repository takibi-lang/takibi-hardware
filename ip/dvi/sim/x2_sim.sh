#!/bin/sh
# dvi-x2-sim (#48): Dvi_tx_x2's clock crossing in the asynchronous Icarus
# bench tb_dvi_x2.v over many seeds, after its planted faults fail:
#   binary_pointer  every seed must fail the gray-counter rule;
#   stale_head      every seed must fail the data rule;
#   no_sync         cdc_check must reject it (structural), while the
#                   baseline passes cdc_check.
# Run from the repository root by `make dvi-x2-sim`.
#
#   x2_sim.sh BUILD SEEDS JOBS
set -eu
B=$1
SEEDS=$2
JOBS=$3
GEN=_build/default/ip/dvi/sim/dvi_sim.exe
CDC=_build/default/ip/cdc/bin/cdc_check.exe
rm -rf "$B"
mkdir -p "$B"
fail() { echo "FAIL dvi-x2-sim: $*"; exit 1; }

# the block on its own: its clears and the enable are synchronous inputs
CDC_BLOCK="--io-sync pixel_clear --io-sync sclk_clear --io-sync pixel_enable"

# verilog NAME MUTATION|-
verilog() {
  mkdir -p "$B/$1"
  if [ "$2" = - ]; then $GEN verilog > "$B/$1/top.v"; else $GEN verilog --mutation "$2" > "$B/$1/top.v"; fi
}

# sim NAME: every seed, one log line each
sim() {
  iverilog -g2012 -o "$B/$1/tb.vvp" ip/dvi/sim/tb_dvi_x2.v "$B/$1/top.v"
  seq 1 "$SEEDS" | xargs -P "$JOBS" -I{} sh -c "vvp -n '$B/$1/tb.vvp' +seed={} > '$B/$1/{}.log' 2>&1 || true"
}

# structural NAME: synthesise and run cdc_check; its exit status
structural() {
  yosys -q -p "synth_ecp5 -top dvi_x2_top -json $B/$1/top.json" "$B/$1/top.v"
  $CDC "$B/$1/top.json" $CDC_BLOCK > "$B/$1/cdc.txt"
}

verilog baseline -
verilog binary_pointer binary_pointer
verilog no_sync no_sync
verilog stale_head stale_head

echo "== control binary_pointer: $SEEDS seeds"
sim binary_pointer
caught=$(grep -l "FAIL gray-counter" "$B"/binary_pointer/*.log | wc -l)
echo "binary_pointer: caught by gray-counter in $caught/$SEEDS seeds"
[ "$caught" -eq "$SEEDS" ] || fail "binary_pointer escaped the bench"

echo "== control stale_head: $SEEDS seeds"
sim stale_head
caught=$(grep -l "FAIL data" "$B"/stale_head/*.log | wc -l)
echo "stale_head: caught by data in $caught/$SEEDS seeds"
[ "$caught" -eq "$SEEDS" ] || fail "stale_head escaped the bench"

echo "== control no_sync: cdc_check"
if structural no_sync; then fail "cdc_check accepted no_sync"; fi
grep -m2 "unsynchronised" "$B/no_sync/cdc.txt" || true; tail -1 "$B/no_sync/cdc.txt"

echo "== baseline: cdc_check"
structural baseline || { cat "$B/baseline/cdc.txt"; fail "cdc_check rejected the baseline"; }
tail -1 "$B/baseline/cdc.txt"

echo "== baseline: $SEEDS seeds"
sim baseline
passed=$(grep -l "^PASS seed" "$B"/baseline/*.log | wc -l)
metas=$(grep -h "^PASS seed" "$B"/baseline/*.log | awk '$6 > 0' | wc -l)
grep -h "^FAIL" "$B"/baseline/*.log | head -5
echo "baseline: $passed/$SEEDS seeds passed, $metas with synchroniser samples near an edge"
[ "$passed" -eq "$SEEDS" ] || fail "baseline failed"
[ "$metas" -gt 0 ] || fail "no seed exercised the synchroniser's random resolution"
echo "PASS dvi-x2-sim"
