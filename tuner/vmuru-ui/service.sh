#!/system/bin/sh
# Vmuru UI / Thermal Tuner  (a12s / Exynos 850)
# Runs at late_start. Every value below is a single knob you can tweak.
# Design goal: smooth UI (fast ramps, foreground nudge) without letting the
# device sit at high clocks when it is not needed (thermal headroom).

MODDIR=${0%/*}

# Wait for the boot to finish and the ROM power HAL to settle.
until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 1; done
sleep 25

M=/sys/devices/platform/11500000.mali

# --- GPU: responsive governor, quick polling, shorter power-off tail -------
# highspeed_load is the utilisation above which Mali jumps to highspeed_clock.
# ROM default 65; 68 is a touch less eager (a little cooler, still snappy).
[ -w $M/highspeed_clock ] && echo 754000 > $M/highspeed_clock
[ -w $M/highspeed_load ]  && echo 68 > $M/highspeed_load
[ -w $M/highspeed_delay ] && echo 0 > $M/highspeed_delay
[ -w $M/polling_speed ]   && echo 16 > $M/polling_speed
[ -w /sys/kernel/gpu/gpu_poweroff_delay ] && echo 100 > /sys/kernel/gpu/gpu_poweroff_delay

# --- CPU: quick ramp-up, sooner fall-back so heat does not build -----------
for p in 0 4; do
  SU=/sys/devices/system/cpu/cpufreq/policy$p/schedutil
  [ -w $SU/up_rate_limit_us ]   && echo 500 > $SU/up_rate_limit_us
  [ -w $SU/down_rate_limit_us ] && echo 6000 > $SU/down_rate_limit_us
done

# --- Foreground nudge between the ROM's INTERACTION/LAUNCH hints -----------
# The ROM sets boost=0 when idle and 15-20 on touch/launch. 10 keeps scroll
# and animations smoother in the gaps.
[ -w /dev/stune/top-app/schedtune.boost ] && echo 10 > /dev/stune/top-app/schedtune.boost
