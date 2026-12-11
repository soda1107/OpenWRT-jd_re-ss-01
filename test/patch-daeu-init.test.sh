#!/bin/bash
# SPDX-License-Identifier: MIT
# 针对 Scripts/PatchDaeuInit.sh 的回归测试。
#
# 真实缺陷（已进过一次固件）：DNS 补丁把 init 写到临时文件后 mv 回去，
# 新文件默认 0644，mv 又不继承权限 → root/etc/init.d/daeuniverse 0755 -> 0644，
# 而 luci.mk 用 `cp -pR root/* $(1)/` 原样保留权限，0644 一路进 ipk 和固件，
# 设备上 /etc/init.d/daeuniverse 不可执行，S96daeuniverse 开机启动失败。
#
# 夹具 test/fixtures/daeu-init.upstream 是上游真实文件，逐字取自
# QiuSimons/luci-app-daeuniverse@5d51e071d97ef5e4ac2ecc339fc96b025bcc52c8
# （luci-app-daeuniverse/root/etc/init.d/daeuniverse，Git 模式 100755）。
# 用 sha256 钉住，防止夹具被无意改动后测试静默失效。

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$TESTS_DIR")"
SCRIPT="$ROOT/Scripts/PatchDaeuInit.sh"
FIXTURE="$TESTS_DIR/fixtures/daeu-init.upstream"
FIXTURE_SHA256="6fad5e9b6858375345ea366127498693d98b57b8e86c1e2bd3c8c7876daee085"
MARK='不接管 /tmp/resolv.conf'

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

hash() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

file_mode() {
	if stat -c '%a' "$1" >/dev/null 2>&1; then
		stat -c '%a' "$1"
	else
		stat -f '%Lp' "$1"
	fi
}

count_of() { # $1=文件 $2=固定串
	local n
	n="$(grep -cF "$2" "$1" 2>/dev/null || true)"
	echo "${n:-0}"
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

[ -f "$SCRIPT" ] && [ -f "$FIXTURE" ] || {
	printf '缺少被测文件：%s / %s\n' "$SCRIPT" "$FIXTURE"
	exit 1
}

printf '\n### 0) 夹具与上游一致\n'
check_eq "夹具 sha256 与固定上游提交一致" "$FIXTURE_SHA256" "$(hash "$FIXTURE")"
check_eq "夹具原始行数" "249" "$(wc -l <"$FIXTURE" | tr -d ' ')"

# 复刻缺陷：真实的「awk 写临时文件再 mv」会让新文件丢掉执行位
legacy_patch() {
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			print
			print "    return 0  # 不接管 /tmp/resolv.conf，dnsmasq 上游归 netifd"
			skip = 1
			next
		}
		skip && /^[[:space:]]*\}[[:space:]]*$/ { skip = 0; print; next }
		skip { next }
		{ print }
	' "$1" >"$1.new" && mv "$1.new" "$1"
}

mkcase() { # $1=目录名 $2=初始权限 -> 回显 init 路径
	local d="$tmp/$1"
	mkdir -p "$d/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d" || return 1
	cp "$FIXTURE" "$d/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse" || return 1
	chmod "$2" "$d/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse" || return 1
	printf '%s\n' "$d"
}

printf '\n### 1) 复现原缺陷：旧写法 0755 -> 0644\n'
case_legacy="$(mkcase legacy 0755)" || exit 1
legacy_init="$case_legacy/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
check_eq "打补丁前可执行" "yes" "$([ -x "$legacy_init" ] && echo yes || echo no)"
legacy_patch "$legacy_init"
check_eq "旧写法打补丁后执行位丢失（这就是线上故障）" "644" "$(file_mode "$legacy_init")"
check_eq "旧写法打补丁后不再可执行" "no" "$([ -x "$legacy_init" ] && echo yes || echo no)"

