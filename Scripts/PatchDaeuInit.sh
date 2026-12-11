#!/bin/bash
# SPDX-License-Identifier: MIT
# 给 luci-app-daeuniverse 的 init 打 DNS 补丁：把 hijack_resolv_conf / restore_resolv_conf
# 掏空成单行 return 0，避免 dae 接管 /tmp/resolv.conf 顶掉 dnsmasq 的 DNS 遮罩。
#
# 为什么单独成脚本：
#   补丁用「awk 写临时文件 -> mv 覆盖」做原子替换，而 mv 只换 inode、不继承原文件权限。
#   新临时文件默认 0644，于是 root/etc/init.d/daeuniverse 从 100755 掉成 0644；
#   luci.mk 用 `cp -pR root/* $(1)/` 原样保留权限，0644 一路进 ipk 和固件，
#   设备上 /etc/init.d/daeuniverse 不可执行（rc.common 的 enable/start 需要执行位），
#   S96daeuniverse 开机启动失败、直接运行报 Permission denied。
#   所以这里在 mv 之前显式还原权限位，并在 mv 之后重新校验权限 + 结构 + sh 语法。
#
# 用法：
#   bash Scripts/PatchDaeuInit.sh [init 文件]        # 独立运行
#   source Scripts/PatchDaeuInit.sh; patch_daeu_init "$DAEU_INIT"
#
# 默认路径按 cwd=wrt/package/ 计算（与 Packages.sh 的调用位置一致）。

set -uo pipefail

# 两个函数都必须存在且已被掏空的行数
DAEU_MARK='不接管 /tmp/resolv.conf'

# GNU/BSD 通用的权限位读取；拿不到返回非零
daeu_file_mode() {
	local f="$1" m
	[ -f "$f" ] || return 1
	if m="$(stat -c '%a' "$f" 2>/dev/null)" && [ -n "$m" ]; then
		printf '%s\n' "$m"
		return 0
	fi
	if m="$(stat -f '%Lp' "$f" 2>/dev/null)" && [ -n "$m" ]; then
		printf '%s\n' "$m"
		return 0
	fi
	return 1
}

# awk 补丁本体：命中函数头 -> 塞一行 return 0 -> 跳过原函数体直到列首的 }
# 函数体没闭合（skip 到 EOF）视为失败，避免把半个文件当成功。
daeu_init_patch_stream() {
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			print
			print "    return 0  # 不接管 /tmp/resolv.conf，dnsmasq 上游归 netifd"
			skip = 1
			next
		}
		skip && /^\}[[:space:]]*$/ {
			skip = 0
			print
			next
		}
		skip {
			next
		}
		{ print }
		END { exit (skip ? 1 : 0) }
	' "$1"
}

# 结构校验：两个函数体都只剩一行 return 0，没有残留代码、没有未闭合
daeu_init_structure_ok() {
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			inside = 1
			lines = 0
			body_ok = 1
			next
		}
		inside {
			if ($0 ~ /^\}[[:space:]]*$/) {
				if (lines != 1 || !body_ok) bad = 1
				else ok++
				inside = 0
				next
			}
			if ($0 ~ /^[[:space:]]*$/) next
			lines++
			if ($0 !~ /^[[:space:]]*return 0([[:space:]]|$)/) body_ok = 0
		}
		END { exit ((ok == 2 && !bad && !inside) ? 0 : 1) }
	' "$1"
}

# 补丁后的整体有效性：结构 / 标记数 / shell 语法
daeu_init_patch_ok() {
	local init="$1" n
	[ -f "$init" ] || return 1
	daeu_init_structure_ok "$init" || return 1
	n="$(grep -c "$DAEU_MARK" "$init" 2>/dev/null || true)"
	[ "${n:-0}" -eq 2 ] || return 1
	command -v sh >/dev/null 2>&1 && { sh -n "$init" 2>/dev/null || return 1; }
	return 0
}

patch_daeu_init() {
	local init="${1:-$PWD/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse}"
	local dir base tmp want

	if [ ! -f "$init" ]; then
		echo "::error::找不到 $init —— luci-app-daeuniverse 的 init 补丁没打上"
		return 1
	fi

	dir="$(dirname "$init")"
	base="$(basename "$init")"
	want="$(daeu_file_mode "$init")" || want=""

	# 临时文件必须和目标同目录，rename 才是原子的
	tmp="$(mktemp "$dir/.$base.XXXXXX")" || {
		echo "::error::luci-app-daeuniverse 的 init 打补丁失败（临时文件建不出来：$dir）"
		return 1
	}

	if ! daeu_init_patch_stream "$init" >"$tmp"; then
		rm -f "$tmp"
		echo "::error::luci-app-daeuniverse 的 init 打补丁失败（awk 写入失败或函数体没闭合）"
		return 1
	fi

	# 先校验临时文件，确认没问题再覆盖；这样失败时源码树里的原文件一个字节都不动
	if ! daeu_init_patch_ok "$tmp"; then
		rm -f "$tmp"
		echo "::error::luci-app-daeuniverse 的 init 补丁结构不对 —— DNS 遮罩没生效，中止构建"
		return 1
	fi

	# 关键一步：mv 不继承权限，必须在这里把执行位补回去。
	# 原文件可执行就还原原权限位；上游本身没给执行位时按 init 脚本强制 0755 并告警。
	if [ -x "$init" ] && [ -n "$want" ]; then
		if ! chmod "$want" "$tmp"; then
			rm -f "$tmp"
			echo "::error::luci-app-daeuniverse 的 init 补丁失败（权限还原不成功：$want）"
			return 1
		fi
	else
		echo "::warning::$init 上游没有执行位（${want:-未知}），按 init 脚本强制 0755"
		if ! chmod 0755 "$tmp"; then
			rm -f "$tmp"
			echo "::error::luci-app-daeuniverse 的 init 补丁失败（权限设置不成功：0755）"
			return 1
		fi
	fi

	if ! mv -f "$tmp" "$init"; then
		rm -f "$tmp"
		echo "::error::luci-app-daeuniverse 的 init 补丁失败（mv 覆盖失败）"
		return 1
	fi

	if [ ! -x "$init" ]; then
		echo "::error::$init 打补丁后不可执行（权限 $(daeu_file_mode "$init" || echo unknown)）—— 固件里 S96 会启动失败"
		return 1
	fi

	echo "init 补丁已生效：$init（权限 $(daeu_file_mode "$init" || echo unknown)）"
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	patch_daeu_init "$@" || exit 1
fi
