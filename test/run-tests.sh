#!/bin/bash
# SPDX-License-Identifier: MIT
# 运行 test/ 下全部 *.test.sh。本地与 CI 都可以直接跑：
#   bash test/run-tests.sh

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$TESTS_DIR/.." || exit 1

total=0
failed=0
failed_names=""

for t in "$TESTS_DIR"/*.test.sh; do
	[ -f "$t" ] || continue
	total=$((total + 1))
	printf '\n########## %s ##########\n' "$(basename "$t")"
	if bash "$t"; then
		printf -- '--- PASS %s\n' "$(basename "$t")"
	else
		failed=$((failed + 1))
		failed_names="$failed_names $(basename "$t")"
		printf -- '--- FAIL %s\n' "$(basename "$t")"
	fi
done

printf '\n===== 测试汇总：%d 个文件，%d 失败 =====\n' "$total" "$failed"
if [ "$failed" -ne 0 ]; then
	printf '失败用例：%s\n' "$failed_names"
	exit 1
fi
