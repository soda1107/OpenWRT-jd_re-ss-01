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
CONFIG_PACKAGE_atomdns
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

DAEU_INIT_TREE="package/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
if [ ! -f "$DAEU_INIT_TREE" ]; then
	echo "::error::找不到 $DAEU_INIT_TREE —— Packages.sh 的 init 补丁没打上"
	fail=$((fail + 1))
else
	# 补丁走 awk 临时文件 + mv，mv 不继承权限；执行位丢了固件里 S96 就起不来
	if [ -x "$DAEU_INIT_TREE" ]; then
		echo "  OK    daeuniverse init 可执行（权限 $(stat -c '%a' "$DAEU_INIT_TREE" 2>/dev/null || stat -f '%Lp' "$DAEU_INIT_TREE" 2>/dev/null || echo '?')）"
	else
		echo "::error::$DAEU_INIT_TREE 不可执行 —— Packages.sh 打补丁时丢了执行位，固件里 /etc/init.d/daeuniverse 会 Permission denied"
		fail=$((fail + 1))
	fi
	if [ "$(grep -c '不接管 /tmp/resolv.conf' "$DAEU_INIT_TREE")" -eq 2 ]; then
		echo "  OK    daeuniverse init 已去掉 resolv 劫持"
	else
		echo "::error::$DAEU_INIT_TREE 没有两个 return 0 标记 —— Packages.sh 的 init 补丁没生效，DNS 遮罩会失效"
		fail=$((fail + 1))
	fi
	# 补丁截断（函数体没闭合）时标记数可能刚好还是 2，用 sh -n 兜底
	if ! sh -n "$DAEU_INIT_TREE" 2>/dev/null; then
		echo "::error::$DAEU_INIT_TREE 语法不合法 —— init 补丁把脚本改坏了"
		fail=$((fail + 1))
	fi
fi

# 软链要能落到真实文件且可执行，断链/丢执行位的 overlay 同样是启动失败
if [ -L files/etc/rc.d/S95daeuniverse-cgroup ] && [ -x files/etc/rc.d/S95daeuniverse-cgroup ]; then
	echo "  OK    files/etc/rc.d/S95daeuniverse-cgroup"
elif [ -L files/etc/rc.d/S95daeuniverse-cgroup ]; then
	echo "::error::files/etc/rc.d/S95daeuniverse-cgroup 是符号链接但目标不可执行（$(readlink files/etc/rc.d/S95daeuniverse-cgroup)）—— 开机不会提前开 cgroup 内存控制器"
	fail=$((fail + 1))
else
	echo "::error::files/etc/rc.d/S95daeuniverse-cgroup 不是符号链接 —— 开机不会提前开 cgroup 内存控制器"
	fail=$((fail + 1))
fi

echo "===== 4) dae 必须是 kdae（带 api 段）====="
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

# 已改用 atomdns，smartdns 被 feed 或 profile 重新拉进来时要能看见
for sym in CONFIG_PACKAGE_smartdns CONFIG_PACKAGE_luci-app-smartdns CONFIG_PACKAGE_smartdns-ui; do
	has_sym "$sym=y" && echo "::warning::$sym 又被启用了（已改用 atomdns）"
done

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
		# 显式 =n 压得住 default，压不住 select
		has_sym "CONFIG_ATH11K_NSS_WIFI=y" &&
			echo "::error::根源是 ATH11K_NSS_WIFI，它会 select 这个包，得连它一起关"
		fail=$((fail + 1))
	fi
fi

echo "===== 断言结果：$fail 项失败 ====="
if [ "$fail" -ne 0 ]; then
	echo "::error::配置断言失败（$fail 项），中止构建以免产出缺功能的固件"
	exit 1
fi
echo "配置断言通过"
