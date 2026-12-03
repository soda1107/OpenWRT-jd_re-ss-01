#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 以 cwd=./wrt/package/ 调用
PACKAGE_PATH="$(pwd)"
FEEDS_PATH="$PACKAGE_PATH/../feeds"
WORKSPACE="${GITHUB_WORKSPACE:-$(dirname "$(dirname "$(realpath "$0")")")}"


FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	[ -d "$GUARD" ] || return 0

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

FIX "theme-argon" "$PACKAGE_PATH/luci-theme-argon" sed -i \
	"s/primary '.*'/primary '#31a1a1'/g; s/'0.2'/'0.5'/g; s/'none'/'bing'/g; s/'600'/'normal'/g" \
	"$PACKAGE_PATH/luci-theme-argon/luci-app-argon-config/root/etc/config/argon"

FIX "mini-diskmanager" "$PACKAGE_PATH/luci-app-mini-diskmanager" sed -i "s/services/system/g" \
	"$PACKAGE_PATH/luci-app-mini-diskmanager/luci-app-mini-diskmanager/root/usr/share/luci/menu.d/luci-app-mini-diskmanager.json"

TS_FILE="$(find "$FEEDS_PATH/packages" -maxdepth 3 -type f -wholename '*/tailscale/Makefile' -print -quit 2>/dev/null)"
if [ -f "$TS_FILE" ]; then
	echo " "
	if sed -i '/\/files/d' "$TS_FILE"; then
		echo "tailscale has been fixed!"
	else
		echo "tailscale fix failed; continuing!"
	fi
fi

# openssh 10.6p2 的 misc.c 无条件 include <nlist.h>，musl 无此头
OSSH_MK="$PACKAGE_PATH/feeds/packages/openssh/Makefile"
if [ ! -f "$OSSH_MK" ]; then
	echo "::warning::找不到 $OSSH_MK，跳过 openssh 的 nlist.h 修补"
elif ! grep -qF '<nlist\.h>' "$OSSH_MK"; then
	echo " "
	OSSH_HOOK="$OSSH_MK.hook"
	printf '%s\n' \
		'define Build/Prepare' \
		"	\$(call Build/Prepare/Default)" \
		"	sed -i '/<nlist\.h>/d' \$(PKG_BUILD_DIR)/misc.c" \
		'endef' >"$OSSH_HOOK"
	# 钩子必须排在 BuildPackage 求值之前，否则 Build/Prepare 已展开
	if awk -v hook="$OSSH_HOOK" '
		BEGIN { while ((getline line < hook) > 0) block = block line "\n" }
		!done && index($0, "$(eval $(call BuildPackage") == 1 { printf "%s", block; done = 1 }
		{ print }' "$OSSH_MK" >"$OSSH_HOOK.new" && grep -qF '<nlist\.h>' "$OSSH_HOOK.new"; then
		cat "$OSSH_HOOK.new" >"$OSSH_MK"
		echo "openssh nlist.h has been fixed!"
	else
		echo "::error::openssh 的 Build/Prepare 钩子写入失败"
		exit 1
	fi
	rm -f "$OSSH_HOOK" "$OSSH_HOOK.new"
fi

# hotplug 与 cgroup-memory 随 daeuniverse 包进固件
HONK_HOTPLUG_SRC="$WORKSPACE/files/etc/hotplug.d/iface/99-honk-lan-route"
CGROUP_MEM_SRC="$WORKSPACE/files/usr/libexec/cgroup-memory"
DAEU_ROOT="$PACKAGE_PATH/luci-app-daeuniverse/luci-app-daeuniverse/root"
if [ -d "$DAEU_ROOT" ]; then
	echo " "
	if mkdir -p "$DAEU_ROOT/etc/hotplug.d/iface" "$DAEU_ROOT/usr/libexec" &&
		install -m 755 "$HONK_HOTPLUG_SRC" "$DAEU_ROOT/etc/hotplug.d/iface/99-honk-lan-route" &&
		install -m 755 "$CGROUP_MEM_SRC" "$DAEU_ROOT/usr/libexec/cgroup-memory"; then
		echo "honk-lan-route hotplug and cgroup-memory helper have been installed!"
	else
		echo "::error::honk-lan-route hotplug / cgroup-memory 安装失败"
		exit 1
	fi
fi

MINIUPNPD_DIR="$FEEDS_PATH/packages/net/miniupnpd"
MINIUPNPD_MK="$MINIUPNPD_DIR/Makefile"
MINIUPNPD_BAD_020_SHA="4e0f8ddf58cb130044a5f3b92bdf3a8859f8c15e0edbcbcb2b8df42f99e41da1"
if [ -f "$MINIUPNPD_MK" ] && [ -f "$MINIUPNPD_DIR/patches/020-descr-filter-fix.patch" ]; then
	echo " "
	MUPNP_VER="$(sed -n 's/^PKG_VERSION:=//p' "$MINIUPNPD_MK" | head -n 1 | tr -d '\r[:space:]')"
	if command -v sha256sum >/dev/null 2>&1; then
		MUPNP_SHA="$(sha256sum "$MINIUPNPD_DIR/patches/020-descr-filter-fix.patch" | cut -d' ' -f1)"
	else
		MUPNP_SHA="$(shasum -a 256 "$MINIUPNPD_DIR/patches/020-descr-filter-fix.patch" | cut -d' ' -f1)"
	fi
	if [ "$MUPNP_SHA" = "$MINIUPNPD_BAD_020_SHA" ] && [ -n "$MUPNP_VER" ] &&
		[ "$(printf '%s\n' "2.3.11" "$MUPNP_VER" | sort -V | head -n 1)" = "2.3.11" ]; then
		rm -rf "$MINIUPNPD_DIR/patches"
		echo "miniupnpd $MUPNP_VER: dropped stale patches (already merged upstream)!"
	else
		echo "miniupnpd ${MUPNP_VER:-unknown}: patches kept as is"
	fi
fi
