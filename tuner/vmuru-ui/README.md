# Vmuru UI / Thermal Tuner (KernelSU module)

Runtime companion to the Vmuru kernel for the Galaxy A12s (`a12s` / Exynos 850 /
SM-A127F). Aims for smooth UI with thermal headroom.

## Install (KernelSU)
Copy this directory to `/data/adb/modules/vmuru-ui/` and reboot, e.g.:

```sh
su -c 'mkdir -p /data/adb/modules/vmuru-ui'
su -c 'cp -r tuner/vmuru-ui/* /data/adb/modules/vmuru-ui/'
su -c 'chmod 755 /data/adb/modules/vmuru-ui/*.sh'
su -c 'echo 1 > /data/adb/modules/vmuru-ui/update'   # optional: trigger reload
# reboot
```

Uninstall: `su -c 'rm -rf /data/adb/modules/vmuru-ui'` then reboot.

## What it sets
`service.sh` (late_start) — every value is a single knob:

| Knob | Value | Why |
|------|-------|-----|
| GPU `highspeed_load` | 65 → **68** | Mali jumps to `highspeed_clock` a touch less eagerly → cooler, still snappy |
| GPU `polling_speed` | 16 | fast DVFS polling (one 60 Hz frame) |
| `gpu_poweroff_delay` | 100 | keep the core warm across frames |
| schedutil `up_rate_limit_us` | 500 | fast ramp for responsiveness |
| schedutil `down_rate_limit_us` | 8000 → **6000** | fall back sooner → less sustained heat |

`post-fs-data.sh` binds a tuned `powerhint.json` over `/vendor/etc/powerhint.json`
(it raises the top-app `schedtune.boost` default index). Note: on this ROM the
`pixel-libperfmgr` HAL + ActivityManager enforce `top-app=0` at runtime, so this
particular nudge has little effect — it is kept for completeness and is harmless.

## Notes
- These are the *runtime* levers. The kernel itself (Vmuru) provides the correct
  8-step GPU DVFS table, the schedutil/thermal fixes, and the frame-boost clock.
- Measured steady-state idle on this device: LITTLE0 ~42 °C, G3D ~39 °C.
- Known remaining heat source: the MIF (memory bus) devfreq governor keeps the
  bus near max — a kernel-side follow-up.
