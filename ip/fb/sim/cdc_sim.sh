#!/bin/sh
# cdc-sim (#46 slice 3): the framebuffer's clock-domain crossings in an
# asynchronous Icarus bench (tb_cdc.v) over many seeds, after its planted
# faults are shown to fail for the rule each names. Run from the
# repository root by `make cdc-sim`; the tally and the verdict are
# fb_sim.exe cdc-tally (the controls table is there).
#
#   cdc_sim.sh BUILD SEEDS JOBS
set -eu
B=$1
SEEDS=$2
JOBS=$3
FB=_build/default/ip/fb/sim/fb_sim.exe
CDC=_build/default/ip/cdc/bin/cdc_check.exe
rm -rf "$B"
mkdir -p "$B"

# fb_top on its own: the pixel and bit clocks come from one PLL, the bus
# and the resets are synchronous to the clocks that capture them (in
# Soc_top the bus is on the SoC clock and every reset is synchronised)
CDC_BLOCK="--related pixel_clock,bit_clock"
for p in clear pixel_clear bit_clear mem_read mem_write reg_read reg_write addr wdata wmask; do
  CDC_BLOCK="$CDC_BLOCK --io-sync $p"
done

# sim NAME MUTATION|- DEFINES PLUSARGS: build and run every seed
sim() {
  d=$B/sim/$1
  mkdir -p "$d/log"
  if [ "$2" = - ]; then
    $FB verilog --test-mode > "$d/fb_top.v"
  else
    $FB verilog --test-mode --mutation "$2" > "$d/fb_top.v"
  fi
  iverilog -g2012 $3 -o "$d/tb.vvp" ip/fb/sim/tb_cdc.v "$d/fb_top.v"
  echo "== sim $1: $SEEDS seeds"
  seq 1 "$SEEDS" | xargs -P "$JOBS" -I{} sh -c "vvp -n '$d/tb.vvp' +seed={} $4 > '$d/log/{}.txt' 2>&1 || true"
}

# structural NAME MUTATION|-: synthesise and run cdc_check
structural() {
  d=$B/struct/$1
  mkdir -p "$d"
  if [ "$2" = - ]; then
    $FB verilog --test-mode > "$d/fb_top.v"
  else
    $FB verilog --test-mode --mutation "$2" > "$d/fb_top.v"
  fi
  echo "== structural $1"
  yosys -q -p "synth_ecp5 -top fb_top -json $d/top.json" "$d/fb_top.v"
  $CDC "$d/top.json" --allow-test-build $CDC_BLOCK > "$d/report.txt" || true
}

sim baseline - "" ""
structural baseline -
# a test build is refused without --allow-test-build
if $CDC "$B/struct/baseline/top.json" $CDC_BLOCK > "$B/struct/refusal.txt"; then
  echo "FAIL cdc-sim: cdc_check accepted a test build"
  exit 1
fi
for m in req_one_stage vblank_one_ff vblank_from_comparator raw_copy_ack; do
  structural "$m" "$m"
done
for m in binary_frame snap_misses_write; do
  sim "$m" "$m" "" ""
done
sim no_ack_wait no_ack_wait "-DNO_ACK_WAIT" ""
sim snap_always snap_always "-DSNAP_ALWAYS" ""
sim live_shadow live_shadow "-DLIVE_SHADOW" ""
sim raw_reset - "" "+raw_reset"
$FB cdc-tally "$B" "$SEEDS"
