#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

set -uo pipefail

export GIT_TERMINAL_PROMPT=0

WORKSPACE="${GITHUB_WORKSPACE:-$(dirname "$(dirname "$(realpath "$0")")")}"
LOCK_FILE="$WORKSPACE/packages.lock"

REQUIRED_PKGS="argon luci-app-daeuniverse kixdns"

CLONE_FAILED=0
CLONE_WARNED=0
CLONE_OK=0

is_required() {
	case " $REQUIRED_PKGS " in
	*" $1 "*) return 0 ;;
	*) return 1 ;;
	esac
}

: >"$LOCK_FILE"

UPDATE_PACKAGE() {
	local PKG_NAME=$1
	local PKG_REPO=$2
	local PKG_BRANCH=$3
	local PKG_SPECIAL=${4:-}
	local PKG_LIST=("$PKG_NAME" ${5:-})
	local REPO_NAME=${PKG_REPO#*/}

	echo " "

	for NAME in "${PKG_LIST[@]}"; do
		echo "Search directory: $NAME"
		local FOUND_DIRS=$(find ../feeds/luci/ ../feeds/packages/ -maxdepth 3 -type d -iname "*$NAME*" 2>/dev/null || true)

		if [ -n "$FOUND_DIRS" ]; then
			while read -r DIR; do
				[ -n "$DIR" ] || continue
				rm -rf "$DIR"
				echo "Delete directory: $DIR"
			done <<<"$FOUND_DIRS"
		else
			echo "Not found directory: $NAME"
		fi
	done

	local attempt ok=0
	for attempt in 1 2; do
		rm -rf "./$REPO_NAME"
		if git clone --depth=1 --single-branch --branch "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "$REPO_NAME"; then
			ok=1
			break
		fi
		echo "::warning::clone $PKG_REPO@$PKG_BRANCH 第 $attempt 次失败"
		sleep 5
	done

	if [ "$ok" -ne 1 ]; then
		echo "::error::无法克隆 $PKG_REPO@$PKG_BRANCH —— 对应插件不会进入固件"
		echo "$PKG_NAME $PKG_REPO $PKG_BRANCH CLONE-FAILED" >>"$LOCK_FILE"
		if is_required "$PKG_NAME"; then
			CLONE_FAILED=$((CLONE_FAILED + 1))
		else
			CLONE_WARNED=$((CLONE_WARNED + 1))
		fi
		return 1
	fi

	CLONE_OK=$((CLONE_OK + 1))
	echo "$PKG_NAME $PKG_REPO $PKG_BRANCH $(git -C "$REPO_NAME" rev-parse --short HEAD 2>/dev/null || echo unknown)" >>"$LOCK_FILE"

	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find ./$REPO_NAME/*/ -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./ \; || true
		rm -rf ./$REPO_NAME/
	elif [[ "$PKG_SPECIAL" == "name" ]]; then
		mv -f "$REPO_NAME" "$PKG_NAME"
	fi
}

# 第4参数 pkg=提取单包 / name=重命名；第5参数=顺带删同名 feeds 包
UPDATE_PACKAGE "argon" "sbwml/luci-theme-argon" "openwrt-25.12"
UPDATE_PACKAGE "kucat" "sirpdboy/luci-theme-kucat" "master"
UPDATE_PACKAGE "kucat-config" "sirpdboy/luci-app-kucat-config" "master"
UPDATE_PACKAGE "noobwrt" "nooblk-98/luci-theme-noobwrt" "master"
UPDATE_PACKAGE "shadcn" "eamonxg/luci-theme-shadcn" "main"
UPDATE_PACKAGE "theme-fluent" "LazuliKao/luci-theme-fluent" "main"
UPDATE_PACKAGE "footstrap" "VizzleTF/luci-theme-footstrap" "main"
if [ -d ./luci-theme-footstrap/luci-theme-footstrap ]; then
	rm -rf ./footstrap.tmp
	mv ./luci-theme-footstrap ./footstrap.tmp &&
		mv ./footstrap.tmp/luci-theme-footstrap ./luci-theme-footstrap &&
		rm -rf ./footstrap.tmp ||
		echo "::error::footstrap 包目录提取失败"
fi

UPDATE_PACKAGE "momo" "nikkinikki-org/OpenWrt-momo" "main"
UPDATE_PACKAGE "nikki" "nikkinikki-org/OpenWrt-nikki" "main"
UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev" "pkg"
UPDATE_PACKAGE "passwall" "Openwrt-Passwall/openwrt-passwall" "main" "pkg"
UPDATE_PACKAGE "passwall2" "Openwrt-Passwall/openwrt-passwall2" "main" "pkg"

UPDATE_PACKAGE "luci-app-tailscale" "asvow/luci-app-tailscale" "main"

#UPDATE_PACKAGE "athena-led" "unraveloop/JDC-AX6600-Athena-LED-Controller" "main"
UPDATE_PACKAGE "ddns-go" "sirpdboy/luci-app-ddns-go" "main"
UPDATE_PACKAGE "diskman" "sbwml/luci-app-diskman" "main"
UPDATE_PACKAGE "diskmanager" "4IceG/luci-app-mini-diskmanager" "main"
UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"
UPDATE_PACKAGE "mosdns" "sbwml/luci-app-mosdns" "v5" "" "v2dat"
UPDATE_PACKAGE "netspeedtest" "sirpdboy/netspeedtest" "main" "" "homebox ookla-speedtest"
UPDATE_PACKAGE "netwizard" "sirpdboy/luci-app-netwizard" "main"
UPDATE_PACKAGE "openlist2" "sbwml/luci-app-openlist2" "main"
UPDATE_PACKAGE "partexp" "sirpdboy/luci-app-partexp" "main"
UPDATE_PACKAGE "qbittorrent" "sbwml/luci-app-qbittorrent" "master" "" "qt6base qt6tools rblibtorrent"
UPDATE_PACKAGE "qmodem" "FUjr/QModem" "main"
UPDATE_PACKAGE "quickfile" "sbwml/luci-app-quickfile" "main"
UPDATE_PACKAGE "timecontrol" "sirpdboy/luci-app-timecontrol" "main"
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "axonhub gecoosac sing-box luci-app-homeproxy luci-app-timewol luci-app-wolplus luci-app-wolultra"
#UPDATE_PACKAGE "vnt" "lmq8267/luci-app-vnt" "main"
UPDATE_PACKAGE "luci-app-daeuniverse" "QiuSimons/luci-app-daeuniverse" "master"

DAEU_INIT=./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse
bash "$WORKSPACE/Scripts/Cores.sh" patch-init "$DAEU_INIT" || exit 1

# kixdns 三件套：一次克隆后拆出三个子包；父目录与子包同名，先改临时名避免冲突
UPDATE_PACKAGE "kixdns" "JohnsonRan/luci-app-kixdns" "main"
KIX_REPO=luci-app-kixdns
for d in kixdns kixdns-stats luci-app-kixdns; do
	[ -d "$KIX_REPO/$d" ] || { echo "::error::kixdns 仓库缺少子包 $d"; exit 1; }
done
mv "$KIX_REPO" kixdns-src.tmp
for d in kixdns kixdns-stats luci-app-kixdns; do
	mv "kixdns-src.tmp/$d" "./$d" || { echo "::error::拆出 $d 失败"; exit 1; }
done
rm -rf kixdns-src.tmp

# 核心是预编译二进制，版本与哈希必须钉住（上游 Makefile 靠 prebuilt/kixdns 走免 Rust 路径）
KIX_BIN=./kixdns/prebuilt/kixdns
KIX_SHA=37f1bba4d8c5ba9301530b3077aef50572ae3c9a50a7ed75dcf7e13aac484ad5
mkdir -p ./kixdns/prebuilt
curl --retry 3 --connect-timeout 15 --max-time 300 -fsSL \
	-o "$KIX_BIN" \
	"https://github.com/olicesx/kixdns/releases/download/v0.2.0/kixdns-linux-arm64-musl" ||
	{ echo "::error::kixdns 预编译二进制下载失败"; exit 1; }
kix_sha() {
	if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
[ "$(kix_sha "$KIX_BIN")" = "$KIX_SHA" ] ||
	{ echo "::error::kixdns sha256 不匹配 —— 拒绝未校验的核心"; exit 1; }
KIX_ELF="$(od -An -tx1 -N20 "$KIX_BIN" 2>/dev/null | tr -d ' \n')"
[ "${#KIX_ELF}" -ge 40 ] && [ "${KIX_ELF:0:8}" = "7f454c46" ] &&
	[ "${KIX_ELF:8:2}" = "02" ] && [ "${KIX_ELF:10:2}" = "01" ] &&
	[ "${KIX_ELF:36:4}" = "b700" ] ||
	{ echo "::error::kixdns 不是 aarch64 静态 ELF"; exit 1; }
chmod 0755 "$KIX_BIN"
[ -s "$KIX_BIN" ] || { echo "::error::kixdns/prebuilt/kixdns 为空"; exit 1; }
grep -qxF 'PKG_VERSION:=0.2.0' ./kixdns/Makefile ||
	{ echo "::error::kixdns Makefile 版本不是 0.2.0 —— 请同步更新预编译二进制"; exit 1; }

rm -rf ../feeds/luci/applications/luci-app-{passwall*,mosdns,dockerman,bypass*}
rm -f ./feeds/luci/luci-app-{passwall*,mosdns,dockerman,bypass*}
rm -rf ../feeds/packages/net/v2ray-geodata
rm -rf ./feeds/packages/net/v2ray-geodata
rm -rf ./feeds/packages/v2ray-geodata
rm -rf ./v2ray-geodata
# feeds 的 dae 与 kdae 同名，谁生效看扫描顺序
rm -rf ../feeds/packages/net/dae
rm -rf ./feeds/packages/net/dae
rm -f ./feeds/packages/dae
cp -r "$WORKSPACE/package/v2ray-geodata" ./

if [ -d ./luci-app-daeuniverse ]; then
	LOCK_FILE="$LOCK_FILE" "$WORKSPACE/Scripts/Cores.sh" prebuilt ./luci-app-daeuniverse ||
		echo "::warning::预编译核心不可用，dae / honk 将源码编译"
fi

if [ -f "$WORKSPACE/Scripts/PRIVATE.sh" ]; then
	echo " "
	echo "Applying private packages from PRIVATE.sh..."
	source "$WORKSPACE/Scripts/PRIVATE.sh"
fi

echo " "
echo "===== 包克隆汇总：成功 $CLONE_OK，必需失败 $CLONE_FAILED，非必需失败 $CLONE_WARNED ====="
echo "锁定清单已写入：$LOCK_FILE"
if [ "$CLONE_WARNED" -ne 0 ]; then
	echo "::warning::$CLONE_WARNED 个非必需包克隆失败，固件中不会有这些插件"
fi
if [ "$CLONE_FAILED" -ne 0 ]; then
	echo "::error::$CLONE_FAILED 个必需包克隆失败（$REQUIRED_PKGS），构建中止"
	exit 1
fi
