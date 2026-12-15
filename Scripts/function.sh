#!/bin/bash

function append_unique() {
  local f=$1 line
  [ -f "$f" ] || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -qxF -- "$line" "$f" 2>/dev/null || echo "$line" >>"$f"
  done
}

function cat_kernel_config() {
  if [ -f "$1" ]; then
    append_unique "$1" <<EOF
CONFIG_BPF=y
CONFIG_BPF_SYSCALL=y
CONFIG_BPF_JIT=y
CONFIG_CGROUPS=y
CONFIG_CGROUP_BPF=y
CONFIG_KPROBES=y
CONFIG_NET_INGRESS=y
CONFIG_NET_EGRESS=y
CONFIG_NET_SCH_INGRESS=m
CONFIG_NET_CLS_BPF=m
CONFIG_NET_CLS_ACT=y
CONFIG_BPF_STREAM_PARSER=y
CONFIG_DEBUG_INFO=y
# CONFIG_DEBUG_INFO_REDUCED is not set
CONFIG_DEBUG_INFO_BTF=y
CONFIG_KPROBE_EVENTS=y
CONFIG_BPF_EVENTS=y

CONFIG_NET_SCH_BPF=y
CONFIG_SCHED_CLASS_EXT=y
CONFIG_PROBE_EVENTS_BTF_ARGS=y
CONFIG_ARM64_CONTPTE=y

CONFIG_PERSISTENT_HUGE_ZERO_FOLIO=n
CONFIG_NO_PAGE_MAPCOUNT=n
CONFIG_ARM64_BRBE=y
CONFIG_NF_CONNTRACK_DSCPREMARK_EXT=y
EOF
    echo "cat_kernel_config to $1 done"
  fi
}

function cat_ebpf_config() {
  append_unique "$1" <<EOF
#eBPF
CONFIG_DEVEL=y
CONFIG_KERNEL_DEBUG_INFO=y
CONFIG_KERNEL_DEBUG_INFO_REDUCED=n
CONFIG_KERNEL_DEBUG_INFO_BTF=y
CONFIG_KERNEL_CGROUPS=y
CONFIG_KERNEL_CGROUP_BPF=y
CONFIG_KERNEL_BPF_EVENTS=y
CONFIG_BPF_TOOLCHAIN_HOST=y
CONFIG_KERNEL_XDP_SOCKETS=y
CONFIG_PACKAGE_kmod-xdp-sockets-diag=y

CONFIG_KERNEL_TRANSPARENT_HUGEPAGE=y
# CONFIG_KERNEL_TRANSPARENT_HUGEPAGE_ALWAYS is not set
CONFIG_KERNEL_TRANSPARENT_HUGEPAGE_MADVISE=y
# CONFIG_KERNEL_TRANSPARENT_HUGEPAGE_NEVER is not set
EOF
}

function remove_wifi() {
  local target=$1 f
  local wifi_pkg_pattern='wpad-[^ ]*|hostapd-[^ ]*|kmod-ath|kmod-ath10k|kmod-ath10k-[^ ]*|kmod-ath11k|kmod-ath11k-[^ ]*|kmod-mac80211|kmod-cfg80211|ath10k-firmware-[^ ]*|ath11k-firmware-[^ ]*|ipq-wifi-[^ ]*'
  for f in ./target/linux/qualcommax/Makefile \
    ./target/linux/qualcommax/${target}/target.mk \
    ./target/linux/qualcommax/image/${target}.mk; do
    sed -i -E ":again; s/(^|[[:space:]])-?(${wifi_pkg_pattern})([[:space:]]|$)/ /g; t again; s/[[:space:]]+$//" "$f"
  done
  rm -rf package/network/services/hostapd package/firmware/ipq-wifi
}

function set_kernel_size() {
  sed -i -E '/^define Device\/(emmc-common|jdcloud_re-ss-01)/,/^endef/ s/KERNEL_SIZE := 6144k/KERNEL_SIZE := 12288k/' \
    ./target/linux/qualcommax/image/ipq60xx.mk
}

function generate_config() {
  config_file=".config"
  cat "$GITHUB_WORKSPACE/Config/${WRT_CONFIG}.txt" > "$config_file" || return 1
  cat "$GITHUB_WORKSPACE/Config/GENERAL.txt" >> "$config_file" || return 1

  local target="${WRT_ARCH#*_}"

  if [[ "$WRT_CONFIG" == *"NOWIFI"* ]]; then
    remove_wifi "$target" || return 1
  fi

  cat_ebpf_config "$config_file" || return 1
  set_kernel_size || return 1
  cat_kernel_config "target/linux/qualcommax/${target}/config-default" || return 1
}

# mode=ci → WRT_TARGET 小写；mode=local → WRT_TARGET 大写；WRT_ARCH 均为平台+子目标。
function resolve_device_params() {
  local mode="${1:-local}"
  local config_file="$GITHUB_WORKSPACE/Config/${WRT_CONFIG}.txt"
  local target_raw
  [ -f "$config_file" ] || { echo "::error::找不到配置：$config_file"; return 1; }
  [ -n "${WRT_ARCH:-}" ] || WRT_ARCH="$(sed -n 's/.*_DEVICE_\(.*\)_DEVICE_.*/\1/p' "$config_file" | head -n 1)"
  [ -n "$WRT_ARCH" ] || { echo "::error::WRT_ARCH 为空，无法定位设备"; return 1; }
  target_raw="$(sed -n 's/^CONFIG_TARGET_\([A-Za-z0-9_]*\)=y$/\1/p' "$config_file" | head -n 1)"
  [ -n "$target_raw" ] || { echo "::error::无法从 $config_file 解析 WRT_TARGET"; return 1; }
  if [ "$mode" = ci ]; then
    WRT_TARGET="$target_raw"
  else
    WRT_TARGET="$(printf '%s' "$target_raw" | tr '[:lower:]' '[:upper:]')"
  fi
  [ -n "$WRT_TARGET" ] || { echo "::error::无法从 $config_file 解析 WRT_TARGET"; return 1; }
  export WRT_ARCH WRT_TARGET
}

# 公共配置链：generate → cat → Settings(PRIVATE/PACKAGE) → 可选 host hook → defconfig → assert。
# 参数：hook 路径（本地传空）、mode（ci/local）、defconfig 并行数（本地传空）。
function prepare_config() {
  local hook="${1:-}" mode="${2:-local}" jobs="${3:-}" settings="${4:-}"
  [ -n "$settings" ] || settings="$GITHUB_WORKSPACE/Scripts/Settings.sh"
  resolve_device_params "$mode" || return 1
  generate_config || return 1
  [ "${SHOW_CONFIG:-0}" != 1 ] || cat .config || return 1
  bash "$settings" || return 1
  [ -z "$hook" ] || { bash "$hook" || return 1; }
  if [ -n "$jobs" ]; then
    make defconfig "-j$jobs" || return 1
  else
    make defconfig || return 1
  fi
  bash "$GITHUB_WORKSPACE/Scripts/AssertConfig.sh" || return 1
}
