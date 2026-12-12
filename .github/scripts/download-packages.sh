#!/bin/bash
# SPDX-License-Identifier: MIT
# 用法：download-packages.sh [源码树目录，默认 wrt]（日志写到源码树的上级目录）

set -eo pipefail

SRC_DIR="${1:-wrt}"
LOG_FILE="../download.log"
RETRIES="${DOWNLOAD_RETRIES:-3}"
GEODATA_CACHE="tmp/.v2ray-geodata"
if command -v nproc >/dev/null 2>&1; then
	JOBS="$(nproc)"
else
	JOBS="${DOWNLOAD_JOBS:-4}"
fi

# make download 可能打印 ERROR 却返回 0，须结合日志判断失败包。
failed_packages() {
	local log="${1:-}"
	[ -n "$log" ] || return 0
	[ -f "$log" ] || return 0
	sed -n -E 's#.*ERROR: (package/[^ ]+).*failed.*#\1#p' "$log" | sort -u | head -20
}

verify_geodata() {
	local sha empty
	sha="$(awk 'NF==2 {print $2}' "$GEODATA_CACHE" 2>/dev/null | head -n 1)"
	if [ ! -s dl/rules.zip ]; then
		echo "::error::dl/rules.zip 缺失或为空 —— geodata 下载失败"
		return 1
	fi
	if [ -n "$sha" ]; then
		if ! echo "$sha  dl/rules.zip" | sha256sum -c -; then
			echo "::error::dl/rules.zip 的 sha256 与解析值不一致"
			return 1
		fi
	else
		echo "::warning::没有解析到 geodata SHA，跳过 rules.zip 哈希校验"
	fi
	# .lock 是 0 字节，排除。
	empty="$(find dl -type f -size 0 ! -path 'dl/go-mod-cache/*' ! -name '*.lock' 2>/dev/null || true)"
	if [ -n "$empty" ]; then
		echo "::warning::发现 0 字节文件（可能是下载残留，请留意）："
		echo "$empty"
	fi
	return 0
}

main() {
	cd "$SRC_DIR" || {
		echo "::error::找不到源码树目录：$SRC_DIR"
		return 1
	}

	local ok=0 i rc failed pkg
	for ((i = 1; i <= RETRIES; i++)); do
		rc=0
		make download -j"$JOBS" 2>&1 | tee "$LOG_FILE" || rc=1
		failed="$(failed_packages "$LOG_FILE")"
		if [ "$rc" -eq 0 ] && [ -z "$failed" ]; then
			ok=1
			break
		fi
		echo "::warning::download 第 $i 次未通过（rc=$rc，失败包: ${failed:-无}）"
		for pkg in $failed; do
			echo "::group::$pkg 串行下载"
			make -j1 V=s "$pkg/download" 2>&1 | tail -n 40 || true
			echo "::endgroup::"
		done
		sleep 10
	done
	[ "$ok" = "1" ] || {
		echo "::error::make download 连续 $RETRIES 次未通过"
		return 1
	}

	verify_geodata || return 1
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
