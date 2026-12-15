#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 配置入口离线夹具：用真实 Config 对照 a337109 语义，验证两入口共用链与失败传播。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PASS=0 FAIL=0
pass() { printf 'PASS %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }
assert_eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "expected [$2] got [$3]"; }
assert_has() { grep -qF -- "$2" <<<"$3" && pass "$1" || fail "$1" "missing [$2]"; }
assert_hasnt() { grep -qF -- "$2" <<<"$3" && fail "$1" "unexpected [$2]" || pass "$1"; }

mkdir -p "$TMP/wrt/target/linux/qualcommax/ipq60xx" \
	"$TMP/wrt/target/linux/qualcommax/ipq60xx/dts" \
	"$TMP/wrt/target/linux/qualcommax/image" \
	"$TMP/wrt/package" "$TMP/work/Config" "$TMP/work/Scripts" "$TMP/bin"
touch "$TMP/wrt/target/linux/qualcommax/ipq60xx/config-default" \
	"$TMP/wrt/target/linux/qualcommax/image/ipq60xx.mk"
cp "$ROOT/Scripts/function.sh" "$TMP/work/Scripts/function.sh"
cp "$ROOT/Config/IPQ60XX-NOWIFI.txt" "$TMP/work/Config/IPQ60XX-NOWIFI.txt"
printf 'CONFIG_FROM_GENERAL=y\n' >"$TMP/work/Config/GENERAL.txt"
printf 'CONFIG_FROM_PRIVATE=y\n' >"$TMP/work/Config/PRIVATE.txt"

cat >"$TMP/bin/make" <<'EOF'
#!/usr/bin/env bash
echo "make $*" >>"$CALLS"
[ "${MAKE_FAIL:-0}" != 1 ]
EOF
chmod +x "$TMP/bin/make"

write_stubs() {
	# Settings 是原脚本的紧凑行为夹具：真实读取 PRIVATE/PACKAGE，不硬编码测试结果。
	cat >"$TMP/work/Scripts/Settings.sh" <<'EOF'
#!/usr/bin/env bash
cat "$GITHUB_WORKSPACE/Config/PRIVATE.txt" >>./.config || exit 1
if [ -n "${WRT_PACKAGE:-}" ]; then printf '%s\n' "$WRT_PACKAGE" >>./.config || exit 1; fi
printf '%s\n' CONFIG_PACKAGE_luci=y CONFIG_LUCI_LANG_zh_Hans=y \
	"CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" \
	"CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >>./.config || exit 1
echo settings >>"$CALLS"
[ "${SETTINGS_FAIL:-0}" != 1 ]
EOF
	cat >"$TMP/work/Scripts/AssertConfig.sh" <<'EOF'
#!/usr/bin/env bash
echo assert >>"$CALLS"
[ "${ASSERT_FAIL:-0}" != 1 ]
EOF
	cat >"$TMP/work/hook.sh" <<'EOF'
#!/usr/bin/env bash
echo host >>"$CALLS"
echo 'CONFIG_FROM_HOOK=y' >>./.config || exit 1
[ "${HOOK_FAIL:-0}" != 1 ]
EOF
	cat >"$TMP/work/fail-hook.sh" <<'EOF'
#!/usr/bin/env bash
echo host >>"$CALLS"
exit 7
EOF
cat >"$TMP/work/fail-settings.sh" <<'EOF'
#!/usr/bin/env bash
echo settings >>"$CALLS"
exit 7
EOF
}
write_stubs

run_chain() {
	rm -f "$TMP/calls" "$TMP/wrt/.config" "$TMP/out"
	(
		cd "$TMP/wrt"
		set +u  # bash 3.2：先安全地展开可选夹具开关，再恢复严格模式。
		export PATH="$TMP/bin:$PATH"
		export GITHUB_WORKSPACE="$TMP/work" WRT_CONFIG=IPQ60XX-NOWIFI
		export WRT_THEME=argon WRT_DATE=test CALLS="$TMP/calls" WRT_PACKAGE='CONFIG_FROM_PACKAGE=y'
		export SHOW_CONFIG="${SHOW_CONFIG:-0}" MAKE_FAIL="${MAKE_FAIL:-0}"
		export MODE MODE_SAVED="${MODE:-local}" SETTINGS_FAIL="${SETTINGS_FAIL:-0}" HOOK_FAIL="${HOOK_FAIL:-0}"
		export ASSERT_FAIL="${ASSERT_FAIL:-0}"
		export HOOK="${HOOK:-}" JOBS="${JOBS:-}" SETTINGS="${SETTINGS:-}"
		set -u
		source "$TMP/work/Scripts/function.sh"
		resolve_device_params "$MODE_SAVED" || exit 1
		prepare_config "${HOOK:-}" "$MODE_SAVED" "${JOBS:-}" \
			"${SETTINGS:-}"
		RC=$?
		echo "RC=$RC"
		printf 'arch=%s target=%s\n' "$WRT_ARCH" "$WRT_TARGET" >"$TMP/out"
	) >"$TMP/log" 2>&1 || true
	RC="$(grep '^RC=' <<<"$(cat "$TMP/log")" | tail -n 1 | cut -d= -f2)"
	[ -n "$RC" ] || RC=1
	ORDER="$(cat "$TMP/calls" 2>/dev/null || true)"
	CFG="$(cat "$TMP/wrt/.config" 2>/dev/null || true)"
	LOG="$(cat "$TMP/log")"
	OUT="$(cat "$TMP/out" 2>/dev/null || true)"
}

