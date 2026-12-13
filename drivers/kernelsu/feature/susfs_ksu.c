#include <linux/cred.h>
#include <linux/fs.h>
#include <linux/mount.h>
#include <linux/namei.h>
#include <linux/path.h>
#include <linux/printk.h>
#include <linux/sched.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <linux/uidgid.h>
#include <linux/susfs.h>

#include "klog.h"
#include "compat/kernel_compat.h"
#include "selinux/selinux.h"

#define KERNEL_SU_OPTION 0xDEADBEEF

#ifdef CONFIG_KSU_SUSFS_ENABLE_LOG
#define susfs_ksu_log(fmt, ...) pr_info(fmt, ##__VA_ARGS__)
#else
#define susfs_ksu_log(fmt, ...) pr_debug(fmt, ##__VA_ARGS__)
#endif

extern void ksu_umount_mnt(const char *mnt, struct path *path, int flags);

bool susfs_is_current_ksu_domain(void)
{
	return unlikely(is_ksu_domain());
}

bool susfs_is_current_zygote_domain(void)
{
	return unlikely(is_zygote(current_cred()));
}

bool susfs_is_current_init_domain(void)
{
	return unlikely(is_init(current_cred()));
}

void ksu_try_umount(const char *mnt, bool check_mnt, int flags, uid_t uid)
{
	struct path path;
	int err = kern_path(mnt, 0, &path);

	if (err)
		return;

	/* Only unmount real mount roots, never bind-mounted subpaths. */
	if (path.dentry != path.mnt->mnt_root) {
		path_put(&path);
		return;
	}

	/* Skip real partition mounts when only module overlays should be hidden. */
	if (check_mnt && strcmp(path.mnt->mnt_sb->s_type->name, "overlay") != 0) {
		path_put(&path);
		return;
	}

	ksu_umount_mnt(mnt, &path, flags);
}

#ifdef CONFIG_KSU_SUSFS_TRY_UMOUNT
void susfs_try_umount_all(uid_t uid)
{
	susfs_try_umount(uid);
	ksu_try_umount("/system", true, 0, uid);
	ksu_try_umount("/system_ext", true, 0, uid);
	ksu_try_umount("/vendor", true, 0, uid);
	ksu_try_umount("/product", true, 0, uid);
	ksu_try_umount("/odm", true, 0, uid);
	/* Detach lazily so busy module files do not block app startup. */
	ksu_try_umount("/data/adb/modules", false, MNT_DETACH, uid);
}
#endif

