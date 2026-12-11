#!/bin/bash
# SPDX-License-Identifier: MIT
# 针对 prune-stale-caches.sh 的测试。
# 核心回归点：本次运行刚 save 的 ccache key 不能被自己的清理步骤删掉。

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$TESTS_DIR")"
SCRIPT="$ROOT/.github/scripts/prune-stale-caches.sh"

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

# BSD 的 wc -l 会补齐空格，统一去掉；文件不存在时算 0 行
count_lines() {
	if [ -f "$1" ]; then
		wc -l <"$1" | tr -d ' '
	else
		echo 0
	fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# gh 替身优先命中
export PATH="$TESTS_DIR/lib:$PATH"
export FAKE_GH_CACHES="$tmp/caches.tsv"
export FAKE_GH_DELETED="$tmp/deleted.txt"

ARCH=aarch64
TARGET=qualcommax
BRANCH=owrt
CONFIG=IPQ60XX-NOWIFI
CURRENT="ccache-$ARCH-$TARGET-9001-1"

cat >"$FAKE_GH_CACHES" <<EOF
101	ccache-$ARCH-$TARGET-8000-1
102	$CURRENT
103	dl-$ARCH-abcdef
104	toolchain-$ARCH-$TARGET-$BRANCH-deadbeef
105	$ARCH-$TARGET-$BRANCH-$CONFIG-cafebabe
EOF

run_prune() { # $1=DL_HIT $2=TC_HIT $3=TG_HIT
	: >"$FAKE_GH_DELETED"
	env WRT_ARCH="$ARCH" WRT_TARGET="$TARGET" WRT_BRANCH="$BRANCH" WRT_CONFIG="$CONFIG" \
		KEEP_KEY="$CURRENT" DL_HIT="$1" TC_HIT="$2" TG_HIT="$3" \
		bash "$SCRIPT" >"$tmp/out.log" 2>&1
}

echo "== 用例 1：全部未命中，陈旧条目全删，当前 ccache 保留 =="
run_prune false false false
deleted="$(sort "$FAKE_GH_DELETED" | tr '\n' ' ')"
check_eq "删除集合为 101/103/104/105" "101 103 104 105 " "$deleted"
check_eq "当前 ccache key 未被删除" "0" "$(grep -c '^102$' "$FAKE_GH_DELETED" || true)"
grep -q "keep cache: $CURRENT (102)" "$tmp/out.log" && ok "日志确认保留当前 key" ||
	bad "日志未确认保留当前 key"
grep -q -- "-- 前缀 ccache-$ARCH-$TARGET-：删除 1 条，保留 1 条" "$tmp/out.log" &&
	ok "ccache 前缀统计：删除 1 条、保留 1 条" || bad "ccache 前缀统计不对：$(grep -- '-- 前缀' "$tmp/out.log" | tr '\n' ' ')"

echo "== 用例 2：缓存命中时不清理对应前缀 =="
run_prune true true true
deleted="$(sort "$FAKE_GH_DELETED" | tr '\n' ' ')"
check_eq "只删陈旧 ccache（101）" "101 " "$deleted"

echo "== 用例 3：KEEP_KEY 为空时给出告警但仍工作（不会静默删光） =="
: >"$FAKE_GH_DELETED"
env WRT_ARCH="$ARCH" WRT_TARGET="$TARGET" WRT_BRANCH="$BRANCH" WRT_CONFIG="$CONFIG" \
	DL_HIT=true TC_HIT=true TG_HIT=true \
	bash "$SCRIPT" >"$tmp/out3.log" 2>&1
grep -q 'KEEP_KEY 为空' "$tmp/out3.log" && ok "空 KEEP_KEY 有 ::warning::" || bad "空 KEEP_KEY 没有告警"

echo "== 用例 4：缺 WRT_ARCH 时安全跳过 =="
: >"$FAKE_GH_DELETED"
env -u WRT_ARCH WRT_TARGET="$TARGET" bash "$SCRIPT" >"$tmp/out4.log" 2>&1
rc=$?
check_eq "退出码 0" "0" "$rc"
check_eq "没有调用 gh delete" "0" "$(count_lines "$FAKE_GH_DELETED")"

echo "== 用例 5：gh 不可用时不影响构建（不报错退出） =="
: >"$FAKE_GH_DELETED"
env PATH="/usr/bin:/bin" WRT_ARCH="$ARCH" WRT_TARGET="$TARGET" WRT_BRANCH="$BRANCH" \
	WRT_CONFIG="$CONFIG" KEEP_KEY="$CURRENT" DL_HIT=false TC_HIT=false TG_HIT=false \
	bash "$SCRIPT" >"$tmp/out5.log" 2>&1
check_eq "退出码 0" "0" "$?"

echo
echo "prune-stale-caches.test.sh: $((checks - fails))/$checks 通过"
[ "$fails" -eq 0 ] || exit 1
