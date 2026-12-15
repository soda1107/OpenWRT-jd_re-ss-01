#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 检查仓库自有已跟踪文件的 LF 换行与直接执行入口的执行位。
# 用法：check-git-metadata.sh [--self-test]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# 本地/CI 直接执行或系统 init/hotplug 调用的入口，必须保留执行位。
EXECUTABLE_ENTRIES=(
	diy.sh
	Scripts/AssertConfig.sh
	Scripts/Cores.sh
	Scripts/Handles.sh
	Scripts/Packages.sh
	Scripts/Settings.sh
	files/etc/hotplug.d/iface/99-honk-lan-route
	files/etc/init.d/daeuniverse-cgroup
	files/etc/uci-defaults/99-ppe-offload
)

check_repo() {
	local root="$1"
	(
		cd "$root"
		local file entry mode errors=0

		# 只遍历已跟踪文件；grep -I 跳过二进制，未跟踪的上游源码不进入列表。
		while IFS= read -r -d '' file; do
			[ -f "$file" ] || continue
			if grep -Iq $'\r' "$file" 2>/dev/null; then
				echo "::error::文件含 CRLF 换行（应为 LF）：$file"
				errors=1
			fi
		done < <(git ls-files -z)

		for file in "${EXECUTABLE_ENTRIES[@]}"; do
			entry="$(git ls-files -s -- "$file")"
			if [ -z "$entry" ]; then
				echo "::error::直接执行入口未被跟踪：$file"
				errors=1
				continue
			fi
			mode="${entry%% *}"
			if [ "$mode" != 100755 ]; then
				echo "::error::直接执行入口缺少执行位（$mode）：$file"
				errors=1
			fi
		done

		[ "$errors" -eq 0 ]
	)
}

self_test() {
	local tmp rc out file
	tmp="$(mktemp -d)"
	SELF_TEST_DIR="$tmp"
	trap 'rm -rf "$SELF_TEST_DIR"' EXIT

	git -C "$tmp" init -q
	git -C "$tmp" config user.email test@example.com
	git -C "$tmp" config user.name test
	git -C "$tmp" config core.filemode true
	printf '*.txt text eol=lf\n*.sh text eol=lf\n' >"$tmp/.gitattributes"

	mkdir -p "$tmp/Scripts" "$tmp/wrt"
	printf '#!/usr/bin/env bash\necho ok\n' >"$tmp/diy.sh"
	chmod +x "$tmp/diy.sh"
	printf '#!/usr/bin/env bash\n' >"$tmp/Scripts/function.sh"
	chmod 644 "$tmp/Scripts/function.sh"
	for file in AssertConfig Cores Handles Packages Settings; do
		printf '#!/usr/bin/env bash\n' >"$tmp/Scripts/$file.sh"
		chmod +x "$tmp/Scripts/$file.sh"
	done
	mkdir -p "$tmp/files/etc/hotplug.d/iface" "$tmp/files/etc/init.d" "$tmp/files/etc/uci-defaults"
	for file in \
		files/etc/hotplug.d/iface/99-honk-lan-route \
		files/etc/init.d/daeuniverse-cgroup \
		files/etc/uci-defaults/99-ppe-offload; do
		printf '#!/bin/sh\n' >"$tmp/$file"
		chmod +x "$tmp/$file"
	done
	printf 'LF only\n' >"$tmp/Config.txt"
	# 未跟踪的上游源码：CRLF 且无执行位，不应被检查。
	printf 'bad\r\n' >"$tmp/wrt/upstream.sh"

	git -C "$tmp" add .gitattributes diy.sh Scripts Config.txt files

	if out="$(check_repo "$tmp" 2>&1)"; then
		echo "self-test baseline: PASS"
	else
		echo "self-test baseline: FAIL"
		printf '%s\n' "$out"
		return 1
	fi

	printf 'CRLF\r\n' >"$SELF_TEST_DIR/Config.txt"
	git -C "$tmp" add Config.txt
	rc=0
	out="$(check_repo "$tmp" 2>&1)" || rc=$?
	if [ "$rc" -ne 0 ] && grep -qF 'CRLF 换行' <<<"$out"; then
		echo "self-test CRLF detection: PASS"
	else
		echo "self-test CRLF detection: FAIL"
		printf '%s\n' "$out"
		return 1
	fi

	printf 'LF only\n' >"$SELF_TEST_DIR/Config.txt"
	git -C "$tmp" add Config.txt
	chmod 644 "$tmp/diy.sh"
	git -C "$tmp" update-index --chmod=-x diy.sh
	rc=0
	out="$(check_repo "$tmp" 2>&1)" || rc=$?
	if [ "$rc" -ne 0 ] && grep -qF '缺少执行位' <<<"$out"; then
		echo "self-test executable bit detection: PASS"
	else
		echo "self-test executable bit detection: FAIL"
		printf '%s\n' "$out"
		return 1
	fi
}

if [ "${1:-}" = "--self-test" ]; then
	self_test
else
	check_repo "$REPO_ROOT"
fi
