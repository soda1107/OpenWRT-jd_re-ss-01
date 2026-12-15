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

		# CHECK_ENTRIES 仅给紧凑自测夹具覆盖入口列表；默认检查真实执行入口。
		for path in ${CHECK_ENTRIES:-${ENTRIES[*]}}; do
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

self_test() {
	local tmp rc out
	tmp="$(mktemp -d)"; SELF_TEST_DIR="$tmp"; trap 'rm -rf "$SELF_TEST_DIR"' EXIT
	git -C "$tmp" init -q
	git -C "$tmp" config user.email t@e
	git -C "$tmp" config user.name t
	git -C "$tmp" config core.filemode true
	# -text 保证 CRLF/mixed 真实进入索引，不被 .gitattributes 自动归一化。
	printf '*.txt -text\n' >"$tmp/.gitattributes"
	mkdir -p "$tmp/Scripts"
	printf '#!/bin/sh\n' >"$tmp/Script.sh"
	printf '#!/bin/sh\n' >"$tmp/Scripts/entry.sh"
	chmod +x "$tmp/Script.sh" "$tmp/Scripts/entry.sh"
	printf 'lf\n' >"$tmp/ok.txt"
	git -C "$tmp" add .gitattributes Script.sh Scripts/entry.sh ok.txt
	CHECK_ENTRIES='Script.sh Scripts/entry.sh'

	# 基线：未跟踪的 CRLF 与已跟踪符号链接都不干扰。
	printf 'bad\r\n' >"$tmp/untracked.txt"
	ln -s "$tmp/untracked.txt" "$tmp/link"
	git -C "$tmp" add link
	# staged CRLF；随后 staged mixed；最后缺执行位。
	for case in base crlf mixed noexec; do
		case "$case" in
			crlf) printf 'a\r\nb\r\n' >"$tmp/case.txt"; git -C "$tmp" add case.txt ;;
			mixed) printf 'a\r\nb\n' >"$tmp/case.txt"; git -C "$tmp" add case.txt ;;
			noexec) git -C "$tmp" update-index --chmod=-x Script.sh ;;
		esac
		rc=0; out="$(check "$tmp" 2>&1)" || rc=$?
		if [ "$case" = base ] && [ "$rc" -eq 0 ]; then echo 'self-test baseline: PASS'
		elif [ "$case" = crlf ] && [ "$rc" -ne 0 ] && grep -qF 'i/crlf' <<<"$out"; then echo 'self-test staged CRLF: PASS'
		elif [ "$case" = mixed ] && [ "$rc" -ne 0 ] && grep -qF 'i/mixed' <<<"$out"; then echo 'self-test staged mixed: PASS'
		elif [ "$case" = noexec ] && [ "$rc" -ne 0 ] && grep -qF '缺少执行位' <<<"$out"; then echo 'self-test missing exec bit: PASS'
		else echo "self-test $case: FAIL"; printf '%s\n' "$out"; return 1; fi
	done
}

if [ "${1:-}" = --self-test ]; then self_test; else check "$ROOT"; fi
