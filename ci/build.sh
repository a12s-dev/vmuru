#!/usr/bin/env bash
#
# Vmuru CI build (Samsung Galaxy A12s / M12 — Exynos 850)
#
#   kernel Image (per profile)  ->  Image-Vmuru-<ver>-<sha>-<prof>
#   device DTB (wrapped)        ->  dtb-<prof>.img
#   flashable boot image        ->  Vmuru-<ver>-<sha>-<prof>-boot.img (+ .tar, .sha256)
#   universal AnyKernel3 zip    ->  Vmuru-<ver>-<sha>-<prof>-AnyKernel3.zip (+ .sha256)
#   consolidated checksums      ->  SHA256SUMS.txt
#
# Env knobs:
#   PROFILES   both|perf|balanced   (default both)
#   CLANG_BIN  clang toolchain dir  (default: auto-detect llvm-18 / system clang)
#   DIST       output dir           (default <repo>/ci-dist)
#   OBJ_BASE   object dir root      (default <repo>/ci-obj)
#   AK_TMPL    prepared AnyKernel3  (default <repo>/AnyKernel3)
#   BASE_BOOT  dir with `ramdisk`   (default <repo>/ci/base_boot)
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PROFILES="${PROFILES:-both}"
DIST="${DIST:-$ROOT/ci-dist}"
OBJ_BASE="${OBJ_BASE:-$ROOT/ci-obj}"
AK_TMPL="${AK_TMPL:-$ROOT/AnyKernel3}"
BASE_BOOT="${BASE_BOOT:-$ROOT/ci/base_boot}"
DTB_CFG="${DTB_CFG:-$ROOT/ci/exynos850.cfg}"
TOOLS="${TOOLS:-$ROOT/ci/tools}"
BOOT_PARTITION_SIZE="${BOOT_PARTITION_SIZE:-46137344}"
PATCH_LEVEL="${PATCH_LEVEL:-$(date -u +%Y-%m)}"

if [ -z "${CLANG_BIN:-}" ]; then
  if [ -x /usr/lib/llvm-18/bin/clang ]; then
    CLANG_BIN=/usr/lib/llvm-18/bin
  else
    CLANG_BIN="$(dirname "$(readlink -f "$(command -v clang)")")"
  fi
fi

SHORT_SHA="$(git rev-parse --short=8 HEAD 2>/dev/null || echo nogit)"
KVER="$(sed -n 's/^VERSION = //p;s/^PATCHLEVEL = //p;s/^SUBLEVEL = //p' Makefile | paste -sd.)"
BRAND="Vmuru-${KVER}-${SHORT_SHA}"

case "$PROFILES" in
  both) PROFILES="balanced perf" ;;
esac

mkdir -p "$DIST" "$OBJ_BASE"

COMMON_ARGS=(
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

echo "clang:   $CLANG_BIN"
echo "brand:   $BRAND"
echo "profiles:$PROFILES"

for prof in $PROFILES; do
  echo "=========================================="
  echo "  Building ${BRAND} [$prof]"
  echo "=========================================="
  obj="$OBJ_BASE/obj-$prof"
  mkdir -p "$obj"

  make O="$obj" "${COMMON_ARGS[@]}" exynos850-a12snsxx_defconfig
  KCONFIG_CONFIG="$obj/.config" ./scripts/kconfig/merge_config.sh -m -O "$obj" \
    "$obj/.config" \
    arch/arm64/configs/muru_common.config \
    "arch/arm64/configs/muru_${prof}.config"
  make O="$obj" "${COMMON_ARGS[@]}" olddefconfig
  make O="$obj" "${COMMON_ARGS[@]}" -j"$(nproc)" Image
  make O="$obj" "${COMMON_ARGS[@]}" -j"$(nproc)" dtbs

  # DTB: make Image does not build it; the Exynos 850 bootloader reads it from
  # the boot.img dtb field, wrapped by BOARD_DTB_CFG (exynos850.cfg).
  dtb_img="$DIST/dtb-${prof}.img"
  python3 "$TOOLS/mkdtboimg.py" cfg_create "$dtb_img" "$DTB_CFG" \
    -d "$obj/arch/arm64/boot/dts/exynos"

  cp "$obj/arch/arm64/boot/Image" "$DIST/Image-${BRAND}-${prof}"

  # Flashable boot image (needs a base ramdisk).
  if [ -f "$BASE_BOOT/ramdisk" ]; then
    boot_img="$DIST/${BRAND}-${prof}-boot.img"
    python3 "$TOOLS/mkbootimg.py" \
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
      --os_patch_level "$PATCH_LEVEL" \
      --cmdline "" \
      -o "$boot_img"
    python3 "$TOOLS/avbtool.py" add_hash_footer \
      --image "$boot_img" \
      --partition_size "$BOOT_PARTITION_SIZE" \
      --partition_name boot \
      --algorithm NONE
    ( cd "$DIST" && sha256sum "$(basename "$boot_img")" > "$(basename "$boot_img").sha256" )
    tmp="$(mktemp -d)"
    cp "$boot_img" "$tmp/boot.img"
    ( cd "$tmp" && tar -cf "$DIST/${BRAND}-${prof}-boot.tar" boot.img )
    rm -rf "$tmp"
  else
    echo "WARNING: $BASE_BOOT/ramdisk missing — skipping boot.img"
  fi

  # Universal AnyKernel3 zip (kernel + our dtb; keeps the ROM's own ramdisk).
  if [ -f "$AK_TMPL/anykernel.sh" ] && [ -d "$AK_TMPL/tools" ]; then
    ak="$OBJ_BASE/ak3-$prof"
    rm -rf "$ak"
    cp -r "$AK_TMPL" "$ak"
    rm -rf "$ak/.git"
    cp "$obj/arch/arm64/boot/Image" "$ak/Image"
    cp "$dtb_img" "$ak/dtb"
    [ -f "$ROOT/ci/banner" ] && cp "$ROOT/ci/banner" "$ak/banner"
    sed -i "s|^kernel.string=.*|kernel.string=${BRAND} (${prof}) by varifocal|" "$ak/anykernel.sh"
    ak_zip="$DIST/${BRAND}-${prof}-AnyKernel3.zip"
    ( cd "$ak" && zip -qr9 "$ak_zip" . )
    ( cd "$DIST" && sha256sum "$(basename "$ak_zip")" > "$(basename "$ak_zip").sha256" )
  else
    echo "WARNING: AnyKernel3 template not found at $AK_TMPL — skipping zip"
  fi
done

# Consolidated SHA-256 manifest for all binary release artifacts
(
  cd "$DIST"
  rm -f SHA256SUMS.txt
  sha256sum *.img *.zip *.tar Image-* 2>/dev/null > SHA256SUMS.txt || true
)

echo "=== artifacts in $DIST ==="
ls -lh "$DIST"
