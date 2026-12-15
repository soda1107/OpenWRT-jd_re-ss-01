#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 插件替换离线夹具：fake git/sleep 与临时 feeds，验证成功后才精准清理。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
pass() { printf 'PASS %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }
assert_eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "expected [$2] got [$3]"; }
assert_has() { grep -qF -- "$2" <<<"$3" && pass "$1" || fail "$1" "missing [$2]"; }
assert_hasnt() { grep -qF -- "$2" <<<"$3" && fail "$1" "unexpected [$2]" || pass "$1"; }

mkdir -p "$TMP/bin" "$TMP/work/Scripts" "$TMP/src/package" "$TMP/src/feeds/luci/applications" "$TMP/src/feeds/packages/net"
cp "$ROOT/Scripts/Packages.sh" "$TMP/work/Scripts/Packages.sh"
cat >"$TMP/work/Scripts/Cores.sh" <<'EOF'
#!/usr/bin/env bash
echo "cores $*" >>"$CALLS"
EOF
chmod +x "$TMP/work/Scripts/Cores.sh"
cat >"$TMP/bin/sleep" <<'EOF'
#!/usr/bin/env bash
echo "sleep $*" >>"$CALLS"
EOF
chmod +x "$TMP/bin/sleep"

seed_feeds() {
	mkdir -p "$TMP/src/feeds/luci/applications/luci-app-passwall" \
		"$TMP/src/feeds/luci/applications/luci-app-passwall2" \
		"$TMP/src/feeds/luci/applications/luci-app-passwall-extra" \
		"$TMP/src/feeds/luci/applications/luci-app-mosdns" \
		"$TMP/src/feeds/luci/applications/luci-app-dockerman" \
		"$TMP/src/feeds/luci/applications/luci-app-bypass" \
		"$TMP/src/feeds/packages/net/v2ray-geodata"
	for d in "$TMP/src/feeds/luci/applications"/* "$TMP/src/feeds/packages/net/v2ray-geodata"; do
		printf 'original\n' >"$d/Makefile"
	done
}

write_fake_git() {
	cat >"$TMP/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >>"$CALLS"
case "$1 $2" in
	"clone --depth=1")
		# $7=目标目录；由目录名推导包子目录名，模拟 pkg 提取结构。
		dir="$7"
		[ "${FAKE_CLONE_MODE:-ok}" = fail ] && exit 1
		mkdir -p "$dir"
		printf 'clone\n' >"$dir/.git-stub"
		if [ "${FAKE_CLONE_MODE:-ok}" = extract_ok ]; then
			pkg="${dir#openwrt-}"
			pkg="$(printf '%s' "$pkg" | tr '[:upper:]' '[:lower:]')"
			mkdir -p "$dir/$pkg"
			printf 'replacement\n' >"$dir/$pkg/Makefile"
		fi
		exit 0
		;;
	"-C"*)
		printf 'abcdef1\n'
		;;
	"-C rev-parse")
		printf 'abcdef1\n'
		;;
	rev-parse)
		printf 'abcdef1\n'
		;;
esac
EOF
	chmod +x "$TMP/bin/git"
}

run_packages() {
	local mode="$1"
	find "$TMP/src/package" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
	rm -f "$TMP/work/packages.lock"
	seed_feeds
	write_fake_git
	export FAKE_CLONE_MODE="$mode"
	(
		cd "$TMP/src/package"
		PATH="$TMP/bin:$PATH" GITHUB_WORKSPACE="$TMP/work" CALLS="$TMP/calls" \
			bash -uo pipefail "$TMP/work/Scripts/Packages.sh"
	) >"$TMP/log" 2>&1 || true
	RC=$?
	OUT="$(cat "$TMP/log")"
	LOCK="$(cat "$TMP/work/packages.lock" 2>/dev/null || true)"
	CALLZ="$(cat "$TMP/calls" 2>/dev/null || true)"
}

# 1. passwall 克隆失败：原 feeds 全部保留，不记成功，不进入 bottom cleanup。
FAKE_TARGET=passwall run_packages fail
assert_eq clone_fail_rc 0 "$RC"
assert_has clone_fail_original_kept original "$(cat "$TMP/src/feeds/luci/applications/luci-app-passwall/Makefile")"
assert_hasnt clone_fail_no_success_lock 'passwall Openwrt-Passwall/openwrt-passwall main abcdef1' "$LOCK"
assert_has clone_fail_lock 'CLONE-FAILED' "$LOCK"

# 2. pkg 提取失败（无预期 Makefile）：原 feeds 保留，不记成功，记录 EXTRACT-FAILED。
run_packages extract_bad
assert_eq extract_fail_rc 0 "$RC"
assert_has extract_fail_original_kept original "$(cat "$TMP/src/feeds/luci/applications/luci-app-passwall/Makefile")"
assert_has extract_fail_lock 'EXTRACT-FAILED' "$LOCK"
assert_hasnt extract_fail_no_success_lock 'passwall Openwrt-Passwall/openwrt-passwall main abcdef1' "$LOCK"

# 3. 成功：只删除精确替代的 feeds；名称相近和独立策略保留；成功记账。
run_packages extract_ok
assert_eq success_rc 0 "$RC"
assert_eq success_passwall_gone gone "$([ -e "$TMP/src/feeds/luci/applications/luci-app-passwall" ] && echo present || echo gone)"
assert_eq success_passwall2_gone gone "$([ -e "$TMP/src/feeds/luci/applications/luci-app-passwall2" ] && echo present || echo gone)"
assert_has success_similar_kept original "$(cat "$TMP/src/feeds/luci/applications/luci-app-passwall-extra/Makefile")"
assert_has success_dockerman_kept original "$(cat "$TMP/src/feeds/luci/applications/luci-app-dockerman/Makefile")"
assert_has success_bypass_kept original "$(cat "$TMP/src/feeds/luci/applications/luci-app-bypass/Makefile")"
assert_has success_lock 'passwall Openwrt-Passwall/openwrt-passwall main abcdef1' "$LOCK"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
