#!/bin/bash
# SPDX-License-Identifier: MIT
# 拉取上游预编译的 dae / honk-core；成功则放进 files/*.bin，失败则由包自身回退源码编译
# 用法：FetchPrebuiltCores.sh <daeuniverse 源码目录>

set -uo pipefail

REPO_DIR="${1:-.}"
REPO="QiuSimons/luci-app-daeuniverse"
ARCH_LABEL="aarch64_generic"
CURL_OPTS=(-fsSL --retry 3 --retry-delay 5 --connect-timeout 15 --max-time 300)

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

pkg_version() {
	sed -n 's/^PKG_VERSION:=//p' "$1" | head -n 1 | tr -d '\r[:space:]'
}

# 从 ipk 里取出 ./usr/bin/<bin>，校验是 aarch64 静态 ELF
extract_bin() {
	local ipk="$1" bin="$2" out="$3" tmp
	tmp="$(mktemp -d)"
	tar -xzf "$ipk" -C "$tmp" ./data.tar.gz 2>/dev/null || { rm -rf "$tmp"; return 1; }
	tar -xzf "$tmp/data.tar.gz" -C "$tmp" "./usr/bin/$bin" 2>/dev/null || { rm -rf "$tmp"; return 1; }
	[ -s "$tmp/usr/bin/$bin" ] || { rm -rf "$tmp"; return 1; }
	# e_machine(offset 18, LE) = 0xb7 即 EM_AARCH64
	[ "$(od -An -tx1 -j 18 -N 2 "$tmp/usr/bin/$bin" | tr -d ' \n')" = "b700" ] || {
		rm -rf "$tmp"
		return 1
	}
	mkdir -p "$(dirname "$out")"
	cp -f "$tmp/usr/bin/$bin" "$out"
	chmod 0755 "$out"
	rm -rf "$tmp"
	return 0
}

# 取某个 tag 下匹配 <前缀> 的 aarch64_generic ipk 下载地址（走 expanded_assets，无需 token）
asset_url() {
	local tag="$1" prefix="$2"
	curl "${CURL_OPTS[@]}" "https://github.com/$REPO/releases/expanded_assets/$tag" 2>/dev/null |
		grep -oE "releases/download/[^\"/]+/${prefix}_[^\"]*\.ipk" |
		grep -- "_$ARCH_LABEL-" | head -n 1 | sed "s|^|https://github.com/$REPO/|"
}

HONK_VER="$(pkg_version "$REPO_DIR/honk/Makefile")"
DAE_VER="$(pkg_version "$REPO_DIR/dae/Makefile")"
LUCI_VER="$(pkg_version "$REPO_DIR/luci-app-daeuniverse/Makefile")"
LUCI_REL="$(sed -n 's/^PKG_RELEASE:=//p' "$REPO_DIR/luci-app-daeuniverse/Makefile" | head -n 1 | tr -d '\r[:space:]')"

if [ -z "$HONK_VER" ] || [ -z "$DAE_VER" ] || [ -z "$LUCI_VER" ]; then
	echo "::error::无法从 $REPO_DIR 读取版本号，跳过预编译"
	exit 1
fi

HONK_HASH="${HONK_VER##*\~}"
DAE_HASH="${DAE_VER##*\~}"
WANT_TAG="daeuniverse_${LUCI_VER}-r${LUCI_REL}_honk_${HONK_VER//\~/_}_dae_${DAE_VER//\~/_}"

echo "预编译目标：luci $LUCI_VER-r$LUCI_REL / honk $HONK_VER / dae $DAE_VER"

# 候选 tag：先精确匹配，再按 honk/dae 短 hash 从 release 页面兜底
TAGS=("$WANT_TAG")
while read -r t; do
	[ -n "$t" ] && [ "$t" != "$WANT_TAG" ] && TAGS+=("$t")
done < <(curl "${CURL_OPTS[@]}" "https://github.com/$REPO/releases" 2>/dev/null |
	grep -oE "releases/tag/daeuniverse_[^\"]*" | sed 's|releases/tag/||' | sort -u |
	grep "$HONK_HASH" | grep "$DAE_HASH")

fetch_one() {
	local name="$1" bin="$2" out="$3" tag url tmp
	for tag in "${TAGS[@]}"; do
		url="$(asset_url "$tag" "$name")"
		[ -n "$url" ] || continue
		echo "$name 来源：$tag"
		tmp="$(mktemp)"
		if ! curl "${CURL_OPTS[@]}" -o "$tmp" "$url"; then
			rm -f "$tmp"
			continue
		fi
		if ! extract_bin "$tmp" "$bin" "$out"; then
			rm -f "$tmp"
			echo "::warning::$name 解包或架构校验失败（$tag）"
			continue
		fi
		rm -f "$tmp"
		local sha
		sha="$(sha256_of "$out")"
		echo "$name OK：$(du -h "$out" | cut -f1) sha256=$sha"
		[ -n "${LOCK_FILE:-}" ] && echo "$name-prebuilt $url $sha" >>"$LOCK_FILE"
		return 0
	done
	echo "::warning::$name 没有可用的 $ARCH_LABEL 预编译包"
	return 1
}

ok=0
fetch_one honk honk-core "$REPO_DIR/honk/files/honk-core.bin" && ok=$((ok + 1))
fetch_one dae dae "$REPO_DIR/dae/files/dae.bin" && ok=$((ok + 1))

if [ "$ok" -eq 0 ]; then
	echo "::warning::两个核心都没有可用预编译包，全部回退源码编译"
	exit 1
fi

echo "预编译核心就绪：$ok/2"
