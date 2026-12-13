#!/bin/bash
find ./feeds/luci/collections/ -type f -name Makefile -exec sed -i \
	-e '/attendedsysupgrade/d' \
	-e "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +

find ./feeds/luci/modules/luci-mod-system/ -type f -name flash.js -exec sed -i \
	"s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

find ./feeds/luci/modules/luci-mod-status/ -type f -name 10_system.js -exec sed -i \
	"s/(\(luciversion || ''\))/(\1) + (' \/ ${WRT_MARK:-DaeWRT}-$WRT_DATE')/g" {} +

WIFI_SH=$(find ./target/linux/qualcommax/base-files/etc/uci-defaults/ -type f -name "*set-wireless.sh" -print -quit 2>/dev/null)
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if [ -f "$WIFI_SH" ]; then
	sed -i "s/BASE_SSID='.*'/BASE_SSID='$WRT_SSID'/g" "$WIFI_SH"
	sed -i "s/BASE_WORD='.*'/BASE_WORD='$WRT_WORD'/g" "$WIFI_SH"
elif [ -f "$WIFI_UC" ]; then
	sed -i "s/ssid='.*'/ssid='$WRT_SSID'/g" "$WIFI_UC"
	sed -i "s/key='.*'/key='$WRT_WORD'/g" "$WIFI_UC"
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"

sed -i 's/mirrors.vsean.net\/openwrt/mirror.nju.edu.cn\/immortalwrt/g' ./package/emortal/default-settings/files/99-default-settings-chinese
sed -i "s/DirectInterface/Interface/g" ./package/network/services/dropbear/files/dropbear.config

printf '%s\n' \
	CONFIG_PACKAGE_luci=y \
	CONFIG_LUCI_LANG_zh_Hans=y \
	"CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" \
	"CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >>./.config

if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat "$GITHUB_WORKSPACE/Config/PRIVATE.txt" >>./.config
fi

if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >>./.config
fi

DTS_PATH="./target/linux/qualcommax/dts/"
# bash 3.2 没有 ${var^^}，用 tr 归一化
TARGET_UC="$(printf '%s' "${WRT_TARGET:-}" | tr 'a-z' 'A-Z')"
CONFIG_LC="$(printf '%s' "${WRT_CONFIG:-}" | tr 'A-Z' 'a-z')"
if [[ "$TARGET_UC" == *QUALCOMMAX* && "$CONFIG_LC" == *nowifi* ]]; then
	find "$DTS_PATH" -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
	echo "qualcommax set up nowifi successfully!"
fi
