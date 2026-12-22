#!/usr/bin/env bash
# Negative tests for the S3 checks themselves: each check must reject a
# known-bad input and accept a known-good one (BUGS.md B-0007, B-0008).
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL selftest: $1" >&2; exit 1; }

# An indented anonymous flip-flop must be rejected; an anonymous
# combinational `always @*` target must not count.
cat > "$tmp/anon.v" <<'V'
module m;
    reg [3:0] _12;
    reg [3:0] _13;
    always @(posedge c) begin
        _12 <= x;
    end
    always @* begin
        case (s)
        0:
            _13 <= y;
        endcase
    end
endmodule
V
./check_names.sh "$tmp/anon.v" > /dev/null 2>&1 && fail "check_names accepted an anonymous flip-flop"
sed 's/_12/count/g' "$tmp/anon.v" > "$tmp/named.v"
./check_names.sh "$tmp/named.v" > /dev/null 2>&1 || fail "check_names rejected a combinational case mux"

# The BRAM check must reject a count mismatch.
printf 'Info: \t        ICESTORM_LC:   10/ 1280\nInfo: \t        ICESTORM_RAM:    9/   16\n' > "$tmp/nextpnr.log"
./check_resources.sh "$tmp/nextpnr.log" 10 > /dev/null 2>&1 && fail "check_resources accepted 9 BRAMs for 10"
./check_resources.sh "$tmp/nextpnr.log" 9 > /dev/null 2>&1 || fail "check_resources rejected a match"
./check_resources.sh "$tmp/nextpnr.log" 9 9 > /dev/null 2>&1 && fail "check_resources accepted 10 LCs for a budget of 9"
./check_resources.sh "$tmp/nextpnr.log" 9 10 > /dev/null 2>&1 || fail "check_resources rejected 10 LCs for a budget of 10"

# The ASCII check must reject a non-ASCII commit message.
printf 'caf\xc3\xa9\n' > "$tmp/msg"
./check_ascii.sh --message "$tmp/msg" > /dev/null 2>&1 && fail "check_ascii accepted a non-ASCII message"

# GitHub text policy (agent hooks): non-ASCII issue text is denied,
# English is allowed, unrelated commands are out of scope.
policy=./hooks/github-text-ascii-policy.sh
printf '%s' '{"tool_name":"mcp__github__issue_write","tool_input":{"title":"\u5272\u308a\u8fbc\u307f"}}' \
  | $policy > /dev/null && fail "github policy accepted a non-ASCII issue title"
printf '%s' '{"tool_name":"mcp__github__issue_write","tool_input":{"title":"Interrupts"}}' \
  | $policy > /dev/null || fail "github policy rejected an English issue"
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"gh issue create --title \u5272"}}' \
  | $policy > /dev/null && fail "github policy accepted gh issue create with non-ASCII"
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"echo \u5272"}}' \
  | $policy > /dev/null || fail "github policy blocked an unrelated command"

# The toolchain check must reject tools that are not the pinned ones.
PATH=/usr/bin:/bin ./toolchain.sh check > /dev/null 2>&1 && fail "toolchain check accepted an unpinned PATH"


# The seed retry (#45): a fake nextpnr that meets timing only with the
# seeds in $PASS, fails timing otherwise, and errors outright with ERR=1.
cat > "$tmp/fake_pnr" <<'S'
#!/usr/bin/env bash
seed=default log= out=
while [ $# -gt 0 ]; do
  case $1 in
    --seed) seed=$2; shift ;;
    -l) log=$2; shift ;;
    --textcfg) out=$2; shift ;;
  esac
  shift
done
if [ -n "${ERR:-}" ]; then echo "ERROR: bad json" > "$log"; exit 1; fi
case " ${SLOW:-} " in
  *" $seed "*) echo "Info: Max frequency for clock 'c': 52.00 MHz (PASS at 50.00 MHz)" > "$log"; exec sleep 30 ;;
esac
case " $PASS " in
  *" $seed "*) echo "Info: Max frequency for clock 'c': 51.00 MHz (PASS at 50.00 MHz)" > "$log"; echo "$seed" > "$out"; exit 0 ;;