# 1. 解析与 a337109 兼容：WRT_ARCH=qualcommax_ipq60xx；CI target 小写、本地大写。
run_chain
assert_eq local_parse 'arch=qualcommax_ipq60xx target=QUALCOMMAX' "$OUT"
MODE=ci run_chain
assert_eq ci_parse 'arch=qualcommax_ipq60xx target=qualcommax' "$OUT"
# 2. 公共链顺序与真实覆盖顺序；动态主题恢复。
run_chain
assert_eq order_host_absent '' "$(grep '^host$' "$TMP/calls" || true)"
	assert_eq order_settings 1 "$(grep -n '^settings$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
	assert_eq order_defconfig 2 "$(grep -n '^make defconfig$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
	assert_eq order_assert 3 "$(grep -n '^assert$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
dev="$(grep -n 'CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_jdcloud_re-ss-01=y' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
gen="$(grep -n '^CONFIG_FROM_GENERAL=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
priv="$(grep -n '^CONFIG_FROM_PRIVATE=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
pkg="$(grep -n '^CONFIG_FROM_PACKAGE=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
assert_eq device_before_general device_first "$([ "$dev" -lt "$gen" ] && echo device_first || echo wrong)"
assert_eq general_before_private general_first "$([ "$gen" -lt "$priv" ] && echo general_first || echo wrong)"
assert_eq private_before_package private_first "$([ "$priv" -lt "$pkg" ] && echo private_first || echo wrong)"
assert_has config_luci 'CONFIG_PACKAGE_luci=y' "$CFG"
assert_has config_luci_lang 'CONFIG_LUCI_LANG_zh_Hans=y' "$CFG"
assert_has config_dynamic_theme 'CONFIG_PACKAGE_luci-theme-argon=y' "$CFG"
assert_has config_theme_app 'CONFIG_PACKAGE_luci-app-argon-config=y' "$CFG"

# 4. CI 差异：host hook 在 Settings 前，defconfig 并行。
HOOK="$TMP/work/hook.sh" JOBS=2 SHOW_CONFIG=1 run_chain
assert_eq ci_settings_order 1 "$(grep -n '^settings$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq ci_hook_order 2 "$(grep -n '^host$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq ci_defconfig_order 3 "$(grep -n '^make defconfig -j2$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq ci_assert_order 4 "$(grep -n '^assert$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_has ci_hook_config 'CONFIG_FROM_HOOK=y' "$CFG"
assert_has ci_parallel_defconfig 'make defconfig -j2' "$ORDER"

# 5. 关键失败不被 && 列表吞掉。
HOOK="$TMP/work/fail-hook.sh" run_chain
assert_eq hook_fail_rc 1 "$RC"
assert_eq hook_fail_settings_order 1 "$(grep -n '^settings$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq hook_fail_no_defconfig '' "$(grep '^make defconfig$' "$TMP/calls" || true)"
assert_eq hook_fail_no_assert '' "$(grep '^assert$' "$TMP/calls" || true)"
SETTINGS="$TMP/work/fail-settings.sh" run_chain
assert_eq settings_fail_rc 1 "$RC"
assert_eq settings_fail_no_defconfig '' "$(grep '^make defconfig$' "$TMP/calls" || true)"
ASSERT_FAIL=1 run_chain
assert_eq assert_fail_rc 1 "$RC"
assert_eq assert_fail_stop 'assert' "$(grep '^assert$' "$TMP/calls" | tail -n 1)"
assert_has assert_defconfig_ran 'make defconfig' "$ORDER"

# fake make 失败时退出码必须为非零，且断言不再调用。
MAKE_FAIL=1 run_chain
assert_eq make_fail_rc 1 "$RC"
assert_eq make_fail_no_assert '' "$(grep '^assert$' "$TMP/calls" || true)"

# 7. 两入口都调用同一条公共链，差异仅为 hook 与 defconfig 并发参数。
assert_has diy_shared_chain 'prepare_config' "$(cat "$ROOT/diy.sh")"
assert_hasnt diy_no_extra_chain 'finish_config' "$(cat "$ROOT/diy.sh")"
assert_has ci_shared_chain 'prepare_config \' "$(cat "$ROOT/.github/workflows/WRT-CORE.yml")"
assert_has ci_hook_arg 'prepare-build-host.sh' "$(cat "$ROOT/.github/workflows/WRT-CORE.yml")"
assert_has ci_early_parse 'resolve_device_params ci || exit 1' "$(cat "$ROOT/.github/workflows/WRT-CORE.yml")"
assert_hasnt ci_no_extra_chain 'finish_config' "$(cat "$ROOT/.github/workflows/WRT-CORE.yml")"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
