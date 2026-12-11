#!/bin/bash
# SPDX-License-Identifier: MIT
# 针对 package-firmware.sh 的夹具测试：用假源码树验证产物命名与 TEST 模式行为。

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$TESTS_DIR")"
SCRIPT="$ROOT/.github/scripts/package-firmware.sh"
DATE=26.12.11-20.00.00

fails=0
checks=0
ok() {
	checks=$((checks + 1))
	printf '  ok   %s\n' "$1"
}
bad() {
	checks=$((checks + 1))
	fails=$((fails + 1))
	printf '  FAIL %s\n' "$1"
}
check_eq() { # $1=说明 $2=期望 $3=实际
	if [ "$2" = "$3" ]; then ok "$1"; else bad "$1（期望 [$2]，实际 [$3]）"; fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

make_tree() { # $1=源码树目录
	mkdir -p "$1"
	printf 'CONFIG_TARGET_qualcommax=y\nCONFIG_PACKAGE_dae=y\n' >"$1/.config"
}

# 公共环境
run_pkg() { # $1=源码树目录 $2=WRT_TEST
	env WRT_CONFIG=IPQ60XX-NOWIFI WRT_INFO=VIKINGYFY WRT_BRANCH=owrt WRT_DATE="$DATE" \
		WRT_REPO=https://github.com/VIKINGYFY/immortalwrt.git WRT_TARGET=qualcommax \
		WRT_HASH=abc1234 WRT_TEST="$2" GITHUB_ENV="$tmp/github-env" \
		bash "$SCRIPT" "$1" >"$tmp/out.log" 2>&1
}

echo "== 用例 1：TEST 模式只出配置与构建信息 =="
make_tree "$tmp/wrt"
printf 'argon sbwml/luci-theme-argon main deadbeef\n' >"$tmp/packages.lock"
run_pkg "$tmp/wrt" true
check_eq "退出码 0" "0" "$?"
conf="$tmp/wrt/upload/Config-IPQ60XX-NOWIFI-VIKINGYFY-owrt-$DATE.txt"
[ -f "$conf" ] && ok "生成 $(basename "$conf")" || bad "缺少 $(basename "$conf")"
check_eq "配置内容与 .config 一致" "$(cat "$tmp/wrt/.config")" "$(cat "$conf" 2>/dev/null)"
[ -f "$tmp/wrt/upload/BUILD-INFO.txt" ] && ok "生成 BUILD-INFO.txt" || bad "缺少 BUILD-INFO.txt"
check_eq "BUILD-INFO commit 字段" "commit:  abc1234" "$(grep '^commit:' "$tmp/wrt/upload/BUILD-INFO.txt")"
check_eq "BUILD-INFO 共 6 行" "6" "$(wc -l <"$tmp/wrt/upload/BUILD-INFO.txt" | tr -d ' ')"
[ -f "$tmp/wrt/upload/packages.lock" ] && ok "带上 packages.lock" || bad "缺少 packages.lock"
[ ! -f "$tmp/wrt/upload/sha256sums" ] && ok "TEST 模式不生成 sha256sums" || bad "TEST 模式不应生成 sha256sums"
[ ! -s "$tmp/github-env" ] && ok "TEST 模式不写 GITHUB_ENV" || bad "TEST 模式不应写 GITHUB_ENV"

echo "== 用例 2：源码树不存在时明确失败 =="
run_pkg "$tmp/no-such-tree" true
[ "$?" -ne 0 ] && ok "退出码非 0" || bad "缺源码树时应失败"
grep -q '::error::找不到源码树目录' "$tmp/out.log" && ok "输出 ::error::" || bad "缺少 ::error:: 提示"

echo "== 用例 3：缺 .config 时明确失败（不产出半成品） =="
mkdir -p "$tmp/wrt2"
run_pkg "$tmp/wrt2" true
[ "$?" -ne 0 ] && ok "退出码非 0" || bad "缺 .config 时应失败"

echo "== 用例 4：非 TEST 模式的改名与元数据清理 =="
if command -v sha256sum >/dev/null 2>&1 && echo x | grep -oP x >/dev/null 2>&1; then
	fixture="$tmp/wrt3"
	make_tree "$fixture"
	tdir="$fixture/bin/targets/qualcommax/ipq60xx"
	mkdir -p "$tdir/packages"
	printf 'kernel - 6.18.1\n' >"$tdir/openwrt-qualcommax-ipq60xx-jdcloud_re-ss-01.manifest"
	printf 'luci-app-daeuniverse - 1.0\nluci-theme-argon - 2.0\n' >>"$tdir/openwrt-qualcommax-ipq60xx-jdcloud_re-ss-01.manifest"
	printf 'IMG' >"$tdir/openwrt-qualcommax-ipq60xx-jdcloud_re-ss-01-squashfs-sysupgrade.bin"
	printf '{"x":1}' >"$tdir/profiles.json"
	printf 'deadbeef  x\n' >"$tdir/sha256sums"
	printf 'pkgs' >"$tdir/packages/Packages"
	: >"$tmp/github-env"
	run_pkg "$fixture" false
	check_eq "退出码 0" "0" "$?"
	[ -f "$fixture/upload/qualcommax-ipq60xx-jdcloud_re-ss-01-squashfs-sysupgrade-$DATE.bin" ] &&
		ok "固件按设备名+日期改名" || bad "改名结果不对：$(ls "$fixture/upload")"
	[ ! -e "$tdir/profiles.json" ] && ok "删除 profiles.json" || bad "profiles.json 未删除"
	[ ! -e "$tdir/sha256sums" ] && ok "删除原 sha256sums" || bad "原 sha256sums 未删除"
	[ ! -e "$tdir/packages" ] && ok "删除 packages 元数据目录" || bad "packages 目录未删除"
	[ -f "$fixture/upload/sha256sums" ] && ok "重新生成 sha256sums" || bad "缺少 sha256sums"
	grep -q 'WRT_KVER=6.18.1' "$tmp/github-env" && ok "WRT_KVER 写入 GITHUB_ENV" || bad "WRT_KVER 未写入"
	grep -q 'luci-app-daeuniverse' "$tmp/github-env" && ok "WRT_LIST 写入 GITHUB_ENV" || bad "WRT_LIST 未写入"
else
	echo "  skip 本机缺少 GNU sha256sum / grep -P，跳过非 TEST 模式夹具（CI ubuntu 上会执行）"
fi

echo
echo "package-firmware.test.sh: $((checks - fails))/$checks 通过"
[ "$fails" -eq 0 ] || exit 1
