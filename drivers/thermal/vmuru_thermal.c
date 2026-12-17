// SPDX-License-Identifier: GPL-2.0
/*
 * Vmuru adaptive thermal ceiling governor for Exynos 850 (exynos3830).
 *
 * Allows full burst clocks (including MURU_OC) while the SoC and battery are
 * cool, then progressively steps CPU and GPU PM QoS max constraints down with
 * thermal-velocity damping and hysteresis so sustained 3D workloads stay smooth
 * without approaching emergency TMU trips.
 */

#include <linux/init.h>
#include <linux/jiffies.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/mutex.h>
#include <linux/pm_qos.h>
#include <linux/thermal.h>
#include <linux/workqueue.h>

#define VMURU_POLL_IDLE_MS	2000U
#define VMURU_POLL_ACTIVE_MS	1000U
#define VMURU_DIE_HYST_MC	4000
#define VMURU_BATT_HYST_MC	2000
#define VMURU_VELOCITY_TRIG_MC	3000
#define VMURU_VELOCITY_LEAD_MC	3000

struct vmuru_stage {
	int die_mc;
	int batt_mc;
	s32 cpu_max_khz;
	s32 gpu_max_khz;
};

/*
 * Stage 0 is unrestricted (full burst / OC).
 * Stage 1 drops OC overhead to stock peak (2.002 GHz CPU / 1.001 GHz GPU).
 * Stages 2-4 step down cleanly into sustained efficiency ceilings.
 */
static const struct vmuru_stage vmuru_stages[] = {
	{ 0,     0,     PM_QOS_CLUSTER0_FREQ_MAX_DEFAULT_VALUE, PM_QOS_GPU_FREQ_MAX_DEFAULT_VALUE },
	{ 65000, 40000, 2002000,                                1001000 },
	{ 72000, 42000, 1742000,                                754000  },
	{ 78000, 44000, 1456000,                                598000  },
	{ 84000, 46000, 1157000,                                433000  },
};

/* Profile offsets (0 = Cool, 1 = Balanced, 2 = Performance). */
static const int profile_die_offset_mc[3]  = { -4000, 0, 4000 };
static const int profile_batt_offset_mc[3] = { -2000, 0, 2000 };

static const char * const die_zone_names[] = {
	"LITTLE0",
	"LITTLE1",
	"G3D",
};

static struct thermal_zone_device *die_zones[ARRAY_SIZE(die_zone_names)];
static struct thermal_zone_device *batt_zone;

static struct pm_qos_request qos_cl0_max;
static struct pm_qos_request qos_cl1_max;
static struct pm_qos_request qos_gpu_max;

static DEFINE_MUTEX(vmuru_lock);
static struct delayed_work vmuru_work;

static bool thermal_enabled = true;
static int thermal_profile = 1;
static int active_stage;
static int max_temp_mc;
static int batt_temp_mc;
static int prev_die_mc;
static bool initialized;

static void vmuru_apply_stage_locked(int stage)
{
	const struct vmuru_stage *s;

	if (stage < 0)
		stage = 0;
	else if (stage >= (int)ARRAY_SIZE(vmuru_stages))
		stage = (int)ARRAY_SIZE(vmuru_stages) - 1;

	if (stage == active_stage)
		return;

	s = &vmuru_stages[stage];
	pm_qos_update_request(&qos_cl0_max, s->cpu_max_khz);
	pm_qos_update_request(&qos_cl1_max, s->cpu_max_khz);
	pm_qos_update_request(&qos_gpu_max, s->gpu_max_khz);
	active_stage = stage;
}

