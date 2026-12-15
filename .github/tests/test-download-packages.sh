#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# download-packages.sh 的离线回归测试：不访问网络、不调用真实 make。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$SCRIPT_DIR/scripts/download-packages.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
pass() { printf 'PASS %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }

# Linux 用 sha256sum，macOS 回退 shasum。
hash256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum | awk '{print $1}'
	else
		shasum -a 256 | awk '{print $1}'
	fi
}

assert_eq() {
	local name="$1" expected="$2" actual="$3"
	if [ "$expected" = "$actual" ]; then pass "$name"; else fail "$name" "expected [$expected] got [$actual]"; fi
}
assert_has() {
	local name="$1" needle="$2" hay="$3"
	if grep -qF -- "$needle" <<<"$hay"; then pass "$name"; else fail "$name" "missing [$needle]"; fi
}
assert_hasnt() {
	local name="$1" needle="$2" hay="$3"
	if grep -qF -- "$needle" <<<"$hay"; then fail "$name" "unexpected [$needle]"; else pass "$name"; fi
}

# 每个测试沙箱：有效清单 + 有效 rules.zip + 空的计划/调用记录。
reset_case() {
	local name="$1"
	CASE="$TMP/$name"
	rm -rf "$CASE"
	mkdir -p "$CASE/bin" "$CASE/wrt/dl" "$CASE/wrt/tmp"
	SHA="$(printf 'rules-%s' "$name" | hash256)"
	printf '202612072204 %s\n' "$SHA" >"$CASE/wrt/tmp/.v2ray-geodata"
	printf 'rules-%s' "$name" >"$CASE/wrt/dl/rules.zip"
	printf '' >"$CASE/state-plan"
	printf '' >"$CASE/state-calls"
	export FAKE_PLAN="$CASE/state-plan"
	export FAKE_CALLS="$CASE/state-calls"
	export CASE_NAME="$name"
	export CASE
	unset SERIAL_FIX SERIAL_GHOST FAKE_TEE_FAIL FAKE_HASH_FAIL
}

write_round() {
	if [ "$#" -ge 2 ]; then
		printf '%s %s\n' "$1" "$2" >>"$FAKE_PLAN"
	else
		printf '%s\n' "$1" >>"$FAKE_PLAN"
	fi
}

# fake make：只有 "make download -j..." 消耗计划；串行诊断单独处理。
install_fake_bin() {
	cat >"$CASE/bin/make" <<'EOF'
#!/usr/bin/env bash
set -u
printf 'make %s\n' "$*" >>"$FAKE_CALLS"
case "$*" in
	-j1\ V=s\ *download)
		echo "SERIAL-DIAG-BODY $*"
		if [ "${SERIAL_GHOST:-0}" = 1 ]; then
			echo "ERROR: package/ghost failed"
		fi
		if [ "${SERIAL_FIX:-0}" = 1 ]; then
			printf 'rules-%s' "$CASE_NAME" >dl/rules.zip
		fi
		exit 0
		;;
esac
n="$(grep -c '^make download ' "$FAKE_CALLS" || true)"
n=$((n - 1)); [ "$n" -ge 0 ] || n=0
line="$(sed -n "$((n + 1))p" "$FAKE_PLAN")"
case "$line" in
	missing*)
		rm -f dl/rules.zip
		echo "download ok"
		exit 0
		;;
	badzip\ *)
		kind="${line#badzip }"
		if [ "$kind" = empty ]; then : >dl/rules.zip; else printf 'corrupt' >dl/rules.zip; fi
		echo "download ok"
		exit 0
		;;
	failed\ *|failedserial\ *)
		echo "ERROR: ${line#* } failed"
		exit 0
		;;
	manyfailed*)
		for j in $(seq 1 30); do
			echo "ERROR: package/p$(printf '%02d' "$j") failed"
		done
		exit 0
		;;
	error\ *)
		exit "${line#error }"
		;;
	ok*)
		printf 'rules-%s' "$CASE_NAME" >dl/rules.zip
		echo "download ok"
		exit 0
		;;
	probe*)
		printf 'probe-zip %s\n' "$(cat dl/rules.zip 2>/dev/null || true)" >>"$FAKE_CALLS"
		echo "download ok"
		exit 0
		;;
	*) echo "bad plan: $line" >&2; exit 99 ;;
esac
EOF
	cat >"$CASE/bin/sleep" <<'EOF'
#!/usr/bin/env bash
printf 'sleep %s\n' "$*" >>"$FAKE_CALLS"
EOF
	chmod +x "$CASE/bin/make" "$CASE/bin/sleep"
}

install_fake_tee() {
	cat >"$CASE/bin/tee" <<'EOF'
#!/usr/bin/env bash
cat >"$1"
exit 7
EOF
	chmod +x "$CASE/bin/tee"
}