esac
echo "ERROR: Max frequency for clock 'c': 47.00 MHz (FAIL at 50.00 MHz)" > "$log"
exit 1
S
chmod +x "$tmp/fake_pnr"
mkdir -p "$tmp/b"
seeds() { ./pnr_seeds.sh "$tmp/b" --textcfg "$tmp/b/top.config" "$tmp/fake_pnr" 2> /dev/null; }
PASS=default seeds || fail "pnr_seeds rejected a passing default seed"
[ "$(cat "$tmp/b/pnr_seed.txt")" = default ] || fail "pnr_seeds did not record the default seed"
PASS="3 4" seeds || fail "pnr_seeds did not retry the seeds"
[ "$(cat "$tmp/b/pnr_seed.txt")" = 3 ] || fail "pnr_seeds did not keep the first passing seed"
[ "$(cat "$tmp/b/top.config")" = 3 ] || fail "pnr_seeds kept another seed's output"
PASS=9 seeds && fail "pnr_seeds accepted a build where no seed meets timing"
ERR=1 PASS=default seeds && fail "pnr_seeds accepted a nextpnr error"
PASS=4 PNR_SEED=4 seeds || fail "pnr_seeds rejected PNR_SEED"
[ "$(cat "$tmp/b/pnr_seed.txt")" = 4 ] || fail "pnr_seeds did not record PNR_SEED"
PASS=default PNR_SEED=4 seeds && fail "pnr_seeds fell back from a failing PNR_SEED"
# #63: a run past PNR_TIMEOUT did not converge; the next seed is tried, its
# log is not left as nextpnr.log, and under PNR_SEED it fails.
PNR_TIMEOUT=1 SLOW=default PASS="default 2" seeds || fail "pnr_seeds did not move on from a run that did not converge"
[ "$(cat "$tmp/b/pnr_seed.txt")" = 2 ] || fail "pnr_seeds kept a run that did not converge"
PNR_TIMEOUT=1 SLOW="default 1 2 3 4 5" PASS=default seeds && fail "pnr_seeds accepted a build where no seed converged"
[ -e "$tmp/b/nextpnr.log" ] && fail "pnr_seeds left a timed-out run's nextpnr.log"
[ -f "$tmp/b/nextpnr.timeout.log" ] || fail "pnr_seeds dropped the timed-out run's log"
PNR_TIMEOUT=1 SLOW=4 PASS=4 PNR_SEED=4 seeds && fail "pnr_seeds accepted a PNR_SEED run that did not converge"

# fmax_seed (#59): a run that exceeds FMAX_SEED_TIMEOUT is recorded as not
# converged and exits 0; a routed run records "routed"; a nextpnr error fails.
cat > "$tmp/slow_pnr" <<'S'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case $1 in -l) log=$2; shift ;; esac; shift; done
echo "Info: Max frequency for clock 'c': 40.00 MHz (FAIL at 50.00 MHz)" > "$log"
[ -n "${ERR:-}" ] && exit 1
[ -n "${FAST:-}" ] && exit 0
exec sleep 30
S
chmod +x "$tmp/slow_pnr"
mkdir -p "$tmp/f"
fseed() { FMAX_SEED_TIMEOUT=1 ./fmax_seed.sh "$tmp/f" 7 --textcfg "$tmp/slow_pnr" 2> /dev/null; }
fseed || fail "fmax_seed failed on a run that did not converge"
[ "$(cat "$tmp/f/seed7/result")" = "timeout 1" ] || fail "fmax_seed did not record the timeout"
[ -e "$tmp/f/seed7/nextpnr.log" ] && fail "fmax_seed left a timed-out run's nextpnr.log to be read as an fmax"
[ -f "$tmp/f/seed7/nextpnr.timeout.log" ] || fail "fmax_seed dropped the timed-out run's log"
FAST=1 fseed || fail "fmax_seed rejected a routed run"
[ "$(cat "$tmp/f/seed7/result")" = routed ] || fail "fmax_seed did not record a routed run"
[ -f "$tmp/f/seed7/nextpnr.log" ] || fail "fmax_seed lost a routed run's log"
ERR=1 fseed && fail "fmax_seed accepted a nextpnr error"

