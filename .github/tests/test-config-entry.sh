#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# 配置入口离线夹具：验证参数解析、执行顺序与覆盖顺序，不调用真实 OpenWrt/feeds。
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
	"$TMP/wrt/target/linux/qualcommax/image" \
	"$TMP/wrt/target/linux/qualcommax/ipq60xx/dts" \
	"$TMP/wrt/package" "$TMP/work/Config" "$TMP/work/Scripts" "$TMP/bin"
cp "$ROOT/Scripts/function.sh" "$TMP/work/Scripts/function.sh"
cat >"$TMP/work/Config/IPQ60XX-NOWIFI.txt" <<'EOF'
CONFIG_TARGET_qualcommax=y
# CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_Default is not set
CONFIG_TARGET_DEVICE_qualcommax_ipq60xx_DEVICE_jdcloud_re-ss-01=y
CONFIG_FROM_DEVICE=y
EOF
cat >"$TMP/work/Config/GENERAL.txt" <<'EOF'
CONFIG_FROM_GENERAL=y
CONFIG_PACKAGE_luci=y
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG_PACKAGE_luci-theme-argon=y
EOF
printf 'CONFIG_FROM_PRIVATE=y\n' >"$TMP/work/Config/PRIVATE.txt"

cat >"$TMP/bin/make" <<'EOF'
#!/usr/bin/env bash
echo "make $*" >>"$CALLS"
EOF
chmod +x "$TMP/bin/make"

write_settings_stub() {
	cat >"$TMP/work/Scripts/Settings.sh" <<'EOF'
#!/usr/bin/env bash
cat >>./.config <<'CONFIG'
CONFIG_FROM_PRIVATE=y
CONFIG_FROM_PACKAGE=y
CONFIG_PACKAGE_luci=y
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG
run_stage settings
[ "${SETTINGS_FAIL:-0}" != 1 ]
EOF
}

write_assert_stub() {
	cat >"$TMP/work/Scripts/AssertConfig.sh" <<'EOF'
#!/usr/bin/env bash
run_stage assert
[ "${ASSERT_FAIL:-0}" != 1 ]
EOF
}

run_stage() {
	local stage="$1"
	echo "$stage" >>"$CALLS"
	case "$stage" in
		"settings") [ "${SETTINGS_FAIL:-0}" != 1 ] ;;
		"assert") [ "${ASSERT_FAIL:-0}" != 1 ] ;;
		*) true ;;
	esac
}
export -f run_stage

run_params() {
	local name="$1" config="$2" arch="${3:-}"
	rm -f "$TMP/out"
	(
		cd "$TMP/wrt"
		export GITHUB_WORKSPACE="$TMP/work" WRT_CONFIG="$config" WRT_ARCH="$arch"
		source "$TMP/work/Scripts/function.sh"
		resolve_device_params
		printf '%s|%s\n' "$WRT_ARCH" "$WRT_TARGET" >"$TMP/out"
	) >"$TMP/log" 2>&1 || true
	PARAMS="$(cat "$TMP/out" 2>/dev/null || true)"
	LOG="$(cat "$TMP/log")"
}

run_params ok IPQ60XX-NOWIFI
assert_eq params_default 'jdcloud_re-ss-01|QUALCOMMAX' "$PARAMS"
run_params override IPQ60XX-NOWIFI custom_arch
assert_eq params_arch_override 'custom_arch|QUALCOMMAX' "$PARAMS"
printf 'CONFIG_TARGET_qualcommax=y\n' >"$TMP/work/Config/INVALID.txt"
run_params invalid INVALID
assert_eq invalid_no_params '' "$PARAMS"
assert_has invalid_error 'WRT_ARCH 为空' "$LOG"

run_prepare() {
	rm -f "$TMP/calls" "$TMP/wrt/.config"
	(
		cd "$TMP/wrt"
		export PATH="$TMP/bin:$PATH"
		export GITHUB_WORKSPACE="$TMP/work" WRT_CONFIG=IPQ60XX-NOWIFI
		export WRT_THEME=argon WRT_IP=192.168.10.1 WRT_NAME=OWRT
		export WRT_SSID=OWRT WRT_WORD=12345678 WRT_MARK=DaeWRT WRT_DATE=test
		export WRT_PACKAGE='CONFIG_FROM_PACKAGE=y' CALLS="$TMP/calls"
		source "$TMP/work/Scripts/function.sh"
		prepare_config
	) >"$TMP/log" 2>&1 || true
	ORDER="$(cat "$TMP/calls" 2>/dev/null || true)"
	CFG="$(cat "$TMP/wrt/.config" 2>/dev/null || true)"
	LOG="$(cat "$TMP/log")"
}

write_settings_stub
write_assert_stub
run_prepare
assert_eq order_settings 1 "$(grep -n '^settings$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq order_defconfig 2 "$(grep -n '^make defconfig$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_eq order_assert 3 "$(grep -n '^assert$' "$TMP/calls" | head -n 1 | cut -d: -f1)"
assert_has config_device 'CONFIG_FROM_DEVICE=y' "$CFG"
assert_has config_general 'CONFIG_FROM_GENERAL=y' "$CFG"
assert_has config_private 'CONFIG_FROM_PRIVATE=y' "$CFG"
assert_has config_package 'CONFIG_FROM_PACKAGE=y' "$CFG"
device_line="$(grep -n '^CONFIG_FROM_DEVICE=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
general_line="$(grep -n '^CONFIG_FROM_GENERAL=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
private_line="$(grep -n '^CONFIG_FROM_PRIVATE=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
package_line="$(grep -n '^CONFIG_FROM_PACKAGE=y$' "$TMP/wrt/.config" | head -n 1 | cut -d: -f1)"
assert_eq device_before_general device_first "$([ "$device_line" -lt "$general_line" ] && echo device_first || echo wrong)"
assert_eq general_before_private general_first "$([ "$general_line" -lt "$private_line" ] && echo general_first || echo wrong)"
assert_eq private_before_package private_first "$([ "$private_line" -lt "$package_line" ] && echo private_first || echo wrong)"
assert_eq package_last package_last "$([ "$package_line" -gt "$private_line" ] && echo package_last || echo wrong)"
assert_has config_luci 'CONFIG_PACKAGE_luci=y' "$CFG"
assert_has config_luci_lang 'CONFIG_LUCI_LANG_zh_Hans=y' "$CFG"
assert_has config_luci_theme 'CONFIG_PACKAGE_luci-theme-argon=y' "$CFG"

# 任一后置阶段失败必须中止，不能吞错。
cat >"$TMP/work/Scripts/Settings.sh" <<'EOF'
#!/usr/bin/env bash
run_stage settings
exit 7
EOF
run_prepare
assert_eq fail_settings_no_defconfig '' "$(grep '^make defconfig$' "$TMP/calls" || true)"
assert_eq fail_settings_no_assert '' "$(grep '^assert$' "$TMP/calls" || true)"
write_settings_stub
cat >"$TMP/work/Scripts/AssertConfig.sh" <<'EOF'
#!/usr/bin/env bash
run_stage assert
exit 7
EOF
run_prepare
assert_has fail_assert_defconfig 'make defconfig' "$ORDER"
assert_eq fail_assert_last 'assert' "$(grep '^assert$' "$TMP/calls" | tail -n 1)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
