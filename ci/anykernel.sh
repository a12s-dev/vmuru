### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

properties() { '
kernel.string=Vmuru Kernel by varifocal
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=a12s
device.name2=a12snsxx
device.name3=SM-A127F
device.name4=SM-A127M
device.name5=m12
device.name6=m12nsxx
device.name7=SM-M127F
device.name8=SM-M127G
device.name9=SM-M127N
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
}

# Exynos 850 A12s/M12 are non-A/B; split_boot keeps the ROM ramdisk intact.
BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

ui_print " ";
ui_print " - Target: Samsung Exynos 850 (a12s / m12)";
ui_print " - Flashing kernel Image + DTB (preserving ROM ramdisk)...";

split_boot;
flash_boot;

ui_print " ";
ui_print " - Vmuru Kernel installed successfully!";
ui_print " - Reboot to apply.";
ui_print " ";
