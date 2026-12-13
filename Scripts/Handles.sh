#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

PACKAGE_PATH="$(pwd)"
FEEDS_PATH="$PACKAGE_PATH/../feeds"
WORKSPACE="${GITHUB_WORKSPACE:-$(dirname "$(dirname "$(realpath "$0")")")}"

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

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

# gnutls 的 TPM2 探测会拉未声明的 TSS2 依赖
GNUTLS_MK="$FEEDS_PATH/packages/libs/gnutls/Makefile"
if [ -f "$GNUTLS_MK" ] && ! grep -q -- '--without-tpm2' "$GNUTLS_MK"; then
	FIX "gnutls" "$FEEDS_PATH/packages/libs/gnutls" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_MK"
fi

FIX "mini-diskmanager" "$PACKAGE_PATH/luci-app-mini-diskmanager" sed -i "s/services/system/g" \
	"$PACKAGE_PATH/luci-app-mini-diskmanager/luci-app-mini-diskmanager/root/usr/share/luci/menu.d/luci-app-mini-diskmanager.json"

TS_FILE="$(find "$FEEDS_PATH/packages" -maxdepth 3 -type f -wholename '*/tailscale/Makefile' -print -quit 2>/dev/null)"
TS_DIR="$PACKAGE_PATH/luci-app-tailscale"
# 官方 tailscale 与 luci-app-tailscale 装同一批 init/config，删掉官方那几行
if [ -f "$TS_FILE" ] && [ -d "$TS_DIR" ]; then
	echo " "
	[ -n "$(find "$TS_DIR" -path '*/init.d/tailscale' -print -quit 2>/dev/null)" ] &&
		[ -n "$(find "$TS_DIR" -path '*/config/tailscale' -print -quit 2>/dev/null)" ] ||
		{ echo "::error::luci-app-tailscale 缺少 init.d/tailscale 或 config/tailscale，无法判断是否与官方包冲突"; exit 1; }
	before="$(grep -cE 'etc/(init\.d|config)/tailscale' "$TS_FILE" 2>/dev/null || true)"
	before="${before:-0}"
	sed -i -E '/(tailscale\.(init|conf)|(init\.d|config)\/tailscale)/d' "$TS_FILE"
	after="$(grep -cE 'etc/(init\.d|config)/tailscale' "$TS_FILE" 2>/dev/null || true)"
	after="${after:-0}"
	if [ "$after" -eq 0 ]; then
		echo "tailscale has been fixed!（删除 $before 行）"
	else
		echo "::error::tailscale 补丁未生效：仍有 $after 行指向 /etc/init.d 或 /etc/config"
		exit 1
	fi
elif [ -f "$TS_FILE" ]; then
	echo "::warning::luci-app-tailscale 未就位，保留官方 tailscale 的 init/config"
fi

# atomdns 只跟最新 Release，不锁版本也不校验哈希
ATOMDNS_MK="$PACKAGE_PATH/atomdns-openwrt/Makefile"
ATOMDNS_TAG=""
if [ -f "$ATOMDNS_MK" ]; then
	ATOMDNS_TAG="$(curl -fsSL --max-time 20 \
		"https://api.github.com/repos/LianXia233/atomdns-openwrt/releases/latest" 2>/dev/null |
		sed -n 's/^[[:space:]]*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
	if [ -n "$ATOMDNS_TAG" ]; then
		sed -i -E "s|^PKG_VERSION\?=.*|PKG_VERSION?=${ATOMDNS_TAG#v}|" "$ATOMDNS_MK"
		echo "atomdns: ${ATOMDNS_TAG#v}（最新 Release）"
	else
		echo "::warning::取不到 atomdns 最新 tag，沿用上游 Makefile 默认版本"
	fi
fi

FILES_DST="$PACKAGE_PATH/../files"
if mkdir -p "$FILES_DST" && cp -Rp "$WORKSPACE/files/." "$FILES_DST/"; then
	echo " "
	echo "workspace files/ synced to $(cd "$FILES_DST" && pwd)"
else
	echo "::error::同步 $WORKSPACE/files 到 $FILES_DST 失败"
	exit 1
fi

MINIUPNPD_DIR="$FEEDS_PATH/packages/net/miniupnpd"
MINIUPNPD_MK="$MINIUPNPD_DIR/Makefile"
MINIUPNPD_BAD_020_SHA="4e0f8ddf58cb130044a5f3b92bdf3a8859f8c15e0edbcbcb2b8df42f99e41da1"
if [ -f "$MINIUPNPD_MK" ] && [ -f "$MINIUPNPD_DIR/patches/020-descr-filter-fix.patch" ]; then
	echo " "
	MUPNP_VER="$(sed -n 's/^PKG_VERSION:=//p' "$MINIUPNPD_MK" | head -n 1 | tr -d '\r[:space:]')"
	MUPNP_SHA="$(sha256_of "$MINIUPNPD_DIR/patches/020-descr-filter-fix.patch")"
	if [ "$MUPNP_SHA" = "$MINIUPNPD_BAD_020_SHA" ] && [ -n "$MUPNP_VER" ] &&
		[ "$(printf '%s\n' "2.3.11" "$MUPNP_VER" | sort -V | head -n 1)" = "2.3.11" ]; then
		rm -rf "$MINIUPNPD_DIR/patches"
		echo "miniupnpd $MUPNP_VER: dropped stale patches (already merged upstream)!"
	else
		echo "miniupnpd ${MUPNP_VER:-unknown}: patches kept as is"
	fi
fi