# soc_i9 resource budgets (#60): each configuration's measured LUT count
# fits its MAX_LC and its DP16KD count is its EXPECT_BRAM (#58). The
# control: the HARTS=2 FB=1 measurement against the HARTS=2 budget fails.
budget() { # budget LUT BRAM MAKEARGS...: the measurement fits the budget
  local lut=$1 bram=$2 l; shift 2
  l=$(make -s --no-print-directory -C ../designs/soc_i9 "$@" limits)
  printf 'Info: \t        TRELLIS_COMB: %s/43848\nInfo: \t              DP16KD: %s/108\n' "$lut" "$bram" > "$tmp/soc.log"
  ./check_resources.sh "$tmp/soc.log" "$(echo "$l" | sed -E 's/.*EXPECT_BRAM=([0-9]+).*/\1/')" \
    "$(echo "$l" | sed -E 's/.*MAX_LC=([0-9]+).*/\1/')" > /dev/null 2>&1
}
budget 15254 18 HARTS=2 || fail "soc_i9 HARTS=2 budget rejects its measurement"
budget 16881 94 HARTS=2 FB=1 || fail "soc_i9 HARTS=2 FB=1 budget rejects its measurement (#60)"
budget 10618 94 FB=1 || fail "soc_i9 FB=1 budget rejects its measurement"
budget 16881 94 HARTS=2 && fail "soc_i9 HARTS=2 budget accepted the HARTS=2 FB=1 measurement"

# The smoke's wall-clock budget (takibi #1984): an overrun fails by name and
# kills the whole group (a background child too); a run in time passes with
# its elapsed time and keeps the command's status.
./time_budget.sh 1 slow sh -c 'sleep 30 & sleep 30' > /dev/null 2> "$tmp/tb.err" && fail "time_budget accepted an overrun"
grep -q '^slow: over budget: killed after' "$tmp/tb.err" || fail "time_budget overrun not named: $(cat "$tmp/tb.err")"
./time_budget.sh 5 fast true | grep -q '^fast: 0 s of the 5 s budget' || fail "time_budget did not report a run in time"
./time_budget.sh 5 fast false > /dev/null && fail "time_budget hid the command's failure"

# mk [VAR=VALUE...] -- ARG...: make at the root with only these settings, not
# the overrides the caller gave its own make (they arrive in MAKEFLAGS).
mk() {
  local e=()
  while [ "$1" != -- ]; do e+=("$1"); shift; done
  shift
  env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL -u TAKIBI_VCPU_LEASE_RUN -u HOST_CPUS \
    -u SMOKE_VCPUS -u SMOKE_BUDGET_SECS -u FORMAL_VCPUS -u FMAX_JOBS \
    -u CDC_SIM_JOBS -u CDC_SIM_SEEDS -u DVI_X2_SIM_SEEDS \
    "${e[@]}" make -s --no-print-directory -C .. "$@"
}

# takibi #1985: under TAKIBI_VCPU_LEASE_RUN the full formal-rv32 matrix holds
# FORMAL_VCPUS of takibi's vCPU lease and runs exactly that many solvers.
# echo stands in for the lease runner and prints the command it was given.
lease_line=$(mk TAKIBI_VCPU_LEASE_RUN=echo -- formal-rv32 MAKE=: FORMAL_VCPUS=7)
case $lease_line in
  "7 env JOBS=7 : "*) ;;
  *) fail "formal-rv32 does not run under TAKIBI_VCPU_LEASE_RUN with JOBS fixed: $lease_line" ;;
esac
plain_line=$(mk -- -n formal-rv32 MAKE=:)
case $plain_line in
  ": "*) ;;
  *) fail "formal-rv32 without TAKIBI_VCPU_LEASE_RUN is not the plain matrix: $plain_line" ;;
esac

