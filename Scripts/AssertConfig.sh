#!/bin/bash
# SPDX-License-Identifier: MIT
# 只断言「必须存在」的条目：缺任何一项都说明前置脚本没生效，直接中止构建

set -uo pipefail

CONFIG_FILE="${1:-.config}"
[ -f "$CONFIG_FILE" ] || { echo "::error::找不到 $CONFIG_FILE，请在 OpenWrt 源码树根目录运行"; exit 1; }

THEME="${WRT_THEME:-argon}"
fail=0

ok() { echo "  OK    $1"; }
bad() { echo "::error::$1"; fail=$((fail + 1)); }

REQUIRED="
CONFIG_PACKAGE_dae
CONFIG_PACKAGE_honk
CONFIG_PACKAGE_luci-app-daeuniverse
CONFIG_PACKAGE_luci-app-dae-core-updater
CONFIG_PACKAGE_luci-theme-$THEME
CONFIG_PACKAGE_luci-theme-footstrap
CONFIG_PACKAGE_luci-app-tailscale
CONFIG_PACKAGE_tailscale
CONFIG_PACKAGE_v2ray-geoip
CONFIG_PACKAGE_v2ray-geosite
CONFIG_PACKAGE_clash-rs
CONFIG_PACKAGE_nikki-rs
CONFIG_PACKAGE_luci-app-nikki-rs
CONFIG_PACKAGE_luci-i18n-nikki-rs-zh-cn
CONFIG_PACKAGE_yq
CONFIG_PACKAGE_kmod-dummy
CONFIG_DAEU_WITH_DAE
CONFIG_DAEU_WITH_HONK
CONFIG_HONK_USE_KERNEL_BTF
"
# 只有 argon 带 -config 包
[ "$THEME" = "argon" ] && REQUIRED="$REQUIRED
CONFIG_PACKAGE_luci-app-argon-config"

for sym in $REQUIRED; do
	grep -qx "$sym=y" "$CONFIG_FILE" && ok "$sym" ||
		bad "$sym 未进入 $CONFIG_FILE —— 包源克隆失败或依赖未满足"
done

# cat_kernel_config 写进去的 BTF/BPF 前置，缺了 dae 起不来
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
		grep -qxE "$pat" "$KFRAG" && ok "$pat" ||
			bad "$KFRAG 缺少 $pat —— 内核配置没写进去，dae 将无法启动"
	done
else
	bad "找不到内核 fragment $KFRAG —— cat_kernel_config 没有生效"
fi

for f in \
	files/etc/hotplug.d/iface/99-honk-lan-route \
	files/etc/init.d/daeuniverse-cgroup \
	files/etc/uci-defaults/99-ppe-offload \
	files/etc/rc.d/S95daeuniverse-cgroup; do
	[ -x "$f" ] && ok "$f" || bad "$f 缺失或不可执行 —— Handles.sh 没把仓库 files/ 同步过来"
done

DAEU_INIT="package/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
if [ -x "$DAEU_INIT" ] && [ "$(grep -c '不接管 /tmp/resolv.conf' "$DAEU_INIT" 2>/dev/null)" -eq 2 ]; then
	ok "daeuniverse init 已去掉 resolv 劫持"
else
	bad "$DAEU_INIT 缺失、不可执行或补丁没打上 —— DNS 遮罩会失效"
fi

# feeds 的同名 dae 是上游版，无 api 段
DAE_MK="package/luci-app-daeuniverse/dae/Makefile"
grep -q 'olicesx/dae' "$DAE_MK" 2>/dev/null && ok "dae = kdae" ||
	bad "找不到 kdae 的 dae 包（$DAE_MK 不含 olicesx/dae）"

NIKKI_RS_DIR="package/OpenWrt-nikki-rs"
if [ -f "$NIKKI_RS_DIR/clash-rs/Makefile" ] &&
	[ -f "$NIKKI_RS_DIR/nikki-rs/Makefile" ] &&
	[ -f "$NIKKI_RS_DIR/luci-app-nikki-rs/Makefile" ]; then
	ok "Nikki RS 包源已就位"
else
	bad "package/OpenWrt-nikki-rs 缺失 —— Packages.sh 没克隆 CHKayanami/OpenWrt-nikki-rs"
fi

UPD_ROOT="package/luci-app-dae-core-updater/root"
if [ -x "$UPD_ROOT/usr/libexec/dae-core-updater" ] &&
	[ -x "$UPD_ROOT/usr/libexec/rpcd/luci.dae-core-updater" ] &&
	[ -f "$UPD_ROOT/usr/share/luci/menu.d/luci-app-dae-core-updater.json" ] &&
	[ -f "$UPD_ROOT/usr/share/rpcd/acl.d/luci-app-dae-core-updater.json" ] &&
	[ -f "$UPD_ROOT/www/luci-static/resources/view/dae-core-updater/updater.js" ]; then
	ok "核心更新插件文件齐全"
else
	bad "package/luci-app-dae-core-updater 缺失文件 —— Packages.sh 没把插件同步进构建树"
fi

[ "$fail" -eq 0 ] || { echo "::error::配置断言失败（$fail 项），中止构建以免产出缺功能的固件"; exit 1; }
echo "配置断言通过"
