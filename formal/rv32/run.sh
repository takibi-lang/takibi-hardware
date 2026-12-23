#!/usr/bin/env bash
# riscv-formal on the RV32I core (takibi #1690, stage 1). Called by
# formal/Makefile; needs yosys, sby and yices on PATH (the pinned OSS CAD
# Suite: scripts/with-toolchain.sh pinned).
#
#   run.sh VERILOG DIR [CHECK...]
#
# Copies the pinned riscv-formal (scripts/fetch_riscv_formal.sh) checks and
# instruction models into DIR, adds this core as cores/takibi_rv32
# (checks.cfg, wrapper.sv, VERILOG), generates the checks and runs them
# (all, or the named ones such as insn_sub_ch0, or shell patterns such as
# 'insn_*', each naming at least one check; -CHECK takes one out of those
# again and must name one of them) in parallel, JOBS at a time
# (default: the number of CPUs). Prints one line per check and exits 0 only
# if every check passed. The generated .sby files say "expect pass,fail",
# so sby exits 0 on a failed proof too: the verdict is its DONE line.
# RVFI_CORE_DIR names the directory of checks.cfg and wrapper.sv
# (default formal/rv32; formal/rv32p for the pipeline, takibi #1915).
# A file <check>.cut.ys there (say liveness_ch0.cut.ys) holds Yosys commands
# for that check alone: cut points that free state the check does not need,
# each asserting that what it cuts exists (#79). With RVFI_CUTS set they run
# right after prep; without it (the full matrix) every check sees the whole
# core.
# Logs: DIR/cores/takibi_rv32/checks/<check>.log. With RVFI_POOL set it
# only prepares DIR and lists the checks (rv32/pool.sh).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
verilog=$(realpath "${1:?usage: run.sh VERILOG DIR [CHECK...]}")
dir=${2:?usage: run.sh VERILOG DIR [CHECK...]}
shift 2
rf=$("$here/../../scripts/fetch_riscv_formal.sh")
rm -rf "$dir"
mkdir -p "$dir/cores/takibi_rv32"
(cd "$rf" && git archive HEAD checks insns) | tar -x -C "$dir"
cfg=$(realpath "${RVFI_CORE_DIR:-$here}")
cp "$cfg/checks.cfg" "$cfg/wrapper.sv" "$dir/cores/takibi_rv32/"
cp "$verilog" "$dir/cores/takibi_rv32/rv32_rvfi.v"
cd "$dir/cores/takibi_rv32"
python3 -I ../../checks/genchecks.py > genchecks.log
cd checks
for cut in ${RVFI_CUTS:+"$cfg"/*.cut.ys}; do
  [ -e "$cut" ] || continue
  sby=$(basename "$cut" .cut.ys).sby
  [ -f "$sby" ] || { echo "run.sh: $cut names no check" >&2; exit 2; }
  [ "$(grep -c '^prep ' "$sby")" -eq 1 ] || { echo "run.sh: $sby has not one prep line" >&2; exit 2; }
  sed -i "/^prep /r $cut" "$sby"
done
checks=()
want=() drop=()
for p in "$@"; do
  case $p in -*) drop+=("${p#-}") ;; *) want+=("$p") ;; esac
done
[ ${#want[@]} -gt 0 ] || want=('*')
for p in "${want[@]}"; do
  m=($(compgen -G "$p.sby" | sed 's/\.sby$//' | sort)) || true
  [ ${#m[@]} -gt 0 ] || { echo "run.sh: no check $p" >&2; exit 2; }
  checks+=("${m[@]}")
done
for p in ${drop[@]+"${drop[@]}"}; do
  keep=()
  for c in "${checks[@]}"; do [ "$c" = "$p" ] || keep+=("$c"); done
  [ ${#keep[@]} -eq $((${#checks[@]} - 1)) ] || { echo "run.sh: -$p takes out no check" >&2; exit 2; }
  checks=("${keep[@]}")
done
# RVFI_POOL=FILE (takibi #1984): only prepare; append "<checks dir> <check>"
# lines to FILE for rv32/pool.sh, which runs several cores' checks in one
# pool of solver slots.
if [ -n "${RVFI_POOL:-}" ]; then
  printf "$PWD %s\n" "${checks[@]}" >> "$RVFI_POOL"
  exit 0
fi
printf '%s\n' "${checks[@]}" |
  xargs -P "${JOBS:-$(nproc)}" -I{} sh -c \
    'sby -f {}.sby > {}.log 2>&1; if grep -q "DONE (PASS" {}.log; then echo "PASS {}"; else echo "FAIL {}"; fi' |
  sort | tee summary.txt
! grep -q '^FAIL' summary.txt
