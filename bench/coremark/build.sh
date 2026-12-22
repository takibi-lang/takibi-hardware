#!/usr/bin/env bash
# Build one CoreMark image for the i9 MCU with sw/build.sh, the same
# compiler, crt0, linker script, -O2 and libc as sw/dhrystone_rv32i.bin.
#
#   build.sh OUT.bin perf|valid ITERATIONS CLOCK_MHZ [EXTRA CFLAGS...]
#
# perf uses the performance seeds (0,0,0x66), valid the validation seeds
# (0x3415,0x3415,0x66); both use 2000 bytes of data. fetch.sh runs first and
# refuses a modified CoreMark source.
set -euo pipefail
out=$(realpath -m "$1") iterations=$3 mhz=$4
cd "$(dirname "$0")"
case $2 in
  perf) run=-DPERFORMANCE_RUN=1 ;;
  valid) run=-DVALIDATION_RUN=1 ;;
  *) echo "build.sh: perf or valid, not $2" >&2; exit 2 ;;
esac
shift 4
./fetch.sh
mkdir -p "$(dirname "$out")"
cd ../../sw
port=../bench/coremark
src=$port/build/src
bash build.sh "$out" rv32im_zicsr 64 -O2 -I$src -I$port $run \
  -DTOTAL_DATA_SIZE=2000 -DITERATIONS=$iterations -DCLOCK_MHZ=$mhz "$@" -- \
  $src/core_list_join.c $src/core_main.c $src/core_matrix.c $src/core_state.c \
  $src/core_util.c $port/core_portme.c libc/string.c