static int vmuru_read_temps(int *out_die_mc, int *out_batt_mc)
{
	int peak_die = 0;
	int batt = 0;
	int temp = 0;
	bool have_die = false;
	size_t i;

	for (i = 0; i < ARRAY_SIZE(die_zone_names); i++) {
		if (IS_ERR_OR_NULL(die_zones[i]))
			die_zones[i] = thermal_zone_get_zone_by_name(die_zone_names[i]);
		if (IS_ERR_OR_NULL(die_zones[i]))
			continue;
		if (thermal_zone_get_temp(die_zones[i], &temp) == 0) {
			if (!have_die || temp > peak_die)
				peak_die = temp;
			have_die = true;
		}
	}

	if (IS_ERR_OR_NULL(batt_zone))
		batt_zone = thermal_zone_get_zone_by_name("battery");
	if (!IS_ERR_OR_NULL(batt_zone)) {
		if (thermal_zone_get_temp(batt_zone, &temp) == 0)
			batt = temp;
	}

	*out_die_mc = peak_die;
	*out_batt_mc = batt;
	return have_die ? 0 : -ENODEV;
}

static int vmuru_compute_stage(int cur_stage, int die_mc, int batt_mc,
			       int eff_die_mc, int prof)
{
	int die_off = profile_die_offset_mc[prof];
	int batt_off = profile_batt_offset_mc[prof];
	int max_idx = (int)ARRAY_SIZE(vmuru_stages) - 1;
	int target = cur_stage;
	int i;

	/* Step up using predictive die temperature or battery temperature. */
	for (i = max_idx; i > cur_stage; i--) {
		int die_trip = vmuru_stages[i].die_mc + die_off;
		int batt_trip = vmuru_stages[i].batt_mc + batt_off;

		if (eff_die_mc >= die_trip || (batt_mc > 0 && batt_mc >= batt_trip)) {
			target = i;
			break;
		}
	}

	if (target > cur_stage)
		return target;

	/* Step down only when both actual die and battery clear hysteresis. */
	while (target > 0) {
		int die_clear = vmuru_stages[target].die_mc + die_off - VMURU_DIE_HYST_MC;
		int batt_clear = vmuru_stages[target].batt_mc + batt_off - VMURU_BATT_HYST_MC;

		if (die_mc <= die_clear && (batt_mc <= 0 || batt_mc <= batt_clear))
			target--;
		else
			break;
	}

	return target;
}

static void vmuru_thermal_work_fn(struct work_struct *work)
{
	int die_mc = 0;
	int b_mc = 0;
	int eff_die_mc;
	int next_stage;
	unsigned int delay_ms = VMURU_POLL_IDLE_MS;

	mutex_lock(&vmuru_lock);

	if (!thermal_enabled) {
		vmuru_apply_stage_locked(0);
		mutex_unlock(&vmuru_lock);
		return;
	}

	if (vmuru_read_temps(&die_mc, &b_mc) == 0) {
		eff_die_mc = die_mc;
		if (prev_die_mc > 0 && (die_mc - prev_die_mc) >= VMURU_VELOCITY_TRIG_MC)
			eff_die_mc += VMURU_VELOCITY_LEAD_MC;

		prev_die_mc = die_mc;
		max_temp_mc = die_mc;
		batt_temp_mc = b_mc;

		next_stage = vmuru_compute_stage(active_stage, die_mc, b_mc,
						 eff_die_mc, thermal_profile);
		vmuru_apply_stage_locked(next_stage);
	}

	if (active_stage > 0)
		delay_ms = VMURU_POLL_ACTIVE_MS;

	queue_delayed_work(system_power_efficient_wq, &vmuru_work,
			   msecs_to_jiffies(delay_ms));
	mutex_unlock(&vmuru_lock);
}

static int vmuru_set_enabled(const char *val, const struct kernel_param *kp)
{
	bool en;
	int ret;

	ret = kstrtobool(val, &en);
	if (ret)
		return ret;

	mutex_lock(&vmuru_lock);
	thermal_enabled = en;
	if (initialized) {
		if (!en) {
			vmuru_apply_stage_locked(0);
		} else {
			prev_die_mc = 0;
			mod_delayed_work(system_power_efficient_wq, &vmuru_work, 0);
		}
	}
	mutex_unlock(&vmuru_lock);

	return 0;
}

