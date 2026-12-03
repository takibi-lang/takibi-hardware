#!/usr/bin/env bash
# Build static BusyBox with soft-float musl using the pinned RISC-V GCC.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$(realpath -m "$1")
cache=${TAKIBI_HARDWARE_HOME:-$HOME/.takibi-hardware}/downloads
. "$root/toolchain/busybox.conf"
mkdir -p "$out" "$cache"

unpack() {
  local url=$1 sha=$2 archive
  archive=$cache/${url##*/}
  if [ ! -f "$archive" ]; then
    curl --fail --location --connect-timeout 15 --retry 2 --output "$archive.tmp" "$url"
    mv "$archive.tmp" "$archive"
  fi
  echo "$sha  $archive" | sha256sum -c --quiet
  tar xf "$archive" -C "$out"
}

unpack "https://musl.libc.org/releases/musl-$MUSL_VERSION.tar.gz" "$MUSL_SHA256"
unpack "https://busybox.net/downloads/busybox-$BUSYBOX_VERSION.tar.bz2" "$BUSYBOX_SHA256"
flags='-march=rv32ima_zicsr_zifencei -mabi=ilp32'
mkdir -p "$out/musl-build"
(
  cd "$out/musl-build"
  CC="riscv-none-elf-gcc $flags" "$out/musl-$MUSL_VERSION/configure" \
    --target=riscv32-linux-musl --prefix="$out/musl" \
    --enable-wrapper=gcc --disable-shared
  make -j"$(nproc)" AR=riscv-none-elf-ar RANLIB=riscv-none-elf-ranlib \
    WRAPCC_GCC=riscv-none-elf-gcc install
)

# The bare-metal GCC has static CRT objects only. Use musl's static entry
# point and the corresponding GCC CRT files, and link without libgloss.
sed -i -e 's/Scrt1\.o/crt1.o/' -e 's/crtbeginS\.o/crtbegin.o/' \
  -e 's/crtendS\.o/crtend.o/' "$out/musl/lib/musl-gcc.specs"
printf '*lib:\n-lc\n\n' >> "$out/musl/lib/musl-gcc.specs"

# Expose Linux UAPI headers without adding the hard-float libc headers.
sysroot=$(riscv32-buildroot-linux-musl-gcc -print-sysroot)
mkdir -p "$out/uapi"
for directory in linux asm asm-generic; do
  ln -sfn "$sysroot/usr/include/$directory" "$out/uapi/$directory"
done

cd "$out/busybox-$BUSYBOX_VERSION"
make allnoconfig
for option in BUSYBOX STATIC LFS INIT FEATURE_USE_INITTAB ASH ASH_JOB_CONTROL ASH_ECHO SH_IS_ASH CAT LS MOUNT; do
  sed -i "s/^# CONFIG_${option} is not set$/CONFIG_${option}=y/" .config
done
yes '' | make oldconfig || [ "${PIPESTATUS[1]}" = 0 ]
make -j"$(nproc)" CC="$out/musl/bin/musl-gcc $flags -static -D__linux__ -isystem $out/uapi" \
  AR=riscv-none-elf-ar STRIP=riscv-none-elf-strip
riscv-none-elf-strip -o "$out/busybox" busybox_unstripped

cat > "$out/inittab" <<'INITTAB'
::sysinit:/bin/mount -t proc proc /proc
ttyS0::respawn:-/bin/ash
INITTAB
sed "s|@OUT@|$out|g" "$root/sw/linux/busybox-initramfs.list" > "$out/initramfs.list"