printf '\n### 2) 新写法：0755 打补丁后仍是 0755\n'
case_ok="$(mkcase ok 0755)" || exit 1
init_ok="$case_ok/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
( cd "$case_ok" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/ok.out" 2>&1
check_eq "打补丁退出码" "0" "$?"
check_eq "打补丁后仍可执行" "yes" "$([ -x "$init_ok" ] && echo yes || echo no)"
check_eq "权限位保持 755" "755" "$(file_mode "$init_ok")"
check_eq "日志报告权限" "1" "$(count_of "$tmp/ok.out" '权限 755')"
check_eq "没有残留临时文件" "1" "$(ls -A "$(dirname "$init_ok")" | wc -l | tr -d ' ')"

printf '\n### 3) DNS 语义：两个函数只剩 return 0，其余原样\n'
check_eq "标记数正好 2" "2" "$(count_of "$init_ok" "$MARK")"
check_eq "hijack 被掏空" "1" "$(sed -n '/^hijack_resolv_conf() {/,/^}/p' "$init_ok" | grep -cF "$MARK" || true)"
check_eq "restore 被掏空" "1" "$(sed -n '/^restore_resolv_conf() {/,/^}/p' "$init_ok" | grep -cF "$MARK" || true)"
check_eq "hijack 体只剩 2 行（return 0 + }）" "3" "$(sed -n '/^hijack_resolv_conf() {/,/^}/p' "$init_ok" | wc -l | tr -d ' ')"
check_eq "不再 bind mount /tmp/resolv.conf" "0" "$(count_of "$init_ok" 'mount --bind')"
check_eq "不再 umount /tmp/resolv.conf" "0" "$(count_of "$init_ok" 'umount /tmp/resolv.conf')"
check_eq "不再读 /proc/mounts" "0" "$(count_of "$init_ok" '/proc/mounts')"
check_eq "RESOLV_FILE 变量仍在（其余引用不受影响）" "1" "$(count_of "$init_ok" 'RESOLV_FILE="/tmp/resolv.conf.daeuniverse"')"
check_eq "行数只少了两个函数体（249-72+2）" "179" "$(wc -l <"$init_ok" | tr -d ' ')"
for fn in 'get_active_core()' 'get_core_bin()' 'set_perms()' 'cleanup_netns()' 'start_service()' 'service_stopped()' 'reload_service()' 'service_triggers()' 'hot_reload()'; do
	check_eq "未受影响的函数保留：$fn" "1" "$(count_of "$init_ok" "$fn")"
done
check_eq "shebang 保留" "1" "$(count_of "$init_ok" '#!/bin/sh /etc/rc.common')"
check_eq "START=96 保留" "1" "$(count_of "$init_ok" 'START=96')"
check_eq "hijack 调用点仍是 2 处（start_service + hot_reload，语义不变只是空实现）" "2" "$(count_of "$init_ok" 'hijack_resolv_conf || logger')"
check_eq "restore 仍有调用点（定义 + service_stopped）" "2" "$(count_of "$init_ok" 'restore_resolv_conf')"
if sh -n "$init_ok" 2>/dev/null; then
	ok "打补丁后 sh -n 通过"
else
	bad "打补丁后 sh -n 失败"
fi

printf '\n### 4) 上游丢了执行位时自愈（0644 -> 0755 并告警）\n'
case_noexec="$(mkcase noexec 0644)" || exit 1
init_noexec="$case_noexec/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
( cd "$case_noexec" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/noexec.out" 2>&1
noexec_rc=$?
check_eq "自愈退出码" "0" "$noexec_rc"
check_eq "自愈后 755" "755" "$(file_mode "$init_noexec")"
check_eq "自愈有告警" "1" "$(count_of "$tmp/noexec.out" '::warning::')"
check_eq "自愈后标记仍是 2" "2" "$(count_of "$init_noexec" "$MARK")"

printf '\n### 5) 重复执行保持幂等\n'
before_hash="$(hash "$init_ok")"
( cd "$case_ok" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/again.out" 2>&1
check_eq "第二次退出码" "0" "$?"
check_eq "第二次内容不变" "$before_hash" "$(hash "$init_ok")"
check_eq "第二次权限不变" "755" "$(file_mode "$init_ok")"
check_eq "第二次标记不被叠加" "2" "$(count_of "$init_ok" "$MARK")"

printf '\n### 6) 找不到 init 必须失败\n'
case_missing="$tmp/missing"
mkdir -p "$case_missing"
( cd "$case_missing" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/missing.out" 2>&1
check_eq "缺失时退出码非 0" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
check_eq "缺失时有 error 文案" "1" "$(count_of "$tmp/missing.out" '::error::找不到')"

printf '\n### 7) 上游改了函数名（补丁打不上）必须中止且不动文件\n'
case_rename="$(mkcase rename 0755)" || exit 1
init_rename="$case_rename/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
sed -i.bak -e 's/^hijack_resolv_conf() {/takeover_resolv_conf() {/' -e 's/^restore_resolv_conf() {/release_resolv_conf() {/' "$init_rename"
rm -f "$init_rename.bak"
renamed_hash="$(hash "$init_rename")"
( cd "$case_rename" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/rename.out" 2>&1
check_eq "打不上时退出码非 0" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
check_eq "打不上时报结构错误" "1" "$(count_of "$tmp/rename.out" '补丁结构不对')"
check_eq "打不上时内容未被改坏" "$renamed_hash" "$(hash "$init_rename")"
check_eq "打不上时权限仍可执行" "755" "$(file_mode "$init_rename")"
check_eq "失败不留临时文件" "1" "$(ls -A "$(dirname "$init_rename")" | wc -l | tr -d ' ')"

printf '\n### 8) 函数体没闭合（截断）必须中止\n'
case_broken="$(mkcase broken 0755)" || exit 1
init_broken="$case_broken/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse"
awk 'BEGIN { drop = 0 }
	/^hijack_resolv_conf\(\) {/ { drop = 1 }
	/^restore_resolv_conf\(\) {/ { drop = 0 }
	drop && /^\}$/ { drop = 2; next }
	drop == 2 { drop = 0 }
	{ print }' "$init_broken" >"$tmp/broken.tmp" &&
	chmod 755 "$tmp/broken.tmp" &&
	mv "$tmp/broken.tmp" "$init_broken"
broken_hash="$(hash "$init_broken")"
( cd "$case_broken" && bash "$SCRIPT" ./luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse ) >"$tmp/broken.out" 2>&1
check_eq "未闭合时退出码非 0" "1" "$([ $? -ne 0 ] && echo 1 || echo 0)"
check_eq "未闭合时不覆盖原文件" "$broken_hash" "$(hash "$init_broken")"
check_eq "未闭合时权限不变" "755" "$(file_mode "$init_broken")"

printf '\n### 9) 接线：Packages.sh 必须走这个补丁（别被重构掉）\n'
PKG_SH="$ROOT/Scripts/Packages.sh"
check_eq "Packages.sh 定义补丁脚本路径" "1" "$(count_of "$PKG_SH" 'DAEU_PATCH="$WORKSPACE/Scripts/PatchDaeuInit.sh"')"
check_eq "Packages.sh source 补丁脚本" "1" "$(count_of "$PKG_SH" 'source "$DAEU_PATCH"')"
check_eq "Packages.sh 调用 patch_daeu_init" "1" "$(count_of "$PKG_SH" 'patch_daeu_init "$DAEU_INIT"')"
check_eq "Packages.sh 失败即中止" "1" "$(count_of "$PKG_SH" 'patch_daeu_init "$DAEU_INIT" || exit 1')"
check_eq "旧的 .new 临时文件写法已删除" "0" "$(count_of "$PKG_SH" 'DAEU_INIT.new')"
check_eq "旧的内联 awk 补丁已删除（原子替换迁进脚本）" "0" "$(count_of "$PKG_SH" 'return 0  # 不接管')"

printf '\n### 10) AssertConfig.sh 必须强制检查执行位\n'
AC_SH="$ROOT/Scripts/AssertConfig.sh"
check_eq "AssertConfig 检查 DAEU_INIT_TREE 可执行" "1" "$(count_of "$AC_SH" 'if [ -x "$DAEU_INIT_TREE" ]')"
check_eq "AssertConfig 有不可执行时的 error" "1" "$(count_of "$AC_SH" '不可执行 —— Packages.sh 打补丁时丢了执行位')"
check_eq "AssertConfig 仍检查两个 return 0 标记" "1" "$(count_of "$AC_SH" '没有两个 return 0 标记')"
check_eq "AssertConfig 仍保留 ATH11K_NSS_WIFI 检查" "1" "$(count_of "$AC_SH" 'CONFIG_ATH11K_NSS_WIFI=y')"
check_eq "AssertConfig 对快照脚本做 sh -n" "1" "$(count_of "$AC_SH" 'sh -n "$DAEU_INIT_TREE"')"
check_eq "软链检查要求目标可执行" "1" "$(count_of "$AC_SH" '[ -L files/etc/rc.d/S95daeuniverse-cgroup ] && [ -x files/etc/rc.d/S95daeuniverse-cgroup ]')"

printf '\n----- %d 项检查，%d 项失败 -----\n' "$checks" "$fails"
[ "$fails" -eq 0 ] || exit 1