static int vmuru_get_enabled(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%d\n", thermal_enabled ? 1 : 0);
}

static const struct kernel_param_ops vmuru_enabled_ops = {
	.set = vmuru_set_enabled,
	.get = vmuru_get_enabled,
};
module_param_cb(enabled, &vmuru_enabled_ops, &thermal_enabled, 0644);
MODULE_PARM_DESC(enabled, "Enable Vmuru adaptive thermal ceiling (0/1)");

static int vmuru_set_profile(const char *val, const struct kernel_param *kp)
{
	int p;
	int ret;

	ret = kstrtoint(val, 10, &p);
	if (ret || p < 0 || p > 2)
		return -EINVAL;

	mutex_lock(&vmuru_lock);
	thermal_profile = p;
	if (initialized && thermal_enabled)
		mod_delayed_work(system_power_efficient_wq, &vmuru_work, 0);
	mutex_unlock(&vmuru_lock);

	return 0;
}

static int vmuru_get_profile(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%d\n", thermal_profile);
}

static const struct kernel_param_ops vmuru_profile_ops = {
	.set = vmuru_set_profile,
	.get = vmuru_get_profile,
};
module_param_cb(profile, &vmuru_profile_ops, &thermal_profile, 0644);
MODULE_PARM_DESC(profile, "Thermal profile: 0=Cool, 1=Balanced, 2=Performance");

module_param(active_stage, int, 0444);
MODULE_PARM_DESC(active_stage, "Current active thermal throttling stage (0..4)");

module_param(max_temp_mc, int, 0444);
MODULE_PARM_DESC(max_temp_mc, "Last peak SoC die temperature in millidegrees C");

module_param(batt_temp_mc, int, 0444);
MODULE_PARM_DESC(batt_temp_mc, "Last battery temperature in millidegrees C");

static int __init vmuru_thermal_init(void)
{
	pm_qos_add_request(&qos_cl0_max, PM_QOS_CLUSTER0_FREQ_MAX,
			   PM_QOS_CLUSTER0_FREQ_MAX_DEFAULT_VALUE);
	pm_qos_add_request(&qos_cl1_max, PM_QOS_CLUSTER1_FREQ_MAX,
			   PM_QOS_CLUSTER1_FREQ_MAX_DEFAULT_VALUE);
	pm_qos_add_request(&qos_gpu_max, PM_QOS_GPU_THROUGHPUT_MAX,
			   PM_QOS_GPU_FREQ_MAX_DEFAULT_VALUE);

	INIT_DELAYED_WORK(&vmuru_work, vmuru_thermal_work_fn);

	mutex_lock(&vmuru_lock);
	initialized = true;
	if (thermal_enabled)
		queue_delayed_work(system_power_efficient_wq, &vmuru_work,
				   msecs_to_jiffies(5000));
	mutex_unlock(&vmuru_lock);

	pr_info("vmuru_thermal: initialized (profile=%d)\n", thermal_profile);
	return 0;
}

static void __exit vmuru_thermal_exit(void)
{
	cancel_delayed_work_sync(&vmuru_work);

	mutex_lock(&vmuru_lock);
	initialized = false;
	vmuru_apply_stage_locked(0);
	mutex_unlock(&vmuru_lock);

	pm_qos_remove_request(&qos_gpu_max);
	pm_qos_remove_request(&qos_cl1_max);
	pm_qos_remove_request(&qos_cl0_max);
}

late_initcall(vmuru_thermal_init);
module_exit(vmuru_thermal_exit);

MODULE_AUTHOR("varifocal <varifocall@gmail.com>");
MODULE_DESCRIPTION("Vmuru adaptive thermal ceiling governor for Exynos 850");
MODULE_LICENSE("GPL v2");
