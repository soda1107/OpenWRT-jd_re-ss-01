#!/bin/bash
# SPDX-License-Identifier: MIT
#
# ccache 须存在精确 KEEP_KEY才清理

set -uo pipefail

ARCH="${WRT_ARCH:-}"
TARGET="${WRT_TARGET:-}"
BRANCH="${WRT_BRANCH:-}"
CONFIG="${WRT_CONFIG:-}"
KEEP_KEY="${KEEP_KEY:-}"
REF="${GITHUB_REF:-}"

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

# 同 ref 一次前缀列表既确认主键存在，也用于删除旧 key；任一步异常都不删 ccache。
prune_ccache() {
	local prefix="$1" keep="$2" list rc=0 id key found=0 deleted=0 kept=0
	if [ -z "$keep" ] || [ -z "$REF" ]; then
		echo "::warning::KEEP_KEY 或 GITHUB_REF 为空，跳过 ccache 清理"
		return 0
	fi
	list="$(gh cache list --key "$prefix" --ref "$REF" --limit 100 \
		--json id,key --jq '.[] | "\(.id)\t\(.key)"')" || rc=$?
	if [ "$rc" -ne 0 ]; then
		echo "::warning::gh cache list 查询失败，跳过 ccache 清理"
		return 0
	fi
	while IFS=$'\t' read -r id key; do
		[ "$key" = "$keep" ] && found=1
	done <<<"$list"
	if [ "$found" -ne 1 ]; then
		echo "::warning::$REF 上无精确 KEEP_KEY（$keep），跳过 ccache 清理"
		return 0
	fi
	echo "== prune ccache with prefix: $prefix (ref $REF) =="
	while IFS=$'\t' read -r id key; do
		[ -n "$id" ] || continue
		# 只删同前缀旧 key，保留当前 key；其它 key 一律不碰。
		case "$key" in "$prefix"*) ;; *) continue ;; esac
		if [ "$key" = "$keep" ]; then
			echo "keep cache: $key ($id)"; kept=$((kept + 1)); continue
		fi
		echo "delete cache: $key ($id)"
		gh cache delete "$id" || true
		deleted=$((deleted + 1))
	done <<<"$list"
	echo "-- 前缀 $prefix：删除 $deleted 条，保留 $kept 条"
}

main() {
	if [ -z "$ARCH" ] || [ -z "$TARGET" ]; then
		echo "::error::WRT_ARCH / WRT_TARGET 未设置，跳过缓存清理"
		return 0
	fi
	if [ "${SKIP_OTHER_CACHES:-}" != "1" ]; then
		if [ "${DL_HIT:-}" != 'true' ]; then
			prune "dl-$ARCH-" "${KEEP_DL_KEY:-}"
		fi
		if [ "${TC_HIT:-}" != 'true' ]; then
			prune "toolchain-$ARCH-$TARGET-$BRANCH-" "${KEEP_TC_KEY:-}"
		fi
		if [ "${PRUNE_LEGACY_TARGET:-}" = "1" ]; then
			prune "$ARCH-$TARGET-$BRANCH-$CONFIG-"
		fi
	fi
	if [ "${SKIP_OTHER_CACHES:-}" = "1" ]; then
		prune_ccache "ccache-$ARCH-$TARGET-" "$KEEP_KEY"
	fi
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
