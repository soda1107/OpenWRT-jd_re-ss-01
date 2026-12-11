#!/bin/bash
# SPDX-License-Identifier: MIT
# 清理陈旧 Actions 缓存。由 WRT-CORE.yml 的 "Prune Stale Caches" 步骤调用。
#
# 关键约束：ccache 是本次运行在 "Save ccache" 步骤刚写入的 key，
# 而这里按前缀列出并删除，若不做排除就会把刚存的那份一起删掉（跨运行永远保留不住）。
# 因此 ccache 前缀必须传入 KEEP_KEY，逐条比对 key 后跳过。
#
# 依赖环境变量：WRT_ARCH、WRT_TARGET、WRT_BRANCH、WRT_CONFIG、
#               DL_HIT、TC_HIT、TG_HIT（'true' 表示本次命中了该缓存，说明正在复用、无需清理）、
#               KEEP_KEY（本次运行刚保存的 ccache key，必须保留）

set -uo pipefail

ARCH="${WRT_ARCH:-}"
TARGET="${WRT_TARGET:-}"
BRANCH="${WRT_BRANCH:-}"
CONFIG="${WRT_CONFIG:-}"
KEEP_KEY="${KEEP_KEY:-}"

# 列出前缀匹配的缓存，输出 "id<TAB>key"。
# GitHub API 的 key 过滤是「精确或前缀」匹配，所以前缀过滤由服务端完成。
# gh 本身失败时不阻塞构建（与原实现一致：清理属于收尾动作，失败不应改变构建结论）。
list_caches() {
	local prefix="$1"
	gh cache list --key "$prefix" --limit 100 --json id,key --jq '.[] | "\(.id)\t\(.key)"' || true
}

prune() {
	local prefix="$1" keep="${2:-}" id key deleted=0 kept=0
	echo "== prune caches with prefix: $prefix =="
	while IFS=$'\t' read -r id key; do
		[ -n "$id" ] || continue
		if [ -n "$keep" ] && [ "$key" = "$keep" ]; then
			echo "keep cache: $key ($id)"
			kept=$((kept + 1))
			continue
		fi
		echo "delete cache: $key ($id)"
		gh cache delete "$id" || true
		deleted=$((deleted + 1))
	done < <(list_caches "$prefix")
	echo "-- 前缀 $prefix：删除 $deleted 条，保留 $kept 条"
}

main() {
	if [ -z "$ARCH" ] || [ -z "$TARGET" ]; then
		echo "::error::WRT_ARCH / WRT_TARGET 未设置，跳过缓存清理"
		return 0
	fi
	[ -n "$KEEP_KEY" ] ||
		echo "::warning::KEEP_KEY 为空 —— 本次刚保存的 ccache 可能被一起清理"

	# 缓存命中说明本次正在复用，没有可删的陈旧条目
	if [ "${DL_HIT:-}" != 'true' ]; then
		prune "dl-$ARCH-"
	fi
	# ccache：显式保留本次 run 刚 save 的 key
	prune "ccache-$ARCH-$TARGET-" "$KEEP_KEY"
	if [ "${TC_HIT:-}" != 'true' ]; then
		prune "toolchain-$ARCH-$TARGET-$BRANCH-"
	fi
	if [ "${TG_HIT:-}" != 'true' ]; then
		prune "$ARCH-$TARGET-$BRANCH-$CONFIG-"
	fi
	return 0
}

# 被 source（单元测试）时不执行主流程
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
