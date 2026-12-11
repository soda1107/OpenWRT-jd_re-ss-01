#!/bin/bash
# SPDX-License-Identifier: MIT
# 针对 compile-firmware.sh 纯逻辑部分的测试：失败包解析、耗时计算、被 source 时不执行主流程。

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$TESTS_DIR")"
SCRIPT="$ROOT/.github/scripts/compile-firmware.sh"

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

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/bin"
cat >"$tmp/bin/make" <<'EOF'
#!/bin/bash
echo "make invoked: $*" >>"${FAKE_MAKE_MARKER:?}"
EOF
chmod +x "$tmp/bin/make"
export FAKE_MAKE_MARKER="$tmp/make-calls.log"

# shellcheck source=/dev/null
source "$SCRIPT"
set +e

echo "== 失败包解析（真实 CI 日志形态） =="
cat >"$tmp/b1.log" <<'EOF'
make[3] -C feeds/packages/net/openssh compile
sed: -e expression #1, char 107: unterminated `s' command
ERROR: package/feeds/packages/openssh failed to build.
make[2]: *** [Makefile:46: package/feeds/packages/openssh/compile] Error 2
ERROR: package/v2ray-geodata failed to build.
EOF
check_eq "解析出两个失败包" "package/feeds/packages/openssh package/v2ray-geodata" \
	"$(failed_packages "$tmp/b1.log" | tr '\n' ' ' | sed 's/ $//')"

echo "== 只有 make 层失败、没有包级 ERROR 时返回空 =="
printf 'make[2]: *** [Makefile:12: world] Error 2\n' >"$tmp/b2.log"
check_eq "无包级失败" "" "$(failed_packages "$tmp/b2.log")"

echo "== 耗时计算：WRT_START 为 10 秒前 =="
WRT_START=$(($(date +%s) - 10))
export WRT_START
elapsed="$(elapsed_seconds)"
[ "$elapsed" -ge 9 ] && [ "$elapsed" -le 12 ] && ok "elapsed_seconds≈10（$elapsed）" ||
	bad "elapsed_seconds 异常：$elapsed"

echo "== WRT_START 未设置时退化为 0，不报错 =="
unset WRT_START
elapsed="$(elapsed_seconds)"
[ "$elapsed" -ge 0 ] && [ "$elapsed" -le 2 ] && ok "无 WRT_START 时 elapsed≈0（$elapsed）" ||
	bad "无 WRT_START 时 elapsed 异常：$elapsed"

echo "== 被 source 时不执行主流程（不会调用 make） =="
made=0
[ -f "$FAKE_MAKE_MARKER" ] && made="$(wc -l <"$FAKE_MAKE_MARKER" | tr -d ' ')"
check_eq "没有 make 调用" "0" "$made"

echo
echo "compile-firmware.test.sh: $((checks - fails))/$checks 通过"
[ "$fails" -eq 0 ] || exit 1
