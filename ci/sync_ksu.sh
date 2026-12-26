#!/usr/bin/env bash
set -euo pipefail

# sync upstream KernelSU-Next legacy into drivers/kernelsu and re-apply SuSFS glue
KSU_REPO="${KSU_REPO:-https://github.com/KernelSU-Next/KernelSU-Next.git}"
KSU_BRANCH="${KSU_BRANCH:-legacy}"
KSU_CACHE_DIR="${KSU_CACHE_DIR:-}"

root_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root_dir"

tmp_dir=""
stage_dir=""
cleanup() {
  [[ -n "$stage_dir" && -d "$stage_dir" ]] && rm -rf "$stage_dir"
  [[ -n "$tmp_dir" && -d "$tmp_dir" ]] && rm -rf "$tmp_dir"
}
trap cleanup EXIT

if [[ -n "$KSU_CACHE_DIR" && -d "${KSU_CACHE_DIR}/.git" ]]; then
  repo_dir="$KSU_CACHE_DIR"
else
  tmp_dir="$(mktemp -d)"
  repo_dir="${tmp_dir}/KernelSU-Next"
  git clone --filter=blob:none --branch "$KSU_BRANCH" "$KSU_REPO" "$repo_dir"
fi

ksu_sha="$(git -C "$repo_dir" rev-parse --short=12 HEAD)"
ksu_count="$(git -C "$repo_dir" rev-list --count HEAD)"
ksu_version=$((30000 + ksu_count + 289))
ksu_tag="$(git -C "$repo_dir" describe --tags --abbrev=0 2>/dev/null || echo "v0.0.1-legacy")"

echo "Syncing KernelSU-Next (${KSU_BRANCH}) @ ${ksu_sha} (ver=${ksu_version}, tag=${ksu_tag})"

# stage in a temp tree first so in-tree drivers/kernelsu stays intact if patching fails
stage_dir="$(mktemp -d)"
mkdir -p "${stage_dir}/drivers/kernelsu"
cp -aL "${repo_dir}/kernel/." "${stage_dir}/drivers/kernelsu/"
rm -rf "${stage_dir}/drivers/kernelsu/.clangd" \
       "${stage_dir}/drivers/kernelsu/.gitignore" \
       "${stage_dir}/drivers/kernelsu/.vscode"

cp -f ci/ksu/susfs_ksu.c "${stage_dir}/drivers/kernelsu/feature/susfs_ksu.c"

if ! git apply --unsafe-paths --directory="$stage_dir" --ignore-whitespace ci/ksu/ksu-susfs.patch; then
  echo "::warning::SuSFS patch failed against upstream KernelSU-Next ${ksu_sha}; keeping in-tree drivers/kernelsu" >&2
  exit 1
fi

# pin version and tag overrides in Kbuild since drivers/kernelsu is copied without .git
python3 - "${stage_dir}/drivers/kernelsu/Kbuild" "$ksu_version" "$ksu_tag" << 'PY'
import sys
path, ver, tag = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path).read()
needle = "ifdef KSU_VERSION_OVERRIDE\n"
assert needle in s, "KSU_VERSION_OVERRIDE marker not found in Kbuild"
pin = f"KSU_VERSION_OVERRIDE ?= {ver}\nKSU_VERSION_TAG_OVERRIDE ?= {tag}\n"
s = s.replace(needle, pin + needle, 1)
open(path, "w").write(s)
PY

# cap reported KERNEL_SU_UAPI_VERSION to latest stable Manager release so released APKs do not reject the kernel
mgr_uapi="${KSU_UAPI_VERSION_OVERRIDE:-}"
if [[ -z "$mgr_uapi" ]]; then
  latest_rel="$(curl -fsSL --connect-timeout 10 https://api.github.com/repos/KernelSU-Next/KernelSU-Next/releases/latest 2>/dev/null | jq -r '.tag_name // empty' || true)"
  if [[ -n "$latest_rel" ]]; then
    mgr_uapi="$(curl -fsSL --connect-timeout 10 "https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/${latest_rel}/uapi/supercall.h" 2>/dev/null       | grep -Eo 'KERNEL_SU_UAPI_VERSION[[:space:]]*=?[[:space:]]*[0-9]+' | grep -Eo '[0-9]+' | head -n 1 || true)"
  fi
fi
mgr_uapi="${mgr_uapi:-5}"

python3 - "${stage_dir}/drivers/kernelsu/include/uapi/supercall.h" "$mgr_uapi" << 'PY_UAPI'
import re, sys
path, target = sys.argv[1], int(sys.argv[2])
s = open(path).read()
m = re.search(r'^#define\s+KERNEL_SU_UAPI_VERSION\s+(\d+)', s, re.M)
if m and int(m.group(1)) > target:
    s = re.sub(r'^(#define\s+KERNEL_SU_UAPI_VERSION\s+)\d+', rf'\g<1>{target}', s, count=1, flags=re.M)
    open(path, "w").write(s)
    print(f"Capped KERNEL_SU_UAPI_VERSION {m.group(1)} -> {target} to match latest released Manager")
PY_UAPI

rm -rf drivers/kernelsu
mv "${stage_dir}/drivers/kernelsu" drivers/kernelsu
echo "Synced drivers/kernelsu -> ${KSU_BRANCH} @ ${ksu_sha} (KSU_VERSION=${ksu_version}, tag=${ksu_tag})"
