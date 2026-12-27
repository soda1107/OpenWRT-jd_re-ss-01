#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

set -uo pipefail

export GIT_TERMINAL_PROMPT=0

WORKSPACE="${GITHUB_WORKSPACE:-$(dirname "$(dirname "$(realpath "$0")")")}"
LOCK_FILE="$WORKSPACE/packages.lock"

REQUIRED_PKGS="argon luci-app-daeuniverse momo openwrt-psnat"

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
		local FOUND_DIRS
		FOUND_DIRS=$(find ../feeds/luci/ ../feeds/packages/ -maxdepth 3 -type d -iname "*$NAME*" 2>/dev/null || true)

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
UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev" "pkg"
UPDATE_PACKAGE "passwall" "Openwrt-Passwall/openwrt-passwall" "main" "pkg"
UPDATE_PACKAGE "passwall2" "Openwrt-Passwall/openwrt-passwall2" "main" "pkg"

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
UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "axonhub gecoosac homeproxy luci-app-timewol luci-app-wolplus luci-app-wolultra"
# 保留 feed 稳定版
rm -rf ./packages/sing-box
#UPDATE_PACKAGE "vnt" "lmq8267/luci-app-vnt" "main"
UPDATE_PACKAGE "luci-app-daeuniverse" "QiuSimons/luci-app-daeuniverse" "master"
UPDATE_PACKAGE "openwrt-psnat" "JohnsonRan/openwrt-psnat" "main"

# Imported packages may still name the retired feed-local Rust helpers.
# Rewrite those declarations to the current OpenWrt core helpers.
MIGRATE_RUST_PACKAGE_HELPERS() {
	local makefile
	while IFS= read -r -d '' makefile; do
		if grep -Fq 'feeds/packages/lang/rust/' "$makefile" || grep -Fxq 'PKG_BUILD_DEPENDS:=rust/host' "$makefile"; then
			sed -i \
				-e "s|\$(TOPDIR)/feeds/packages/lang/rust/rust-package.mk|\$(TOPDIR)/include/rust-package.mk|g" \
				-e "s|\$(TOPDIR)/feeds/packages/lang/rust/rust-host-build.mk|\$(TOPDIR)/include/rust-host-build.mk|g" \
				-e "s|\$(TOPDIR)/feeds/packages/lang/rust/rust-values.mk|\$(TOPDIR)/include/rust-values.mk|g" \
				-e '/^PKG_BUILD_DEPENDS:=rust\/host$/d' \
				"$makefile"
		fi
	done < <(find . -type f -name Makefile -print0)
}
MIGRATE_RUST_PACKAGE_HELPERS

DAEU_INIT=./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse
bash "$WORKSPACE/Scripts/Cores.sh" patch-init "$DAEU_INIT" || exit 1

rm -rf ../feeds/luci/applications/luci-app-{passwall*,mosdns,dockerman,bypass*}
rm -f ./feeds/luci/luci-app-{passwall*,mosdns,dockerman,bypass*}
rm -rf ../feeds/packages/net/v2ray-geodata ./feeds/packages/net/v2ray-geodata \
	./feeds/packages/v2ray-geodata ./v2ray-geodata
# feeds 的 dae 与 kdae 同名，谁生效看扫描顺序
rm -rf ../feeds/packages/net/dae ./feeds/packages/net/dae ./feeds/packages/dae
cp -r "$WORKSPACE/package/v2ray-geodata" ./
rm -rf ./luci-app-dae-core-updater
cp -r "$WORKSPACE/package/luci-app-dae-core-updater" ./ ||
	{ echo "::error::本地插件 luci-app-dae-core-updater 复制失败"; exit 1; }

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
