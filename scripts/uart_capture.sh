#!/usr/bin/env bash
# Load a program and capture its UART output until a line appears (#75).
#
#   uart_capture.sh TTY LOG TIMEOUT START END -- COMMAND...
#
# Opens TTY at 115200 baud before running COMMAND (the board prints once,
# right after the load), writes everything received to LOG and waits up to
# TIMEOUT seconds after the load for a line matching the extended regex END.
# Prints the host's wall-clock seconds between the first match of START and
# of END (0.02 s polling), an independent check of the board's own time.
# It polls while COMMAND still runs: the program starts when the FPGA is
# configured, and a loader that exits late would hide the first line's
# arrival and shorten the time (B-0078).
# The line is low while the FPGA is reconfigured, which arrives as a NUL
# byte before the first line (B-0075): do not anchor START with ^.
# The caller holds the host's fpga-i9 lease and says so with
# FPGA_I9_LEASE_HELD=1, as for scripts/hdmi_capture.sh.
set -euo pipefail
[ $# -ge 7 ] && [ "$6" = -- ] || { sed -n '2,5p' "$0" >&2; exit 2; }
tty=$1 log=$2 timeout=$3 start=$4 end=$5
shift 6
[ "${FPGA_I9_LEASE_HELD:-}" = 1 ] ||
  { echo "FAIL uart-capture: hold the fpga-i9 lease and set FPGA_I9_LEASE_HELD=1" >&2; exit 1; }
[ -e "$tty" ] || { echo "FAIL uart-capture: no serial port $tty" >&2; exit 1; }
stty -F "$tty" 115200 raw -echo -crtscts
cat "$tty" >"$log" &
reader=$!
trap 'kill $reader 2>/dev/null || true' EXIT
"$@" >&2 &
loader=$!
deadline= t0=
while [ -z "$deadline" ] || [ $SECONDS -le "$deadline" ]; do
  if [ -z "$deadline" ] && ! kill -0 "$loader" 2>/dev/null; then
    wait "$loader" || { echo "FAIL uart-capture: '$1' failed" >&2; exit 1; }
    deadline=$((SECONDS + timeout))
  fi
  now=$(date +%s.%N)
  if [ -z "$t0" ] && grep -aqE "$start" "$log"; then t0=$now; fi
  if [ -n "$deadline" ] && grep -aqE "$end" "$log"; then
    awk -v a="${t0:-$now}" -v b="$now" 'BEGIN { printf "%.2f\n", b - a }'
    sleep 1 # what follows the END line
    exit 0
  fi
  sleep 0.02
done
echo "FAIL uart-capture: no line matching '$end' within ${timeout}s, $(wc -c <"$log") bytes in $log" >&2
exit 1
