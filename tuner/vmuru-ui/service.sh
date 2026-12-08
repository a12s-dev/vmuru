#!/system/bin/sh
# Vmuru Tuner (KernelSU) — applies the saved profile at boot.
# The WebUI writes /data/adb/modules/vmuru-ui/config.sh; if it is missing the
# built-in defaults below are used.
MODDIR=${0%/*}

until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 1; done
sleep 20

setv() { [ -e "$1" ] && echo "$2" > "$1" 2>/dev/null; }

# ---- Built-in default profile (balanced, thermal-aware) ----
MALI=/sys/devices/platform/11500000.mali
GPU=/sys/kernel/gpu

setv $MALI/highspeed_clock 754000
setv $MALI/highspeed_load 68
setv $MALI/highspeed_delay 0
setv $MALI/polling_speed 16
setv $GPU/gpu_poweroff_delay 100

setv /sys/devices/system/cpu/cpufreq/policy0/schedutil/up_rate_limit_us 500
setv /sys/devices/system/cpu/cpufreq/policy0/schedutil/down_rate_limit_us 6000
setv /sys/devices/system/cpu/cpufreq/policy4/schedutil/up_rate_limit_us 500
setv /sys/devices/system/cpu/cpufreq/policy4/schedutil/down_rate_limit_us 6000

# ---- Saved profile (WebUI) ----
[ -f "$MODDIR/config.sh" ] && . "$MODDIR/config.sh"
