#!/usr/bin/env bash
# riscv-formal checks of several cores in one pool (takibi #1984).
#
#   pool.sh JOBS LIST
#
# LIST holds "<checks dir> <check>" lines written by run.sh with RVFI_POOL.
# Runs them JOBS at a time, in LIST order, so the slots stay busy until the
# whole set ends (with one pool per core, the core that finished first left
# its slots idle while the other ran on: 300 s and over at host load 26).
# Prints "PASS|FAIL <dir> <check>", writes each dir's summary.txt and exits
# 0 only if every check passed.
set -euo pipefail
jobs=${1:?usage: pool.sh JOBS LIST}
list=${2:?usage: pool.sh JOBS LIST}
out=$(mktemp)
trap 'rm -f "$out"' EXIT
xargs -P "$jobs" -L 1 sh -c \
  'cd "$0" && sby -f "$1.sby" > "$1.log" 2>&1; if grep -q "DONE (PASS" "$1.log"; then echo "PASS $0 $1"; else echo "FAIL $0 $1"; fi' \
  < "$list" | tee "$out"
for d in $(cut -d' ' -f1 "$list" | sort -u); do
  awk -v d="$d" '$2 == d { print $1, $3 }' "$out" | sort > "$d/summary.txt"
done
[ "$(grep -c '^PASS' "$out")" -eq "$(wc -l < "$list")" ]
