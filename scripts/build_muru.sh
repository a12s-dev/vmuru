#!/usr/bin/env bash
set -euo pipefail

PROFILE="${1:-both}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${LOS_TOP:-}" ]; then
  if [ -d "$HOME/pixelos/prebuilts/clang" ]; then
    LOS_TOP="$HOME/pixelos"
  elif [ -d /serverhive5/varifocal/android/evolution/prebuilts/clang ]; then
    LOS_TOP=/serverhive5/varifocal/android/evolution
  else
    LOS_TOP=/serverhive5/varifocal/android/lineage-24.0
  fi
fi
if [ -z "${CLANG_BIN:-}" ]; then
  CLANG_BIN="$(ls -d "$LOS_TOP"/prebuilts/clang/host/linux-x86/clang-r*/bin 2>/dev/null | sort -V | tail -n1)"
fi
HOST_BIN="${HOST_BIN:-$LOS_TOP/out/host/linux-x86/bin}"
ROM="${ROM:-los}"
if [ "$ROM" = "evox" ]; then
  BASE_BOOT="${BASE_BOOT:-/serverhive5/varifocal/android/muru_pack/base_boot_evox}"
  BOOT_CMDLINE="${BOOT_CMDLINE:-buildvariant=userdebug}"
  IMG_SUFFIX="-evox"
else
  BASE_BOOT="${BASE_BOOT:-/serverhive5/varifocal/android/muru_pack/base_boot}"
  BOOT_CMDLINE="${BOOT_CMDLINE:-}"
  IMG_SUFFIX=""
fi
if [ -d /serverhive5/varifocal/android ]; then DEFAULT_OUT=/serverhive5/varifocal/android/muru_out; else DEFAULT_OUT="$ROOT/../muru_out"; fi
OUT_BASE="${OUT_BASE:-$DEFAULT_OUT}"
DTB_CFG="${DTB_CFG:-$LOS_TOP/device/samsung/a12s-common/configs/kernel/exynos850.cfg}"

export PATH="$CLANG_BIN:$HOST_BIN:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export KBUILD_BUILD_USER=varifocal
export KBUILD_BUILD_HOST=vmuru

# Visible Vmuru brand: Vmuru-<kernel-version>-<short-commit>
KERNEL_VERSION_STR="$(sed -n 's/^VERSION = //p;s/^PATCHLEVEL = //p;s/^SUBLEVEL = //p' "$ROOT/Makefile" | paste -sd.)"
BRAND_COMMIT="$(git -C "$ROOT" rev-parse --short=8 HEAD 2>/dev/null || echo unknown)"
BRAND="Vmuru-${KERNEL_VERSION_STR}-${BRAND_COMMIT}"

export LD_LIBRARY_PATH="$CLANG_BIN/../lib64:${LD_LIBRARY_PATH:-}"

COMMON_MAKE_ARGS=(
  ARCH=arm64
  CC="$CLANG_BIN/clang"
  LD="$CLANG_BIN/ld.lld"
  AR="$CLANG_BIN/llvm-ar"
  LLVM_AR="$CLANG_BIN/llvm-ar"
  NM="$CLANG_BIN/llvm-nm"
  LLVM_NM="$CLANG_BIN/llvm-nm"
  OBJCOPY="$CLANG_BIN/llvm-objcopy"
  OBJDUMP="$CLANG_BIN/llvm-objdump"
  STRIP="$CLANG_BIN/llvm-strip"
  READELF="$CLANG_BIN/llvm-readelf"
  HOSTCC="$CLANG_BIN/clang"
  HOSTCXX="$CLANG_BIN/clang++"
  HOSTLD="$CLANG_BIN/ld.lld"
  HOSTAR="$CLANG_BIN/llvm-ar"
  LLVM=1
  LLVM_IAS=1
  CLANG_TRIPLE=aarch64-linux-gnu-
  CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi-
)