bool ksu_handle_susfs_prctl(int option, unsigned long arg2, unsigned long arg3,
			    unsigned long arg4, unsigned long arg5)
{
	if (likely(option != KERNEL_SU_OPTION))
		return false;

	/* Restrict SuSFS prctl commands to root callers. */
	if (current_uid().val != 0)
		return false;

#ifdef CONFIG_KSU_SUSFS_SUS_PATH
	if (arg2 == CMD_SUSFS_ADD_SUS_PATH) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_sus_path)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_sus_path((struct st_susfs_sus_path __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_SUS_PATH -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT
	if (arg2 == CMD_SUSFS_ADD_SUS_MOUNT) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_sus_mount)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_sus_mount((struct st_susfs_sus_mount __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_SUS_MOUNT -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT
	if (arg2 == CMD_SUSFS_ADD_SUS_KSTAT) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_sus_kstat)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_sus_kstat((struct st_susfs_sus_kstat __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_SUS_KSTAT -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_UPDATE_SUS_KSTAT) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_sus_kstat)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_update_sus_kstat((struct st_susfs_sus_kstat __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_UPDATE_SUS_KSTAT -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_ADD_SUS_KSTAT_STATICALLY) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_sus_kstat)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_sus_kstat((struct st_susfs_sus_kstat __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_SUS_KSTAT_STATICALLY -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_TRY_UMOUNT
	if (arg2 == CMD_SUSFS_ADD_TRY_UMOUNT) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_try_umount)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_try_umount((struct st_susfs_try_umount __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_TRY_UMOUNT -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_RUN_UMOUNT_FOR_CURRENT_MNT_NS) {
		susfs_try_umount(0);
		susfs_ksu_log("susfs: CMD_SUSFS_RUN_UMOUNT_FOR_CURRENT_MNT_NS -> ret: 0\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_SPOOF_UNAME
	if (arg2 == CMD_SUSFS_SET_UNAME) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_uname)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_set_uname((struct st_susfs_uname __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_SET_UNAME -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_ENABLE_LOG
	if (arg2 == CMD_SUSFS_ENABLE_LOG) {
		int error = 0;
		if (arg3 != 0 && arg3 != 1)
			return true;
		susfs_set_log(arg3);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG
	if (arg2 == CMD_SUSFS_SET_CMDLINE_OR_BOOTCONFIG) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, SUSFS_FAKE_CMDLINE_OR_BOOTCONFIG_SIZE) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_set_cmdline_or_bootconfig((char __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_SET_CMDLINE_OR_BOOTCONFIG -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
#ifdef CONFIG_KSU_SUSFS_OPEN_REDIRECT
	if (arg2 == CMD_SUSFS_ADD_OPEN_REDIRECT) {
		int error = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(struct st_susfs_open_redirect)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = susfs_add_open_redirect((struct st_susfs_open_redirect __user *)arg3);
		susfs_ksu_log("susfs: CMD_SUSFS_ADD_OPEN_REDIRECT -> ret: %d\n", error);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
#endif
	if (arg2 == CMD_SUSFS_SHOW_VERSION) {
		int error = 0;
		const char *ver = SUSFS_VERSION;
		size_t len = strlen(ver) + 1;
		if (!ksu_access_ok((void __user *)arg3, len) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = copy_to_user((void __user *)arg3, ver, len);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_SHOW_ENABLED_FEATURES) {
		int error = 0;
		u64 enabled_features = 0;
		if (!ksu_access_ok((void __user *)arg3, sizeof(enabled_features)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
#ifdef CONFIG_KSU_SUSFS_SUS_PATH
		enabled_features |= (1ULL << 0);
#endif
#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT
		enabled_features |= (1ULL << 1);
#endif
#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT
		enabled_features |= (1ULL << 2);
#endif
#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT
		enabled_features |= (1ULL << 3);
#endif
#ifdef CONFIG_KSU_SUSFS_SUS_KSTAT
		enabled_features |= (1ULL << 4);
#endif
#ifdef CONFIG_KSU_SUSFS_SUS_OVERLAYFS
		enabled_features |= (1ULL << 5);
#endif
#ifdef CONFIG_KSU_SUSFS_TRY_UMOUNT
		enabled_features |= (1ULL << 6);
#endif
#ifdef CONFIG_KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT
		enabled_features |= (1ULL << 7);
#endif
#ifdef CONFIG_KSU_SUSFS_SPOOF_UNAME
		enabled_features |= (1ULL << 8);
#endif
#ifdef CONFIG_KSU_SUSFS_ENABLE_LOG
		enabled_features |= (1ULL << 9);
#endif
#ifdef CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS
		enabled_features |= (1ULL << 10);
#endif
#ifdef CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG
		enabled_features |= (1ULL << 11);
#endif
#ifdef CONFIG_KSU_SUSFS_OPEN_REDIRECT
		enabled_features |= (1ULL << 12);
#endif
#ifdef CONFIG_KSU_SUSFS_HAS_MAGIC_MOUNT
		enabled_features |= (1ULL << 14);
#endif
		error = copy_to_user((void __user *)arg3, &enabled_features, sizeof(enabled_features));
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_SHOW_VARIANT) {
		int error = 0;
		const char *var = SUSFS_VARIANT;
		size_t len = strlen(var) + 1;
		if (!ksu_access_ok((void __user *)arg3, len) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = copy_to_user((void __user *)arg3, var, len);
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_SHOW_SUS_SU_WORKING_MODE) {
		int error = 0;
		int mode = SUS_SU_DISABLED;
		if (!ksu_access_ok((void __user *)arg3, sizeof(mode)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = copy_to_user((void __user *)arg3, &mode, sizeof(mode));
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}
	if (arg2 == CMD_SUSFS_IS_SUS_SU_READY) {
		int error = 0;
		bool ready = false;
		if (!ksu_access_ok((void __user *)arg3, sizeof(ready)) ||
		    !ksu_access_ok((void __user *)arg5, sizeof(error)))
			return true;
		error = copy_to_user((void __user *)arg3, &ready, sizeof(ready));
		if (copy_to_user((void __user *)arg5, &error, sizeof(error)))
			susfs_ksu_log("susfs: copy_to_user() failed\n");
		return true;
	}

	return false;
}
