#!/bin/bash
# SPDX-License-Identifier: MIT
# 针对 download-packages.sh 纯逻辑部分的测试：日志解析、被 source 时不执行主流程。

set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$TESTS_DIR")"
SCRIPT="$ROOT/.github/scripts/download-packages.sh"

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

# 用假的 make 证明「被 source 时不会真的执行 make download」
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

echo "== 日志解析：包级 ERROR 但退出码为 0 =="
cat >"$tmp/dl1.log" <<'EOF'
make[1] world
make[2] -C package/v2ray-geodata download
ERROR: package/v2ray-geodata failed to build.
make package/download: build failed.
EOF
check_eq "解析出失败包" "package/v2ray-geodata" "$(failed_packages "$tmp/dl1.log")"

echo "== 日志解析：多个失败包去重排序 =="
cat >"$tmp/dl2.log" <<'EOF'
ERROR: package/feeds/luci/luci-app-x failed to build.
ERROR: package/feeds/packages/openssh failed to build.
ERROR: package/feeds/packages/openssh failed to build.
nothing else
EOF
check_eq "去重后两个包" "package/feeds/luci/luci-app-x package/feeds/packages/openssh" \
	"$(failed_packages "$tmp/dl2.log" | tr '\n' ' ' | sed 's/ $//')"

echo "== 日志解析：干净日志返回空 =="
printf 'make[1] world\nall fine\n' >"$tmp/dl3.log"
check_eq "无失败包" "" "$(failed_packages "$tmp/dl3.log")"

echo "== 日志解析：文件不存在不报错 =="
check_eq "缺失日志返回空" "" "$(failed_packages "$tmp/nope.log")"
check_eq "空参数返回空" "" "$(failed_packages)"

echo "== 被 source 时不执行主流程（不会调用 make） =="
made=0
[ -f "$FAKE_MAKE_MARKER" ] && made="$(wc -l <"$FAKE_MAKE_MARKER" | tr -d ' ')"
check_eq "没有 make 调用" "0" "$made"
[ ! -f "$tmp/download.log" ] && ok "没有生成 download.log" || bad "source 时产生了 download.log"

echo
echo "download-packages.test.sh: $((checks - fails))/$checks 通过"
[ "$fails" -eq 0 ] || exit 1