build_one() {
  local prof="$1"
  local obj="$OUT_BASE/obj-$prof"
  local dist="$OUT_BASE/dist"
  mkdir -p "$obj" "$dist"

  echo "=========================================="
  echo "  Building ${BRAND} [$prof]"
  echo "=========================================="

  # 1. Start from base a12s defconfig + merge Vmuru fragments
  make -C "$ROOT" O="$obj" "${COMMON_MAKE_ARGS[@]}" exynos850-a12snsxx_defconfig
  KCONFIG_CONFIG="$obj/.config" "$ROOT/scripts/kconfig/merge_config.sh" -m -O "$obj" \
    "$obj/.config" \
    "$ROOT/arch/arm64/configs/muru_common.config" \
    "$ROOT/arch/arm64/configs/muru_${prof}.config"
  make -C "$ROOT" O="$obj" "${COMMON_MAKE_ARGS[@]}" olddefconfig

  echo "=== Effective key Vmuru options [$prof] ==="
  grep -E "^(CONFIG_LOCALVERSION|CONFIG_CC_OPTIMIZE|CONFIG_MURU_|CONFIG_LTO_|CONFIG_THINLTO|CONFIG_HZ=|CONFIG_DEFAULT_IOSCHED|CONFIG_DEFAULT_TCP_CONG|CONFIG_CPU_FREQ_DEFAULT_GOV|CONFIG_MITIGATE_SPECTRE|CONFIG_DEBUG_ATOMIC_SLEEP|CONFIG_FTRACE|CONFIG_SCHEDSTATS|CONFIG_KPROBES|CONFIG_OVERLAY_FS|CONFIG_MALI_BIFROST_R38P1)=" "$obj/.config" | sort

  # 2. Build kernel Image
  local t0=$(date +%s)
  make -C "$ROOT" O="$obj" "${COMMON_MAKE_ARGS[@]}" -j"$(nproc)" Image
  local t1=$(date +%s)
  echo "=== Kernel Image built in $((t1 - t0))s [$prof] ==="
  ls -lh "$obj/arch/arm64/boot/Image"
  cp "$obj/arch/arm64/boot/Image" "$dist/Image-${BRAND}-${prof}"

  # 2b. Build the DTB and wrap it in the Samsung mkdtboimg container that the
  #     Exynos 850 bootloader expects (BOARD_DTB_CFG -> exynos850.cfg).
  #     The GPU/thermal DTS knobs live here, not in the kernel Image.
  local dtb_img="$dist/dtb-${prof}.img"
  make -C "$ROOT" O="$obj" "${COMMON_MAKE_ARGS[@]}" -j"$(nproc)" dtbs
  "$HOST_BIN/mkdtboimg" cfg_create "$dtb_img" "$DTB_CFG" -d "$obj/arch/arm64/boot/dts/exynos"

  # 3. Repack AVB-footed boot.img matching exact a12s header
  if [ -f "$BASE_BOOT/ramdisk" ] && [ -f "$dtb_img" ] && [ -x "$HOST_BIN/mkbootimg" ]; then
    local out_img="$dist/${BRAND}-${prof}${IMG_SUFFIX}-boot.img"
    "$HOST_BIN/mkbootimg" \
      --kernel "$obj/arch/arm64/boot/Image" \
      --ramdisk "$BASE_BOOT/ramdisk" \
      --dtb "$dtb_img" \
      --header_version 2 \
      --pagesize 2048 \
      --base 0x10000000 \
      --kernel_offset 0x00008000 \
      --ramdisk_offset 0x01000000 \
      --second_offset 0x00000000 \
      --tags_offset 0x00000100 \
      --dtb_offset 0x00000000 \
      --os_version 17.0.0 \
      --os_patch_level 2026-11 \
      --cmdline "$BOOT_CMDLINE" \
      -o "$out_img"

    "$HOST_BIN/avbtool" add_hash_footer \
      --image "$out_img" \
      --partition_size 46137344 \
      --partition_name boot \
      --algorithm NONE

    ls -lh "$out_img"
    sha256sum "$out_img" | tee "${out_img}.sha256"
  fi
}

case "$PROFILE" in
  balanced) build_one balanced ;;
  perf)     build_one perf ;;
  both)     build_one balanced; build_one perf ;;
  *)        echo "Usage: $0 [balanced|perf|both]"; exit 1 ;;
esac
