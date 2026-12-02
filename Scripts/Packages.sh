#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

set -uo pipefail

#避免 clone 卡在认证提示
export GIT_TERMINAL_PROMPT=0

WORKSPACE="${GITHUB_WORKSPACE:-$(dirname "$(dirname "$(realpath "$0")")")}"
LOCK_FILE="$WORKSPACE/packages.lock"

REQUIRED_PKGS="argon luci-app-daeuniverse"

CLONE_FAILED=0   #必需包失败数
CLONE_WARNED=0   #非必需包失败数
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
	local PKG_LIST=("$PKG_NAME" ${5:-})  # 第5个参数为自定义名称列表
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

# 第4参数：pkg=提取单包，name=重命名；第5参数=顺带删除 feeds 中同名旧包
UPDATE_PACKAGE "argon" "sbwml/luci-theme-argon" "openwrt-25.12"
UPDATE_PACKAGE "kucat" "sirpdboy/luci-theme-kucat" "master"
UPDATE_PACKAGE "kucat-config" "sirpdboy/luci-app-kucat-config" "master"
UPDATE_PACKAGE "noobwrt" "nooblk-98/luci-theme-noobwrt" "master"
UPDATE_PACKAGE "shadcn" "eamonxg/luci-theme-shadcn" "main"
UPDATE_PACKAGE "theme-fluent" "LazuliKao/luci-theme-fluent" "main"
UPDATE_PACKAGE "footstrap" "VizzleTF/luci-theme-footstrap" "main"
# footstrap 的包在仓库子目录里，且与仓库同名，pkg 模式会因自拷贝失败，只能手工提出来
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
#上游已删库/私有，启用前先确认
#UPDATE_PACKAGE "vnt" "lmq8267/luci-app-vnt" "main"
UPDATE_PACKAGE "luci-app-daeuniverse" "QiuSimons/luci-app-daeuniverse" "master"

# 掏空会顶掉 dnsmasq 上游的 DNS 遮罩，并在起实例前打开内存控制器（见 /etc/init.d/cgroup-memory）
DAEU_INIT=./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse
if [ -f "$DAEU_INIT" ]; then
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			print
			print "    return 0  # 不接管 /tmp/resolv.conf，dnsmasq 的上游交给 netifd"
			skip = 1
			next
		}
		skip && /^[[:space:]]*\}[[:space:]]*$/ {
			skip = 0
			print
			next
		}
		skip {
			next
		}
		/^[[:space:]]*procd_open_instance "\$CONF"$/ && !done {
			print "    [ -x /etc/init.d/cgroup-memory ] && /etc/init.d/cgroup-memory start"
			done = 1
		}
		{ print }
	' "$DAEU_INIT" >"$DAEU_INIT.new" && mv "$DAEU_INIT.new" "$DAEU_INIT"
	if [ "$(grep -c '不接管 /tmp/resolv.conf' "$DAEU_INIT")" -ne 2 ] ||
		! grep -q 'cgroup-memory start' "$DAEU_INIT"; then
		echo "::error::luci-app-daeuniverse 的 init 打补丁失败 —— 上游结构变了，DNS 遮罩/内存面板都没生效"
	fi
else
	echo "::error::找不到 $DAEU_INIT —— luci-app-daeuniverse 的 init 补丁没打上"
fi

UPDATE_VERSION() {
	local PKG_NAME=$1
	local PKG_MARK=${2:-false}
	local PKG_FILES=$(find ./ ../feeds/packages/ -maxdepth 3 -type f -wholename "*/$PKG_NAME/Makefile")

	if [ -z "$PKG_FILES" ]; then
		echo "$PKG_NAME not found!"
		return
	fi

	echo -e "\n$PKG_NAME version update has started!"

	for PKG_FILE in $PKG_FILES; do
		local PKG_REPO=$(grep -Po "PKG_SOURCE_URL:=https://.*github.com/\K[^/]+/[^/]+(?=.*)" $PKG_FILE)
		local PKG_TAG=$(curl -sL "https://api.github.com/repos/$PKG_REPO/releases" | jq -r "map(select(.prerelease == $PKG_MARK)) | first | .tag_name")

		local OLD_VER=$(grep -Po "PKG_VERSION:=\K.*" "$PKG_FILE")
		local OLD_URL=$(grep -Po "PKG_SOURCE_URL:=\K.*" "$PKG_FILE")
		local OLD_FILE=$(grep -Po "PKG_SOURCE:=\K.*" "$PKG_FILE")
		local OLD_HASH=$(grep -Po "PKG_HASH:=\K.*" "$PKG_FILE")

		local PKG_URL=$([[ "$OLD_URL" == *"releases"* ]] && echo "${OLD_URL%/}/$OLD_FILE" || echo "${OLD_URL%/}")

		local NEW_VER=$(echo $PKG_TAG | sed -E 's/[^0-9]+/\./g; s/^\.|\.$//g')
		local NEW_URL=$(echo $PKG_URL | sed "s/\$(PKG_VERSION)/$NEW_VER/g; s/\$(PKG_NAME)/$PKG_NAME/g")
		local NEW_HASH=$(curl -sL "$NEW_URL" | sha256sum | cut -d ' ' -f 1)

		echo "old version: $OLD_VER $OLD_HASH"
		echo "new version: $NEW_VER $NEW_HASH"

		if [[ "$NEW_VER" =~ ^[0-9].* ]] && dpkg --compare-versions "$OLD_VER" lt "$NEW_VER"; then
			sed -i "s/PKG_VERSION:=.*/PKG_VERSION:=$NEW_VER/g" "$PKG_FILE"
			sed -i "s/PKG_HASH:=.*/PKG_HASH:=$NEW_HASH/g" "$PKG_FILE"
			echo "$PKG_FILE version has been updated!"
		else
			echo "$PKG_FILE version is already the latest!"
		fi
	done
}

#UPDATE_VERSION "软件包名" "测试版，true，可选，默认为否"
#UPDATE_VERSION "sing-box"

rm -rf ../feeds/luci/applications/luci-app-{passwall*,mosdns,dockerman,bypass*}
# feeds 目录在 package/ 下是软链，需同步清理
rm -f ./feeds/luci/luci-app-{passwall*,mosdns,dockerman,bypass*}
rm -rf ../feeds/packages/net/v2ray-geodata
rm -rf ./feeds/packages/net/v2ray-geodata
rm -rf ./feeds/packages/v2ray-geodata
rm -rf ./v2ray-geodata
# feeds 的 dae 是上游版（无 api 段），与 kdae 同名，谁生效取决于扫描顺序
rm -rf ../feeds/packages/net/dae
rm -rf ./feeds/packages/net/dae
rm -f ./feeds/packages/dae
cp -r "$WORKSPACE/package/v2ray-geodata" ./

# 预编译核心优先，失败回退源码编译
if [ -d ./luci-app-daeuniverse ]; then
	LOCK_FILE="$LOCK_FILE" "$WORKSPACE/Scripts/FetchPrebuiltCores.sh" ./luci-app-daeuniverse ||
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
