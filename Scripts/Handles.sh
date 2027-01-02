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

# 给 naive 加 prompt =n 生效
SB_MK=""
for cand in ./package/feeds/packages/sing-box/Makefile ../feeds/packages/net/sing-box/Makefile ../package/feeds/packages/sing-box/Makefile; do
	if [ -f "$cand" ] && grep -q 'config SING_BOX_BUILD_NAIVE_OUTBOUND' "$cand"; then SB_MK="$cand"; break; fi
done
if [ -n "$SB_MK" ]; then
	perl -0pi -e 's/(config SING_BOX_BUILD_NAIVE_OUTBOUND\n)\s*def_bool y/$1  bool "Build with naive outbound support"\n  default y/' "$SB_MK"
	grep -q 'bool "Build with naive outbound support"' "$SB_MK" || { echo "::error::sing-box NAIVE_OUTBOUND prompt patch failed"; exit 1; }
else
	echo "::error::sing-box Makefile not found for NAIVE_OUTBOUND patch"; exit 1
fi
