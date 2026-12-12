#!/bin/bash
# SPDX-License-Identifier: MIT
# 用法：package-firmware.sh [源码树目录，默认 wrt]

set -eo pipefail

SRC_DIR="${1:-wrt}"
CONFIG="${WRT_CONFIG:?WRT_CONFIG 未设置}"
INFO="${WRT_INFO:-unknown}"
BRANCH="${WRT_BRANCH:-unknown}"
DATE="${WRT_DATE:?WRT_DATE 未设置}"
REPO="${WRT_REPO:-unknown}"
TARGET="${WRT_TARGET:-unknown}"
HASH="${WRT_HASH:-unknown}"
TEST_MODE="${WRT_TEST:-false}"

main() {
	cd "$SRC_DIR" || {
		echo "::error::找不到源码树目录：$SRC_DIR"
		return 1
	}
	mkdir -p ./upload/

	cp -f ./.config "./upload/Config-${CONFIG}-${INFO}-${BRANCH}-${DATE}.txt"

	{
		echo "repo:    $REPO"
		echo "branch:  $BRANCH"
		echo "commit:  $HASH"
		echo "config:  $CONFIG"
		echo "target:  $TARGET"
		echo "date:    $DATE"
	} >./upload/BUILD-INFO.txt

	if [ -f ../packages.lock ]; then
		cp -f ../packages.lock ./upload/packages.lock
	fi

	if [ "$TEST_MODE" = 'true' ]; then
		echo "TEST 模式：只输出配置与构建信息，不改名、不生成 sha256sums"
		return 0
	fi

	echo "WRT_KVER=$(find ./bin/targets/ -type f -name "*.manifest" -exec grep -oP '^kernel - \K[\d\.]+' {} \;)" >>"$GITHUB_ENV"
	echo "WRT_LIST=$(find ./bin/targets/ -type f -name "*.manifest" -exec grep -oP '^luci-(app|theme)[^ ]*' {} \; | tr '\n' ' ')" >>"$GITHUB_ENV"

	find ./bin/targets/ -iregex ".*\(buildinfo\|json\|sha256sums\|packages\)$" -exec rm -rf {} +

	local file ext name new_file
	while IFS= read -r file; do
		ext="$(basename "$file" | cut -d '.' -f 2-)"
		name="$(basename "$file" | cut -d '.' -f 1 | grep -io "\(${TARGET}\).*" || true)"
		[ -n "$name" ] || {
			echo "::warning::无法从 $file 解析设备名，保留原名"
			continue
		}
		new_file="${name}-${DATE}.${ext}"
		mv -f "$file" "./upload/$new_file"
	done < <(find ./bin/targets/ -type f -iname "*${TARGET}*")

	find ./bin/targets/ -type f -exec mv -f {} ./upload/ \;

	(
		cd ./upload || exit 1
		for f in *; do
			if [ "$f" = "sha256sums" ]; then continue; fi
			if [ -f "$f" ]; then sha256sum "$f"; fi
		done >sha256sums
	)
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
