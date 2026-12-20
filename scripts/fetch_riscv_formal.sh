#!/usr/bin/env bash
# Check out the riscv-formal commit pinned in formal/riscv-formal.lock and
# print its directory: $TAKIBI_HARDWARE_HOME/downloads/riscv-formal-<commit>
# (default home ~/.takibi-hardware). Fetched once by commit (no hand
# installs); a checkout at another commit or with local changes is refused.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
lock=$root/formal/riscv-formal.lock
url=$(sed -n 's/^URL=//p' "$lock")
commit=$(sed -n 's/^COMMIT=//p' "$lock")
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "fetch_riscv_formal: COMMIT $commit is not a full hash" >&2; exit 1; }
home=${TAKIBI_HARDWARE_HOME:-$HOME/.takibi-hardware}
downloads=$home/downloads
dir=$downloads/riscv-formal-$commit
mkdir -p "$downloads"
exec 9>"$downloads/.riscv-formal.lock"
flock 9
if [ ! -d "$dir/.git" ]; then
  echo "fetch_riscv_formal: fetching $url $commit" >&2
  tmp=$(mktemp -d "$downloads/.riscv-formal.XXXXXX")
  git -C "$tmp" init -q
  git -C "$tmp" fetch -q --depth 1 "$url" "$commit"
  git -C "$tmp" -c advice.detachedHead=false checkout -q FETCH_HEAD
  mv "$tmp" "$dir"
fi
head=$(git -C "$dir" rev-parse HEAD)
[ "$head" = "$commit" ] || { echo "fetch_riscv_formal: $dir is at $head, the lock says $commit" >&2; exit 1; }
[ -z "$(git -C "$dir" status --porcelain)" ] || { echo "fetch_riscv_formal: $dir has local changes" >&2; exit 1; }
echo "$dir"
