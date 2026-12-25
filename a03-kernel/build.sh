#!/usr/bin/env bash
# Build the SM-A035F kernel Image from Samsung OSS source (4CWF3 base + 3CWD2 delta).
# Runs on a Linux host with the AOSP prebuilt toolchains linked at ./toolchain as
# expected by Samsung's build_kernel.sh.
# Usage: build.sh [config-fragment]
set -euo pipefail

SRC="${SRC:-$PWD}"
FRAGMENT="${1:-}"
cd "$SRC"

if [ ! -x "$SRC/toolchain/clang/host/linux-x86/clang-r383902/bin/clang" ]; then
  echo "ERROR: clang-r383902 missing at $SRC/toolchain/..." >&2
  exit 2
fi
if [ ! -x "$SRC/toolchain/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-gcc" ]; then
  echo "ERROR: aarch64-linux-android-4.9 gcc missing at $SRC/toolchain/..." >&2
  exit 2
fi

export BSP_BUILD_FAMILY=qogirl6
export DTC_OVERLAY_TEST_EXT="$SRC/tools/mkdtimg/ufdt_apply_overlay"
export DTC_OVERLAY_VTS_EXT="$SRC/tools/mkdtimg/ufdt_verify_overlay_host"
export BSP_BUILD_ANDROID_OS=y
export ARCH=arm64
export PATH="$SRC/toolchain/clang/host/linux-x86/clang-r383902/bin:$SRC/toolchain/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin:$PATH"
export CROSS_COMPILE="$SRC/toolchain/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-"
export SUBLEVEL="$(sed -n 's/^SUBLEVEL = //p' Makefile | head -1)"
chmod +x tools/mkdtimg/ufdt_apply_overlay tools/mkdtimg/ufdt_verify_overlay_host 2>/dev/null || true

echo "== toolchain =="
"$SRC/toolchain/clang/host/linux-x86/clang-r383902/bin/clang" --version | head -2
"$SRC/toolchain/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-gcc" --version | head -1
echo "== kernel version =="
head -6 Makefile
echo "== host =="
uname -a; nproc; df -h .

# scripts/dtc/Makefile sets HOSTLDLIBS_dtc=-lyaml, but this tree's scripts/Makefile.host
# only reads HOSTLOADLIBES_dtc; pass it explicitly so dtc links when libyaml-dev is present.
MAKE_ARGS=(-C "$SRC" O="$SRC/out" BSP_BUILD_DT_OVERLAY=y CC=clang LD=ld.lld ARCH=arm64 CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE="$CROSS_COMPILE" HOSTLOADLIBES_dtc=-lyaml)

echo "== defconfig a03_cis_open_defconfig =="
make "${MAKE_ARGS[@]}" a03_cis_open_defconfig

if [ -n "$FRAGMENT" ] && [ -s "$FRAGMENT" ]; then
  echo "== applying config fragment: $FRAGMENT =="
  cat "$FRAGMENT"
  while read -r line; do
    line="${line%%#*}"
    line="$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [ -z "$line" ] && continue
    case "$line" in
      CONFIG_*=y)  scripts/config --file out/.config --enable  "${line%%=*}" ;;
      CONFIG_*=n)  scripts/config --file out/.config --disable "${line%%=*}" ;;
      CONFIG_*=*)  sym="${line%%=*}"; val="${line#*=}"; scripts/config --file out/.config --set-val "${sym}" "$val" ;;
      *) echo "WARN: unparsed fragment line: $line" ;;
    esac
  done < "$FRAGMENT"
fi

echo "== olddefconfig =="
make "${MAKE_ARGS[@]}" olddefconfig
cp out/.config out.config.final

if [ -n "$FRAGMENT" ] && [ -s "$FRAGMENT" ]; then
  echo "== fragment verification (requested =y symbols in final .config) =="
  missing=0
  while read -r line; do
    line="${line%%#*}"
    line="$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$line" in
      CONFIG_*=y|CONFIG_*=*\"*\")
        if grep -qxF "$line" out/.config; then echo "OK   $line"; else echo "MISS $line"; missing=$((missing+1)); fi ;;
    esac
  done < "$FRAGMENT"
  echo "fragment missing count: $missing"
  [ "$missing" -eq 0 ] || { echo "ERROR: config fragment not fully applied" >&2; exit 3; }
fi
echo "== kernel release check =="
grep -E '^CONFIG_LOCALVERSION=' out/.config
make -s "${MAKE_ARGS[@]}" kernelrelease | tee "$SRC/kernelrelease.txt"

echo "== build Image =="
make "${MAKE_ARGS[@]}" -j"$(nproc)" Image 2>&1 | tee "$SRC/build-image.log"

IMG="$SRC/out/arch/arm64/boot/Image"
ls -l "$IMG"
sha256sum "$IMG" | tee "$SRC/Image.sha256"
