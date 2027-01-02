#!/bin/bash
# SPDX-License-Identifier: MIT
# 检查入口包与显式 =y 请求，防上游删包被 defconfig 静默丢弃

set -uo pipefail

CONFIG_FILE="${1:-.config}"
[ -f "$CONFIG_FILE" ] || { echo "::error::找不到 $CONFIG_FILE，请在 OpenWrt 源码树根目录运行"; exit 1; }

fail=0
for sym in \
	CONFIG_PACKAGE_luci-app-daeuniverse \
	CONFIG_PACKAGE_dae \
	CONFIG_PACKAGE_honk \
	CONFIG_PACKAGE_luci-app-dae-core-updater \
	CONFIG_PACKAGE_luci-app-momo \
	CONFIG_PACKAGE_sing-box \
	CONFIG_PACKAGE_luci-app-psnat \
	CONFIG_PACKAGE_luci-app-upnp \
	CONFIG_PACKAGE_luci-theme-argon \
	CONFIG_PACKAGE_luci-app-argon-config \
	CONFIG_PACKAGE_v2ray-geoip \
	CONFIG_PACKAGE_v2ray-geosite; do
	grep -qx "$sym=y" "$CONFIG_FILE" || {
		echo "::error::$sym 未进入 $CONFIG_FILE —— 包源克隆失败、Makefile 未被扫描或依赖未满足"
		fail=$((fail + 1))
	}
done

# Check Package field in tmp/.packageinfo to distinguish removed sources from Kconfig dependency convergence
pkg_index_present() {
	local pkg="$1" info
	for info in tmp/.packageinfo tmp/info/.packageinfo-*; do
		[ -f "$info" ] || continue
		grep -Fqx "Package: $pkg" "$info" 2>/dev/null && return 0
	done
	return 1
}

if [ -n "${WRT_CONFIG:-}" ] && [ -n "${GITHUB_WORKSPACE:-}" ]; then
	dropped_err=""
	missing_pkg=""
	for cfg in "$GITHUB_WORKSPACE/Config/GENERAL.txt" "$GITHUB_WORKSPACE/Config/${WRT_CONFIG}.txt"; do
		[ -f "$cfg" ] || continue
		while IFS= read -r sym; do
			grep -qx "$sym=y" "$CONFIG_FILE" && continue
			pkg="${sym#CONFIG_PACKAGE_}"
			if pkg_index_present "$pkg"; then
				missing_pkg="$missing_pkg $pkg"
			else
				dropped_err="$dropped_err $pkg"
			fi
		done < <(sed -n 's/^\(CONFIG_PACKAGE_[A-Za-z0-9_.-]*\)=y$/\1/p' "$cfg" | sort -u)
	done
	if [ -n "$dropped_err" ]; then
		echo "::error::以下显式启用的包在 defconfig 后丢失且包索引中不存在（可能已被上游删除）：$dropped_err"
		fail=$((fail + 1))
	fi
	if [ -n "$missing_pkg" ]; then
		echo "::warning::以下显式启用的包存在但未选中 =y（可能因 Kconfig 依赖收敛）：$missing_pkg"
	fi
fi

[ "$fail" -eq 0 ] || exit 1
echo "配置入口包检查通过"
