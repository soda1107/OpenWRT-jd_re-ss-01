#!/bin/bash
# SPDX-License-Identifier: MIT

set -uo pipefail

CONFIG_FILE="${1:-.config}"
if [ ! -f "$CONFIG_FILE" ]; then
	echo "::error::找不到 $CONFIG_FILE，请在 OpenWrt 源码树根目录运行"
	exit 1
fi

THEME="${WRT_THEME:-argon}"
fail=0

has_sym() {
	grep -qx "$1" "$CONFIG_FILE"
}

echo "===== 1) 核心插件必须存在 ====="
REQUIRED="
CONFIG_PACKAGE_dae
CONFIG_PACKAGE_honk
CONFIG_PACKAGE_luci-app-daeuniverse
CONFIG_DAEU_WITH_DAE
CONFIG_DAEU_WITH_HONK
CONFIG_HONK_USE_KERNEL_BTF
CONFIG_PACKAGE_v2ray-geoip
CONFIG_PACKAGE_v2ray-geosite
CONFIG_PACKAGE_luci-theme-$THEME
CONFIG_PACKAGE_luci-theme-footstrap
CONFIG_PACKAGE_luci-app-tailscale
CONFIG_PACKAGE_tailscale
"
# 只有 argon 带 -config 包
if [ "$THEME" = "argon" ]; then
	REQUIRED="$REQUIRED
CONFIG_PACKAGE_luci-app-argon-config"
fi
for sym in $REQUIRED; do
	if has_sym "$sym=y"; then
		echo "  OK    $sym"
	else
		echo "::error::$sym 未进入 $CONFIG_FILE —— 对应包源可能克隆失败或依赖未满足"
		fail=$((fail + 1))
	fi
done

echo "===== 2) 内核侧 eBPF/BTF 前置条件 ====="
KFRAG="target/linux/qualcommax/ipq60xx/config-default"
if [ -f "$KFRAG" ]; then
	for pat in \
		'CONFIG_BPF=y' \
		'CONFIG_BPF_SYSCALL=y' \
		'CONFIG_BPF_JIT=y' \
		'CONFIG_DEBUG_INFO_BTF=y' \
		'CONFIG_BPF_EVENTS=y' \
		'CONFIG_NET_CLS_BPF=[ym]' \
		'CONFIG_NET_SCH_INGRESS=[ym]' \
		'CONFIG_KPROBES=y' \
		'CONFIG_KPROBE_EVENTS=y' \
		'CONFIG_CGROUP_BPF=y' \
		'CONFIG_CGROUPS=y' \
		'CONFIG_QCOM_EDMA=y' \
		'CONFIG_QCOM_80211AX_PPE=y'; do
		if grep -qxE "$pat" "$KFRAG"; then
			echo "  OK    $pat"
		else
			echo "::error::$KFRAG 缺少 $pat —— cat_kernel_config 没生效，dae 将无法启动"
			fail=$((fail + 1))
		fi
	done
else
	echo "::error::找不到内核 fragment $KFRAG —— 内核 BPF 配置没有被写入，dae 将无法启动"
	fail=$((fail + 1))
fi

echo "===== 3) 仓库 files/ 已同步进源码树 ====="
for f in \
	files/etc/hotplug.d/iface/99-honk-lan-route \
	files/etc/init.d/daeuniverse-cgroup \
	files/etc/uci-defaults/99-ppe-offload; do
	if [ -x "$f" ]; then
		echo "  OK    $f"
	else
		echo "::error::$f 缺失或不可执行 —— Handles.sh 没把仓库 files/ 同步过来"
		fail=$((fail + 1))
	fi
done

# overlay 的 init 不会生成 rc.d 链接
DAEU_INIT_TREE="package/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
if [ -f "$DAEU_INIT_TREE" ] && [ "$(grep -c '不接管 /tmp/resolv.conf' "$DAEU_INIT_TREE")" -eq 2 ]; then
	echo "  OK    daeuniverse init 已去掉 resolv 劫持"
