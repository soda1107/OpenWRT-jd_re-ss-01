#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# prune-stale-caches.sh 的离线回归：fake gh，不访问 GitHub。
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/prune-stale-caches.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
pass() { printf 'PASS %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }
assert_eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "expected [$2] got [$3]"; }
assert_has() { grep -qF -- "$2" <<<"$3" && pass "$1" || fail "$1" "missing [$2]"; }
assert_hasnt() { grep -qF -- "$2" <<<"$3" && fail "$1" "unexpected [$2]" || pass "$1"; }

reset() {
	local name="$1"
	CASE="$TMP/$name"; mkdir -p "$CASE/bin"
	printf '' >"$CASE/calls"; printf '' >"$CASE/deletes"
	printf '' >"$CASE/entries"
	export GH_CALLS="$CASE/calls" GH_DELETES="$CASE/deletes" GH_ENTRIES="$CASE/entries"
	export GH_LIST_FAIL=0
	cat >"$CASE/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_CALLS"
if [ "${1:-}" = cache ] && [ "${2:-}" = list ]; then
	[ "${GH_LIST_FAIL:-0}" = 1 ] && exit 1
	cat "$GH_ENTRIES"
elif [ "${1:-}" = cache ] && [ "${2:-}" = delete ]; then
	printf '%s\n' "${3:-}" >>"$GH_DELETES"
fi
EOF
	chmod +x "$CASE/bin/gh"
}

run() {
	local keep="${1-ccache-x86_64-arm-new}" ref="${2-refs/heads/main}"
	OUT="$(cd "$CASE" && PATH="$CASE/bin:$PATH" \
		WRT_ARCH=x86_64 WRT_TARGET=arm WRT_BRANCH=main WRT_CONFIG=test \
		KEEP_KEY="$keep" GITHUB_REF="$ref" DL_HIT=true TC_HIT=true TG_HIT=true \
		bash "$SCRIPT" 2>&1)" || true
	CALLZ="$(cat "$GH_CALLS")"; DELETES="$(cat "$GH_DELETES")"
}

# 1. 新 key 未出现（保存跳过/失败的等价场景）：旧 key 也不能删。
reset save_skipped
printf '101\tccache-x86_64-arm-old\n' >"$GH_ENTRIES"
run
assert_eq save_skipped_no_delete 0 "$(grep -c . <<<"$DELETES" || true)"
assert_has save_skipped_warning '无精确 KEEP_KEY' "$OUT"

# 2. 查询失败：fail closed。
reset query_fail
export GH_LIST_FAIL=1
printf '101\tccache-x86_64-arm-old\n102\tccache-x86_64-arm-new\n' >"$GH_ENTRIES"
run
assert_eq query_fail_no_delete 0 "$(grep -c . <<<"$DELETES" || true)"
assert_has query_fail_warning '查询失败' "$OUT"

# 3. 只有相似 key（前缀匹配但非精确）：fail closed。
reset similar_only
printf '101\tccache-x86_64-arm-newer\n' >"$GH_ENTRIES"
run
assert_eq similar_no_delete 0 "$(grep -c . <<<"$DELETES" || true)"

# 4. KEEP_KEY / ref 缺失：fail closed。
reset missing_keep
printf '101\tccache-x86_64-arm-new\n' >"$GH_ENTRIES"
run '' refs/heads/main
assert_eq missing_keep_no_delete 0 "$(grep -c . <<<"$DELETES" || true)"
assert_has missing_keep_warning 'KEEP_KEY 或 GITHUB_REF 为空' "$OUT"
reset missing_ref
printf '101\tccache-x86_64-arm-new\n' >"$GH_ENTRIES"
run ccache-x86_64-arm-new ''
assert_eq missing_ref_no_delete 0 "$(grep -c . <<<"$DELETES" || true)"

# 5. 精确 key 存在：只删同 ref 列表中的旧 key，保留当前 key；列表查询一次。
reset happy
printf '101\tccache-x86_64-arm-old\n102\tccache-x86_64-arm-new\n103\tother-key\n' >"$GH_ENTRIES"
run
assert_eq happy_delete_count 1 "$(grep -c . <<<"$DELETES" || true)"
assert_eq happy_deleted_id 101 "$(cat "$GH_DELETES")"
assert_eq happy_list_count 1 "$(grep -c '^cache list ' <<<"$CALLZ" || true)"
assert_has happy_ref 'cache list --key ccache-x86_64-arm- --ref refs/heads/main' "$CALLZ"
assert_hasnt happy_no_wildcard_delete 'cache delete --key' "$CALLZ"

# 6. ccache 因故跳过时，dl/toolchain/target 的原清理语义仍在。
reset other_caches
export GH_LIST_FAIL=1
printf '101\tccache-x86_64-arm-new\n' >"$GH_ENTRIES"
OUT="$(cd "$CASE" && PATH="$CASE/bin:$PATH" \
	WRT_ARCH=x86_64 WRT_TARGET=arm WRT_BRANCH=main WRT_CONFIG=test \
	KEEP_KEY=ccache-x86_64-arm-new GITHUB_REF=refs/heads/main \
	DL_HIT=false TC_HIT=true TG_HIT=false bash "$SCRIPT" 2>&1)" || true
CALLZ="$(cat "$GH_CALLS")"
assert_has other_dl 'cache list --key dl-x86_64-' "$CALLZ"
assert_has other_target 'cache list --key x86_64-arm-main-test-' "$CALLZ"
assert_hasnt other_no_toolchain 'cache list --key toolchain-' "$CALLZ"
assert_eq other_no_ref_on_legacy 0 "$(grep '^cache list ' <<<"$CALLZ" | grep -c 'dl-x86_64-.*--ref\|x86_64-arm-main-test-.*--ref' || true)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
