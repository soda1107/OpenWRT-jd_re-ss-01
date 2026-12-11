#!/bin/bash
# SPDX-License-Identifier: MIT
# 编译固件。由 WRT-CORE.yml 的 "Compile Firmware" 步骤调用。
# 行为与原先的内联 Bash 一致：并行编译 -> 失败包 clean 后串行重编 -> 时间允许时整体重试一次 -> 输出包级日志。
# 用法：compile-firmware.sh [源码树目录，默认 wrt]

set -eo pipefail

SRC_DIR="${1:-wrt}"
BUILD_LOG="../build.log"
SERIAL_LOG="../build-serial.log"
RETRY_LOG="../build-retry.log"
# 只在 job 已耗时小于这些阈值时重试，给日志输出/上传留余量
MAX_SERIAL_ELAPSED="${MAX_SERIAL_ELAPSED:-14400}"
MAX_RETRY_ELAPSED="${MAX_RETRY_ELAPSED:-16200}"
if command -v nproc >/dev/null 2>&1; then
	JOBS="$(nproc)"
else
	JOBS="${BUILD_JOBS:-4}"
fi

# 从 make 日志里提取失败包名
failed_packages() {
	local log="${1:-}"
	[ -n "$log" ] || return 0
	[ -f "$log" ] || return 0
	sed -n -E 's#.*ERROR: (package/[^ ]+) failed to build.*#\1#p' "$log" | sort -u | head -20
}

# job 已耗时（秒），WRT_START 由 Install BC 步骤写入 GITHUB_ENV
elapsed_seconds() {
	echo $(($(date +%s) - ${WRT_START:-$(date +%s)}))
}

# 输出失败包的包级日志；定位不到失败包时退回日志尾部
dump_logs() {
	local failed="${1:-}" log_src="${2:-$BUILD_LOG}" pkg f
	if [ -n "$failed" ]; then
		for pkg in $failed; do
			find "logs/$pkg" -name '*.txt' -print0 2>/dev/null |
				while IFS= read -r -d '' f; do
					echo "::group::$f"
					tail -n 80 "$f"
					echo "::endgroup::"
				done
		done
		return 0
	fi
	echo "::group::$log_src 尾部（未能定位失败包）"
	tail -n 200 "$log_src" || true
	echo "::endgroup::"
	find logs -name 'compile.txt' -type f -print0 2>/dev/null |
		while IFS= read -r -d '' f; do
			echo "::group::$f"
			tail -n 60 "$f"
			echo "::endgroup::"
		done
}

main() {
	cd "$SRC_DIR" || {
		echo "::error::找不到源码树目录：$SRC_DIR"
		return 1
	}

	local failed elapsed log_src serial_ok pkg
	if make -j"$JOBS" 2>&1 | tee "$BUILD_LOG"; then
		return 0
	fi

	failed="$(failed_packages "$BUILD_LOG")"
	echo "failed package(s): ${failed:-<unknown>}"
	elapsed="$(elapsed_seconds)"
	echo "job 已耗时 ${elapsed}s"

	# 并行构建偶发竞态：失败包先 clean 再串行重编，然后整体重试一次
	log_src="$BUILD_LOG"
	if [ -n "$failed" ] && [ "$elapsed" -lt "$MAX_SERIAL_ELAPSED" ]; then
		serial_ok=1
		for pkg in $failed; do
			echo "::group::串行重编 $pkg"
			if ! make "$pkg/clean" >>"$SERIAL_LOG" 2>&1; then
				echo "::warning::clean $pkg 失败，继续尝试重编"
			fi
			if ! make -j1 V=s "$pkg/compile" 2>&1 | tee -a "$SERIAL_LOG" | tail -n 150; then
				serial_ok=0
			fi
			echo "::endgroup::"
		done
		if [ "$serial_ok" = "1" ]; then
			elapsed="$(elapsed_seconds)"
			if [ "$elapsed" -lt "$MAX_RETRY_ELAPSED" ]; then
				echo "::group::串行重编后整体重试"
				if make -j"$JOBS" 2>&1 | tee "$RETRY_LOG"; then
					echo "::endgroup::"
					echo "::warning::并行构建失败过一次，串行重编后整体重试通过"
					return 0
				fi
				echo "::endgroup::"
				log_src="$RETRY_LOG"
				failed="$(failed_packages "$RETRY_LOG")"
				echo "retry failed package(s): ${failed:-<unknown>}"
			else
				echo "::warning::已耗时 ${elapsed}s，不再整体重试，直接输出失败日志"
			fi
		fi
	fi

	dump_logs "$failed" "$log_src"
	return 1
}

# 被 source（单元测试）时不执行主流程
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