else
	echo "::error::$DAEU_INIT_TREE 没有两个 return 0 标记 —— Packages.sh 的 init 补丁没生效，DNS 遮罩会失效"
	fail=$((fail + 1))
fi

if [ -L files/etc/rc.d/S95daeuniverse-cgroup ]; then
	echo "  OK    files/etc/rc.d/S95daeuniverse-cgroup"
else
	echo "::error::files/etc/rc.d/S95daeuniverse-cgroup 不是符号链接 —— 开机不会提前开 cgroup 内存控制器"
	fail=$((fail + 1))
fi

echo "===== 4) dae 必须是 kdae（带 api 段）====="
# feeds 的同名 dae 是上游版，无 api 段
DAE_MK="package/luci-app-daeuniverse/dae/Makefile"
if [ -e "package/feeds/packages/dae" ]; then
	echo "::error::package/feeds/packages/dae 仍存在 —— 会与 kdae 包同名冲突，dae 核心可能退化成上游版本"
	fail=$((fail + 1))
elif [ -f "$DAE_MK" ] && grep -q 'olicesx/dae' "$DAE_MK"; then
	echo "  OK    dae = kdae $(sed -n 's/^PKG_VERSION:=//p' "$DAE_MK" | head -n 1)"
else
	echo "::error::找不到 kdae 的 dae 包（$DAE_MK 不含 olicesx/dae），dae 核心会因为 api 段校验失败而无法启动"
	fail=$((fail + 1))
fi

echo "===== 5) 软性检查（只告警） ====="
for sym in \
	CONFIG_KERNEL_DEBUG_INFO_BTF \
	CONFIG_KERNEL_BPF_EVENTS \
	CONFIG_KERNEL_CGROUP_BPF \
	CONFIG_PACKAGE_kmod-sched-bpf \
	CONFIG_PACKAGE_kmod-sched-core \
	CONFIG_PACKAGE_kmod-veth; do
	has_sym "$sym=y" || echo "::warning::$sym 不在 .config 中（符号可能不存在，或包未启用）"
done

has_sym "CONFIG_BUILD_LOG=y" ||
	echo "::warning::CONFIG_BUILD_LOG 没生效，失败时不会有包级 compile.txt 日志"
has_sym "# CONFIG_OPENSSL_ENGINE is not set" ||
	echo "::warning::CONFIG_OPENSSL_ENGINE 仍被打开，openssh 会走 --with-ssl-engine"

if [[ "${WRT_CONFIG:-}" == *"NOWIFI"* ]]; then
	for sym in CONFIG_PACKAGE_wpad-openssl CONFIG_PACKAGE_hostapd-common CONFIG_PACKAGE_kmod-ath11k; do
		if has_sym "$sym=y"; then
			echo "::warning::$WRT_CONFIG 是 NOWIFI 配置，但 $sym 仍被启用（remove_wifi 可能没覆盖到）"
		fi
	done
	if [ -d "package/network/services/hostapd" ] || [ -d "package/firmware/ipq-wifi" ]; then
		echo "::warning::remove_wifi 应该删除 hostapd / ipq-wifi 目录，但源码树里仍存在"
	fi
	# 上游 ipq60xx/target.mk 默认带 kmod-nss-wifi-drv，NOWIFI 下没有 WiFi 可加速
	if has_sym "CONFIG_PACKAGE_kmod-nss-wifi-drv=y"; then
		echo "::error::kmod-nss-wifi-drv 仍被启用 —— 会白编 NSS 固件并多启一个 NSS 核"
		fail=$((fail + 1))
	fi
fi

echo "===== 断言结果：$fail 项失败 ====="
if [ "$fail" -ne 0 ]; then
	echo "::error::配置断言失败（$fail 项），中止构建以免产出缺功能的固件"
	exit 1
fi
echo "配置断言通过"
