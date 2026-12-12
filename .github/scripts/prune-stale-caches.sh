#!/bin/bash
# SPDX-License-Identifier: MIT
#
# ccache 刚 save 的 key 必须经 KEEP_KEY 排除，否则按前缀清理会把本次缓存删掉。
#
# DL_HIT/TC_HIT/TG_HIT=true 表示正在复用；KEEP_KEY=本次刚存且必须保留的 ccache key。

set -uo pipefail

ARCH="${WRT_ARCH:-}"
TARGET="${WRT_TARGET:-}"
BRANCH="${WRT_BRANCH:-}"
CONFIG="${WRT_CONFIG:-}"
KEEP_KEY="${KEEP_KEY:-}"

# 列出前缀匹配的缓存（id<TAB>key）；gh 失败不阻塞构建。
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

	if [ "${DL_HIT:-}" != 'true' ]; then
		prune "dl-$ARCH-"
	fi
	prune "ccache-$ARCH-$TARGET-" "$KEEP_KEY"
	if [ "${TC_HIT:-}" != 'true' ]; then
		prune "toolchain-$ARCH-$TARGET-$BRANCH-"
	fi
	if [ "${TG_HIT:-}" != 'true' ]; then
		prune "$ARCH-$TARGET-$BRANCH-$CONFIG-"
	fi
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