install_fake_hash_fail() {
	cat >"$CASE/bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
	chmod +x "$CASE/bin/sha256sum"
}

run() {
	local retries="$1" out rc
	rm -f "$CASE/download.log"
	if out="$(cd "$CASE" && PATH="$CASE/bin:$PATH" DOWNLOAD_RETRIES="$retries" DOWNLOAD_JOBS=2 \
		bash "$SCRIPT" wrt 2>&1)"; then rc=0; else rc=$?; fi
	OUT="$out"
	RC="$rc"
	LOG="$(cat "$CASE/download.log" 2>/dev/null || true)"
	CALLZ="$(cat "$FAKE_CALLS" 2>/dev/null || true)"
}

# 1. 首轮全部有效：成功，不串行、不休眠，日志含第 1 轮。
reset_case first_ok
install_fake_bin
write_round ok
run 3
assert_eq first_ok_rc 0 "$RC"
assert_hasnt first_ok_no_serial 'make -j1 V=s' "$CALLZ"
assert_hasnt first_ok_no_sleep 'sleep ' "$CALLZ"
assert_has first_ok_round1 'ROUND 1 START' "$LOG"

# 2. make 退出 0 但报失败包：第二轮恢复，保留失败历史与串行正文。
reset_case failed_package
install_fake_bin
write_round failed package/foo
write_round ok
run 3
assert_eq failed_package_rc 0 "$RC"
assert_has failed_package_serial 'make -j1 V=s package/foo/download' "$CALLZ"
assert_has failed_package_serial_body 'SERIAL-DIAG-BODY -j1 V=s package/foo/download' "$LOG"
assert_has failed_package_history 'ERROR: package/foo failed' "$LOG"
assert_has failed_package_sleep 'sleep 10' "$CALLZ"
assert_has failed_package_round2 'ROUND 2 START' "$LOG"

# 3. make 非零退出后恢复。
reset_case make_error
install_fake_bin
write_round error 1
write_round ok
run 3
assert_eq make_error_rc 0 "$RC"
assert_has make_error_history '退出码 1' "$LOG"
assert_has make_error_round2 'ROUND 2 START' "$LOG"

# 4. 空 zip / 坏散列 / 缺 zip 后恢复：只删确认坏的文件，其他缓存不动。
for scenario in empty bad_sha missing; do
	reset_case "$scenario"
	install_fake_bin
	if [ "$scenario" = missing ]; then write_round missing; else write_round "badzip $scenario"; fi
	write_round ok
	printf 'keep\n' >"$CASE/wrt/dl/keep.txt"
	run 3
	assert_eq "${scenario}_rc" 0 "$RC"
	assert_eq "${scenario}_rules_restored" "rules-$scenario" "$(cat "$CASE/wrt/dl/rules.zip")"
	assert_eq "${scenario}_other_kept" keep "$(cat "$CASE/wrt/dl/keep.txt")"
	if [ "$scenario" != missing ]; then
		assert_has "${scenario}_delete_log" '删除校验失败的 dl/rules.zip 后重试' "$LOG"
	fi
done

# 5. 文件合法但清单缺失/非法：最终失败，且不删除 rules.zip。
for manifest in missing invalid; do
	reset_case "manifest_$manifest"
	install_fake_bin
	if [ "$manifest" = missing ]; then
		rm -f "$CASE/wrt/tmp/.v2ray-geodata"
	else
		printf 'not-a-tag not-a-sha\n' >"$CASE/wrt/tmp/.v2ray-geodata"
	fi
	write_round ok
	run 2
	assert_eq "manifest_${manifest}_rc" 1 "$RC"
	assert_eq "manifest_${manifest}_rules_kept" "rules-manifest_$manifest" "$(cat "$CASE/wrt/dl/rules.zip")"
	assert_has "manifest_${manifest}_error" '无首条合法的 tag/sha256' "$LOG"
done

# 6. 持续失败达到次数：非零退出，末轮仍有串行诊断，但不清理、不休眠。
reset_case exhausted
install_fake_bin
write_round failed package/bar
write_round failed package/bar
write_round failed package/bar
run 3
assert_eq exhausted_rc 1 "$RC"
assert_eq exhausted_sleep_count 2 "$(grep -c '^sleep ' <<<"$CALLZ" || true)"
assert_eq exhausted_serial_count 3 "$(grep -c '^make -j1 V=s' <<<"$CALLZ" || true)"
assert_eq exhausted_serial_body_count 3 "$(grep -c 'SERIAL-DIAG-BODY' "$CASE/download.log" || true)"
assert_has exhausted_round1 'ERROR: package/bar failed' "$LOG"
assert_has exhausted_round3 'ROUND 3 START' "$LOG"
assert_has exhausted_final_error '连续 3 次未通过' "$OUT"