# takibi #1991: under TAKIBI_VCPU_LEASE_RUN make ci's other many-core steps
# (cdc-sim, dvi-x2-sim) and fmax-seeds hold the vCPU lease with a fixed job
# count, and every lease degrades to min(12, HOST_CPUS/2) so a host with fewer
# than 24 CPUs is not refused (the worker cap is half the budget).
has() { # has LINES LINE WHAT: LINE is one of LINES
  grep -qxF -- "$2" <<<"$1" || fail "$3: $1"
}
cdc="sh ip/fb/sim/cdc_sim.sh build/cdc_sim 256"
x2="sh ip/dvi/sim/x2_sim.sh build/dvi_x2_sim 64"
# fmax-seeds' recipe calls $(MAKE), which make -n still runs, so its xargs
# command is read from the variable the recipe uses (--eval, nothing runs).
grep -q '^	  $(FMAX_XARGS) -L 1 ' ../Makefile || fail "fmax-seeds does not run its seeds through FMAX_XARGS"
show='selftest-fmax-xargs: ; @echo "$(FMAX_XARGS)"'
for row in 64:12:5:10 8:4:4:2 1:1:1:1; do # HOST_CPUS:lease:fmax jobs:smoke pool
  IFS=: read -r h n f p <<<"$row"
  l=$(mk TAKIBI_VCPU_LEASE_RUN=lease HOST_CPUS="$h" -- -n cdc-sim dvi-x2-sim)
  has "$l" "lease $n $cdc $n" "cdc-sim on $h CPUs does not lease $n vCPUs for $n jobs"
  has "$l" "lease $n $x2 $n" "dvi-x2-sim on $h CPUs does not lease $n vCPUs for $n jobs"
  l=$(mk TAKIBI_VCPU_LEASE_RUN=lease HOST_CPUS="$h" -- --eval "$show" selftest-fmax-xargs)
  has "$l" "lease $f xargs -P $f" "fmax-seeds on $h CPUs does not lease $f vCPUs for $f jobs"
  l=$(mk TAKIBI_VCPU_LEASE_RUN=echo HOST_CPUS="$h" -- formal-rv32-smoke MAKE=:)
  has "$l" "$n scripts/time_budget.sh 300 formal-rv32-smoke : --no-print-directory -C formal -j3 SMOKE_JOBS=$p rv32-rv32p-smoke rv32-negative rv32p-negative" \
    "formal-rv32-smoke on $h CPUs does not lease $n vCPUs for a pool of $p"
  l=$(mk TAKIBI_VCPU_LEASE_RUN=echo HOST_CPUS="$h" -- formal-rv32 MAKE=:)
  case $l in
    "$n env JOBS=$n : "*) ;;
    *) fail "formal-rv32 on $h CPUs does not lease $n vCPUs for $n jobs: $l" ;;
  esac
done
# Without the variable nothing is leased.
l=$(mk HOST_CPUS=64 -- -n cdc-sim dvi-x2-sim)
has "$l" "$cdc 64" "cdc-sim without TAKIBI_VCPU_LEASE_RUN is not the plain run"
has "$l" "$x2 64" "dvi-x2-sim without TAKIBI_VCPU_LEASE_RUN is not the plain run"
l=$(mk HOST_CPUS=64 -- --eval "$show" selftest-fmax-xargs)
has "$l" "xargs -P 5" "fmax-seeds without TAKIBI_VCPU_LEASE_RUN is not the plain run"

# B-0078: uart_capture.sh times a program that starts before its loader
# exits. A pty stands in for the board: START 0.3 s after the loader begins,
# END 1.5 s later, and the loader exits 1 s after it began.
python3 - ./uart_capture.sh <<'EOF' || fail "uart_capture.sh does not time from START's arrival"
import os, pty, subprocess, sys, tempfile, threading, time, tty
master, slave = pty.openpty()
tty.setraw(slave)
def board():
    time.sleep(0.3)
    os.write(master, b"\0start\n")
    time.sleep(1.5)
    os.write(master, b"end\n")
with tempfile.TemporaryDirectory() as d:
    def run(*command):
        return subprocess.run(
            ["bash", sys.argv[1], os.ttyname(slave), d + "/log", "10", "start", "end", "--", *command],
            env={**os.environ, "FPGA_I9_LEASE_HELD": "1"}, capture_output=True, text=True)
    t = threading.Thread(target=board)
    t.start()
    r = run("sleep", "1")
    t.join()
    if r.returncode != 0 or not 1.3 <= float(r.stdout) <= 1.9:
        sys.exit(f"exit {r.returncode}, time {r.stdout!r} for 1.5 s: {r.stderr}")
    if run("false").returncode == 0:
        sys.exit("a failed loader was accepted")
EOF

echo "OK: check self-tests"
