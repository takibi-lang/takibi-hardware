#!/usr/bin/env bash
# Fetch CoreMark (eembc/coremark) at a pinned commit into build/src and
# check the benchmark files against SHA256SUMS, on every call: the run rules
# forbid changing them. Nothing of it is committed here (Apache 2.0 plus
# EEMBC's CoreMark Acceptable Use Agreement, build/src/LICENSE.md).
set -euo pipefail
cd "$(dirname "$0")"
d=build/src
commit=96a71e474305e2ba177bcc5427a46f5429582bc8
mkdir -p "$d"
# -d "$d/.git": without it git would answer for this repository.
if [ ! -d "$d/.git" ] || [ "$(git -C "$d" rev-parse -q --verify HEAD)" != "$commit" ]; then
  git init -q "$d"
  git -C "$d" fetch -q --depth 1 https://github.com/eembc/coremark.git "$commit"
  git -C "$d" -c advice.detachedHead=false checkout -q FETCH_HEAD
fi
sums=$PWD/SHA256SUMS
(cd "$d" && sha256sum --quiet --strict -c "$sums") ||
  { echo "FAIL coremark: $d is not the pinned, unmodified CoreMark source" >&2; exit 1; }
