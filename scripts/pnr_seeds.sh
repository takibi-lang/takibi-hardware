#!/usr/bin/env bash
# pnr_seeds.sh BUILD OUTFLAG OUT PNR...: place and route BUILD/top.json
# into OUT (OUTFLAG is --textcfg or --asc) with the nextpnr command PNR...,
# logging to BUILD/nextpnr.log (issue #45) and writing nextpnr's timing
# report of the kept placement to BUILD/report.json (make cdc-timing, #46).
#
# The shipped bitstream must meet timing, and whether one placement does
# is seed noise on the tight designs: when the default seed misses timing
# ("FAIL at"), the seeds of SEEDS (default "1 2 3 4 5", the fmax list of
# takibi#1692) are tried in order and the first one that meets timing is
# kept. Any other nextpnr error fails at once; no passing seed fails.
# The choice is recorded in BUILD/pnr_seed.txt ("default" or the seed);
# PNR_SEED=<n> places with that seed only, to reproduce a build.
#
# Each run is bounded by PNR_TIMEOUT seconds (default 3600, as
# FMAX_SEED_TIMEOUT; issue #63). A run that hits the bound did not
# converge: its partial log is kept as BUILD/nextpnr.timeout.log and the
# next seed is tried, as for a timing miss; under PNR_SEED it fails.
set -u
. "$(dirname "$0")/pnr_bounded.sh"
build=$1 outflag=$2 out=$3
shift 3
log=$build/nextpnr.log
record=$build/pnr_seed.txt
rm -f "$record"

run() { # run [seed]: 0 meets timing, 1 misses it, 2 another error
  local seed_args=()
  [ $# -gt 0 ] && seed_args=(--seed "$1")
  pnr_bounded "${PNR_TIMEOUT:-3600}" "$log" \
    "${pnr[@]}" "${seed_args[@]}" -l "$log" --report "$build/report.json" --json "$build/top.json" "$outflag" "$out"
  case $? in
    0) return 0 ;;
    124) echo "pnr_seeds: seed ${1:-default} did not converge within ${PNR_TIMEOUT:-3600}s" >&2
         return 1 ;;
  esac
  if grep -q "FAIL at" "$log"; then return 1; fi
  return 2
}

pnr=("$@")
if [ -n "${PNR_SEED:-}" ]; then
  run "$PNR_SEED" || exit 1
  echo "$PNR_SEED" >"$record"
  exit 0
fi
run
case $? in
  0) echo default >"$record"; exit 0 ;;
  2) exit 1 ;;
esac
for s in ${SEEDS:-1 2 3 4 5}; do
  echo "pnr_seeds: the default seed misses timing; trying seed $s" >&2
  run "$s"
  case $? in
    0) echo "$s" >"$record"; echo "pnr_seeds: seed $s meets timing (recorded in $record)" >&2; exit 0 ;;
    2) exit 1 ;;
  esac
done
echo "pnr_seeds: no seed of '${SEEDS:-1 2 3 4 5}' meets timing" >&2
exit 1
