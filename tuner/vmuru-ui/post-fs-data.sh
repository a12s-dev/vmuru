#!/system/bin/sh
# Vmuru Tuner (KernelSU) - bind the tuned powerhint.json over the ROM's copy
# before the power HAL reads it, so the foreground (top-app) boost default sticks.
MODDIR=${0%/*}
SRC="$MODDIR/powerhint.json"
DST=/vendor/etc/powerhint.json
[ -f "$SRC" ] || exit 0
# Prefer a bind mount; fall back to a copy if the mount is refused.
mount --bind "$SRC" "$DST" 2>/dev/null || cp -f "$SRC" "$DST" 2>/dev/null
