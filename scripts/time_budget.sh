#!/usr/bin/env bash
# time_budget.sh SECS NAME COMMAND [ARG...] -- run COMMAND with a wall-clock
# bound (takibi #1984). Prints "NAME: <n> s of the SECS s budget" and
# returns COMMAND's status when it ends in time; otherwise kills its whole
# process group (timeout(1) runs it in a group of its own, so the solvers
# under make and xargs go too) and fails with
# "NAME: over budget: killed after SECS s". The budget is fixed by the caller;
# an overrun is a red make ci, never a slower green one.
set -uo pipefail
if [ "$#" -lt 3 ]; then
  echo "usage: $0 SECS NAME COMMAND [ARG...]" >&2
  exit 2
fi
secs=$1 name=$2
shift 2
case "$secs" in ''|*[!0-9]*|0) echo "$0: budget must be a positive number of seconds, got '$secs'" >&2; exit 2;; esac
start=$(date +%s)
timeout --kill-after=10 "$secs" "$@"
rc=$?
elapsed=$(( $(date +%s) - start ))
if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
  echo "$name: over budget: killed after $elapsed s (budget $secs s)" >&2
  exit 1
fi
echo "$name: $elapsed s of the $secs s budget (load average $(cut -d' ' -f1-3 /proc/loadavg))"
exit "$rc"
