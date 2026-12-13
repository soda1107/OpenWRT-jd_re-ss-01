#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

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

# gnutls 的 TPM2 探测会拉未声明的 TSS2 依赖
GNUTLS_MK="$FEEDS_PATH/packages/libs/gnutls/Makefile"
if [ -f "$GNUTLS_MK" ] && ! grep -q -- '--without-tpm2' "$GNUTLS_MK"; then
	FIX "gnutls" "$FEEDS_PATH/packages/libs/gnutls" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_MK"
fi

FIX "mini-diskmanager" "$PACKAGE_PATH/luci-app-mini-diskmanager" sed -i "s/services/system/g" \
	"$PACKAGE_PATH/luci-app-mini-diskmanager/luci-app-mini-diskmanager/root/usr/share/luci/menu.d/luci-app-mini-diskmanager.json"

TS_FILE="$(find "$FEEDS_PATH/packages" -maxdepth 3 -type f -wholename '*/tailscale/Makefile' -print -quit 2>/dev/null)"
TS_DIR="$PACKAGE_PATH/luci-app-tailscale"
# 官方包的 init/config 与 luci-app-tailscale 同名同路径，必须删掉这些安装行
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

# atomdns 源包取自 Release：跟最新 tag，并把该版本源包的哈希钉进 Makefile
# （上游哈希表留空会退化成 skip = 不校验；想临时固定版本 export ATOMDNS_TAG_OVERRIDE=v1.0.1）
ATOMDNS_REPO="LianXia233/atomdns-openwrt"
ATOMDNS_ARCH="aarch64_cortex-a53"
ATOMDNS_FALLBACK_VERSION="1.0.1"
ATOMDNS_FALLBACK_SHA256="446144577fd1a26884d14318d970fa16e0d85defa2cd72ce237a7ddc5d8e83c4"
ATOMDNS_MK="$PACKAGE_PATH/atomdns-openwrt/Makefile"
if [ -f "$ATOMDNS_MK" ]; then
	echo " "
	ATOMDNS_TAG="${ATOMDNS_TAG_OVERRIDE:-}"
	for attempt in 1 2 3; do
		[ -n "$ATOMDNS_TAG" ] && break
		ATOMDNS_TAG="$(curl -fsSL --max-time 20 \
			"https://api.github.com/repos/$ATOMDNS_REPO/releases/latest" 2>/dev/null |
			sed -n 's/^[[:space:]]*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
		[ -n "$ATOMDNS_TAG" ] || sleep 3
	done
	if [ -n "$ATOMDNS_TAG" ]; then
		ATOMDNS_VERSION="${ATOMDNS_TAG#v}"
		ATOMDNS_SHA256="$(curl -fsSL --max-time 30 --retry 3 --retry-delay 5 \
			"https://github.com/$ATOMDNS_REPO/releases/download/$ATOMDNS_TAG/SOURCE_SHA256SUMS" 2>/dev/null |
			awk -v want="atomdns-openwrt-$ATOMDNS_VERSION-$ATOMDNS_ARCH.tar.gz" \
				'$2 == want && length($1) == 64 && $1 ~ /^[0-9a-f]+$/ { print $1; exit }')"
		[ -n "$ATOMDNS_SHA256" ] ||
			echo "::warning::$ATOMDNS_TAG 的 SOURCE_SHA256SUMS 里没有 $ATOMDNS_ARCH 的源包"
	fi
	if [ -z "${ATOMDNS_VERSION:-}" ] || [ -z "${ATOMDNS_SHA256:-}" ]; then
		echo "::warning::atomdns 最新版本取不到，退回 $ATOMDNS_FALLBACK_VERSION"
		ATOMDNS_VERSION="$ATOMDNS_FALLBACK_VERSION"
		ATOMDNS_SHA256="$ATOMDNS_FALLBACK_SHA256"
	fi
	if ! printf '%s' "$ATOMDNS_VERSION" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
		echo "::error::atomdns 版本号 '$ATOMDNS_VERSION' 非法（tag 应该形如 v1.0.1）"
		exit 1
	fi
	sed -i -E \
		-e "s|^PKG_VERSION\?=.*|PKG_VERSION?=$ATOMDNS_VERSION|" \
		-e "s|^PKG_HASH\.$ATOMDNS_ARCH:=.*|PKG_HASH.$ATOMDNS_ARCH:=$ATOMDNS_SHA256|" \
		"$ATOMDNS_MK"
	if grep -qx "PKG_HASH.$ATOMDNS_ARCH:=$ATOMDNS_SHA256" "$ATOMDNS_MK"; then
		echo "atomdns has been pinned!（$ATOMDNS_VERSION / $ATOMDNS_ARCH / $ATOMDNS_SHA256）"
		# 版本随构建浮动，写进 packages.lock 才能事后对上号
		[ -f "$WORKSPACE/packages.lock" ] &&
			echo "atomdns-release $ATOMDNS_REPO $ATOMDNS_TAG $ATOMDNS_SHA256" >>"$WORKSPACE/packages.lock"
	else
		echo "::error::atomdns 的 PKG_HASH 没被 pin 上 —— 上游改了变量名，源包下载将不做校验"
		exit 1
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
