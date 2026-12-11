#!/bin/bash
# SPDX-License-Identifier: MIT
# 下载源码包。由 WRT-CORE.yml 的 "Download Packages" 步骤调用。
# 行为与原先的内联 Bash 一致：整体重试 3 次 -> 失败包串行补下 -> geodata 真实性与哈希校验。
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

# 从 make download 日志里提取失败包名。
# make download 可能打印包级 ERROR 却仍返回 0，所以退出码之外还要看日志。
failed_packages() {
	local log="${1:-}"
	[ -n "$log" ] || return 0
	[ -f "$log" ] || return 0
	sed -n -E 's#.*ERROR: (package/[^ ]+).*failed.*#\1#p' "$log" | sort -u | head -20
}

# geodata 必须真实落盘，且与解析出的 SHA 一致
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
	# .lock 天生 0 字节，需排除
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

# 被 source（单元测试）时不执行主流程
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