# 7. 旧失败与串行诊断不污染新轮；上传日志保留串行正文。
reset_case no_pollution
install_fake_bin
export SERIAL_GHOST=1
write_round failed package/old
write_round ok
run 2
assert_eq no_pollution_rc 0 "$RC"
assert_has no_pollution_history 'ERROR: package/old failed' "$LOG"
assert_has no_pollution_serial_body 'ERROR: package/ghost failed' "$LOG"
assert_has no_pollution_round2 'ROUND 2 START' "$LOG"
assert_hasnt no_pollution_round2_failed 'download 第 2 次失败包' "$LOG"

# 8. 三字段行（看似合法 SHA）不被采用；首条合法行在后面时仍被采用。
reset_case three_field
install_fake_bin
SHA2="$(printf 'rules-%s-two' "$CASE_NAME" | hash256)"
printf '%s %s extra\n202612072205 %s\n' "$SHA" "$SHA2" "$SHA2" >"$CASE/wrt/tmp/.v2ray-geodata"
printf 'rules-%s-two' "$CASE_NAME" >"$CASE/wrt/dl/rules.zip"
write_round probe
run 3
assert_eq three_field_rc 0 "$RC"
assert_eq three_field_uses_second_valid_line "probe-zip rules-$CASE_NAME-two" "$(grep '^probe-zip ' "$FAKE_CALLS" | tail -n 1)"
assert_hasnt three_field_no_manifest_error '无首条合法的 tag/sha256' "$LOG"

# 9. make 成功且 zip 有效，但 tee 失败：不能误放行。
reset_case tee_fail
install_fake_bin
install_fake_tee
export FAKE_TEE_FAIL=1
write_round ok
run 1
assert_eq tee_fail_rc 1 "$RC"
assert_has tee_fail_error 'tee 写日志退出码 7' "$LOG"
assert_eq tee_fail_rules_kept "rules-$CASE_NAME" "$(cat "$CASE/wrt/dl/rules.zip")"
assert_hasnt tee_fail_no_delete '删除校验失败的 dl/rules.zip 后重试' "$LOG"

# 10. 串行已修复坏 zip 时不能按过期结果删除；下一轮启动前文件仍有效。
reset_case serial_fix
install_fake_bin
export SERIAL_FIX=1 SERIAL_GHOST=1
write_round failedserial package/foo
write_round probe
printf 'keep\n' >"$CASE/wrt/dl/keep.txt"
run 3
assert_eq serial_fix_rc 0 "$RC"
assert_hasnt serial_fix_no_delete '删除校验失败的 dl/rules.zip 后重试' "$LOG"
assert_eq serial_fix_next_round_file "probe-zip rules-$CASE_NAME" "$(grep '^probe-zip ' "$FAKE_CALLS" | tail -n 1)"
assert_eq serial_fix_other_kept keep "$(cat "$CASE/wrt/dl/keep.txt")"
assert_hasnt serial_fix_no_round2_failed 'download 第 2 次失败包' "$LOG"

# 11. 末轮发现坏 zip：不清理、不休眠。
reset_case final_no_cleanup
install_fake_bin
write_round badzip corrupt
run 1
assert_eq final_no_cleanup_rc 1 "$RC"
assert_eq final_no_cleanup_rules_kept corrupt "$(cat "$CASE/wrt/dl/rules.zip")"
assert_eq final_no_cleanup_sleep_count 0 "$(grep -c '^sleep ' <<<"$CALLZ" || true)"
assert_hasnt final_no_cleanup_no_delete '删除校验失败的 dl/rules.zip 后重试' "$LOG"

# 12. 哈希工具/读取失败不是“哈希不匹配”，不能当损坏删文件。
reset_case hash_fail
install_fake_bin
install_fake_hash_fail
export FAKE_HASH_FAIL=1
write_round ok
run 1
assert_eq hash_fail_rc 1 "$RC"
assert_eq hash_fail_rules_kept "rules-$CASE_NAME" "$(cat "$CASE/wrt/dl/rules.zip")"
assert_has hash_fail_error '哈希工具缺失或读取失败' "$LOG"
assert_hasnt hash_fail_no_delete '删除校验失败的 dl/rules.zip 后重试' "$LOG"

# 13. 大量失败包仍按 20 个上限输出，pipefail 下不 SIGPIPE 误退出。
reset_case many_failed
install_fake_bin
write_round manyfailed
write_round probe
run 2
assert_eq many_failed_rc 0 "$RC"
assert_eq many_failed_cap 20 "$(grep -Ec '^::error::download 第 1 次失败包: package/p[0-9][0-9]$' "$CASE/download.log" || true)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
