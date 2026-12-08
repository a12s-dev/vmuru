# Vmuru Tuner (KernelSU module)

A **Material 3 Expressive WebUI** to tune the Vmuru kernel on the Galaxy A12s
(`a12s` / Exynos 850 / SM-A127F). Design language mirrors
[varifocal.github.io](https://varifocal.github.io) (dark‑red M3, Google Sans
Flex, Material Symbols).

## Features
- **Live status** — LITTLE0 / LITTLE1 / G3D / battery temps with colour meters,
  plus CPU0‑3, CPU4‑7, GPU and MIF clocks, refreshing every 2 s.
- **Profiles** — Eco / Balanced / Performance / Gaming one‑tap presets.
- **CPU** — per‑cluster governor, min/max frequency, schedutil up/down rate limits.
- **GPU** — governor, high‑speed clock/load, high‑speed delay, DVFS polling,
  power‑off delay, min/max clock locks.
- **Memory bus** — MIF and INT frequency bounds.
- **Thermal** — live zone list.
- **I/O & memory** — scheduler, read‑ahead, queue depth, `vm.swappiness`.
- **Input booster** — enable + touch head/tail tuning.
- **Advanced** — raw sysfs read/write console.
- **Save** — writes `/data/adb/modules/vmuru-ui/config.sh`, re‑applied on boot by
  `service.sh`; double‑tap the header to save, or use the buttons.

## Install
Build `vmuru-ui-v2.0.zip` (contents at the zip root) and install it from the
KernelSU / SukiSU manager (**Modules → Install from storage**). Or:

```sh
su -c '/data/adb/ksu/bin/ksud module install /data/local/tmp/vmuru-ui-v2.0.zip'
# reboot
```

The WebUI appears as a **WebUI** button on the module card in the manager.

## Layout
```
vmuru-ui/
  module.prop
  service.sh            # applies the saved profile at boot
  webroot/
    index.html          # WebUI entry
    app.js              # KernelSU `ksu.exec` bridge + controls
    style.css           # Material 3 tokens (from varifocal.github.io)
    fonts/              # Google Sans Flex + Material Symbols Rounded (subset)
  README.md
```

## Notes
- Tuning is runtime; some values are also written by the ROM power HAL at boot,
  so the module's `service.sh` re‑asserts the saved profile ~20 s after boot.
- Root is provided by the KernelSU WebUI API (`ksu.exec`) — no `su` binary needed.
- Font licences: see `webroot/fonts/` (OFL for Google Sans Flex, Apache‑2.0 for
  Material Symbols). Module code © 2026 Varifocal, AGPL‑3.0‑or‑later.
