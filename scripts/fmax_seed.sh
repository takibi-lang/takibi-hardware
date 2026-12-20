#!/usr/bin/env bash
# fmax_seed.sh BUILD SEED OUTFLAG PNR...: place and route BUILD/top.json
# again with nextpnr seed SEED into BUILD/seed<SEED>/ (OUTFLAG is
# --textcfg or --asc), for `make fmax-seeds` (takibi#1692).
#
# Each run is bounded by FMAX_SEED_TIMEOUT seconds (default 3600; issue
# #59: a soc_i9 HARTS=2 seed routed for about 3 h without converging and
# had to be killed by hand). A run that hits the bound is a result, not
# an error: BUILD/seed<SEED>/result says "timeout <seconds>", its partial
# log is kept as nextpnr.timeout.log (never nextpnr.log, whose placement
# estimates would read as an fmax), and the script exits 0. A finished
# run writes "routed"; any other nextpnr error exits 1.
set -u
. "$(dirname "$0")/pnr_bounded.sh"
build=$1 seed=$2 outflag=$3
shift 3
limit=${FMAX_SEED_TIMEOUT:-3600}
dir=$build/seed$seed
mkdir -p "$dir"
rm -f "$dir/result" "$dir/nextpnr.log"
# The nextpnr arguments without seed and paths, which takibi records
# with the fmax table (takibi#1692).
printf '%s\n' "$*" >"$dir/pnr-args"
ext=config
[ "$outflag" = --asc ] && ext=asc
pnr_bounded "$limit" "$dir/nextpnr.log" "$@" --timing-allow-fail --seed "$seed" \
  -l "$dir/nextpnr.log" --json "$build/top.json" "$outflag" "$dir/top.$ext"
status=$?
case $status in
  0) echo routed >"$dir/result"; exit 0 ;;
  124)
    echo "timeout $limit" >"$dir/result"
    echo "fmax-seed: $build seed $seed did not converge within ${limit}s (result: $dir/result)" >&2
    exit 0 ;;
esac
echo "fmax-seed: nextpnr failed with status $status ($dir/nextpnr.log)" >&2
exit 1
