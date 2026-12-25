#!/bin/bash
# SPDX-License-Identifier: MIT
# defconfig 会静默丢掉源缺失的包；只查入口包，依赖与编译错误由 Kconfig / make 兜底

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
	CONFIG_PACKAGE_luci-app-psnat; do
	grep -qx "$sym=y" "$CONFIG_FILE" || {
		echo "::error::$sym 未进入 $CONFIG_FILE —— 包源克隆失败、Makefile 未被扫描或依赖未满足"
		fail=$((fail + 1))
	}
done

[ "$fail" -eq 0 ] || exit 1
echo "配置入口包检查通过"
