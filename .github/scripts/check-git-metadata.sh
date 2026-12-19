#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 用 Git 索引元数据检查已跟踪文本的 LF 与直接执行入口的 100755；不读工作树、不跟读符号链接。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENTRIES=(
	diy.sh
	Scripts/AssertConfig.sh Scripts/Cores.sh Scripts/Handles.sh
	Scripts/Packages.sh Scripts/Settings.sh
	files/etc/hotplug.d/iface/99-honk-lan-route
	files/etc/init.d/daeuniverse-cgroup files/etc/uci-defaults/99-ppe-offload
	package/luci-app-dae-core-updater/root/usr/libexec/dae-core-updater
	package/luci-app-dae-core-updater/root/usr/libexec/rpcd/luci.dae-core-updater
)

check() {
	local root="$1" file index_eol path mode errors=0 tmp
	(
		cd "$root" || exit 1
		# 文件列表由 Git 提供；枚举失败须明确失败。
		tmp="$(mktemp "${TMPDIR:-/tmp}/meta-eol.XXXXXX")"
		if ! git ls-files --eol -z >"$tmp"; then
			echo "::error::git ls-files --eol 枚举失败"; rm -f "$tmp"; exit 1
		fi
		# 记录形如 "i/lf    w/lf    attr/... \t路径"；只看索引字段，符号链接 i/ 为空。
		while IFS= read -r -d '' file; do
			index_eol="${file%% *}"; path="${file#*$'\t'}"
			case "$index_eol" in i/crlf|i/mixed)
				echo "::error::索引中的换行非 LF（$index_eol）：$path"; errors=1 ;;
			esac
		done <"$tmp"
		rm -f "$tmp"

		for path in "${ENTRIES[@]}"; do
			file="$(git ls-files -s -- "$path")" || {
				echo "::error::git ls-files 枚举执行入口失败：$path"; errors=1; continue
			}
			if [ -z "$file" ]; then
				echo "::error::直接执行入口未被跟踪：$path"; errors=1; continue
			fi
			mode="${file%% *}"
			[ "$mode" = 100755 ] || { echo "::error::直接执行入口缺少执行位（$mode）：$path"; errors=1; }
		done
		[ "$errors" -eq 0 ]
	)
}

check "$ROOT"
