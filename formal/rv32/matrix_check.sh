#!/usr/bin/env bash
# The full matrix (make formal-rv32) must run every riscv-formal check that
# the smoke (make formal-rv32-smoke) leaves out (#79). No solver runs: run.sh
# only generates the checks and lists what each recipe would start.
#
#   matrix_check.sh [MAKEFILE]    (in formal/; default Makefile)
#
# MAKEFILE is the formal Makefile whose rv32 and rv32p recipes are listed.
# Which of the two the matrix runs is read from the top-level formal-rv32.
# Compared are the checks riscv-formal generated for each core of the smoke,
# so one that neither the smoke nor the matrix names is found too.
set -euo pipefail
makefile=${1:-Makefile}
sub() { env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL -u TAKIBI_VCPU_LEASE_RUN "$@"; }
sub make -s --no-print-directory smoke-pool
smoke=$PWD/build/smoke.pool
matrix=$(mktemp "$PWD/build/matrix.pool.XXXXXX") # run.sh appends to it
goals=$(sub make -n -C .. --no-print-directory formal-rv32 MAKE=: | tr ' ' '\n' | grep -xE 'rv32p?') ||
  { echo "FAIL: make formal-rv32 runs neither rv32 nor rv32p" >&2; exit 1; }
sub RVFI_POOL="$matrix" make -s --no-print-directory -f "$makefile" MATRIX_DIR=build/matrix $goals
listed() { awk -v d="$2" '$1 == d { print $2 }' "$1" | sort; } # LIST DIR
bad=0
for dir in $(cut -d' ' -f1 "$smoke" | sort -u); do
  core=${dir#"$PWD/build/"}
  core=${core%%_smoke/*}
  all=$(cd "$dir" && ls ./*.sby | sed 's|^\./||; s/\.sby$//' | sort)
  left=$(comm -23 <(echo "$all") <(listed "$smoke" "$dir"))
  gone=$(comm -23 <(echo "$all") <(listed "$matrix" "$PWD/build/matrix/$core/cores/takibi_rv32/checks"))
  if [ -n "$gone" ]; then
    echo "FAIL: formal-rv32 does not run these checks of $core:" $gone >&2
    bad=1
  else
    echo "OK: formal-rv32 runs the $(wc -w <<<"$left") checks of $core that the smoke leaves out:" $left
  fi
done
exit $bad
