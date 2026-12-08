#!/bin/bash
# SPDX-License-Identifier: MIT
# 用法：FetchPrebuiltCores.sh <daeuniverse 源码目录>；抓不到就回退源码编译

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

# 从 ipk 解出 ./usr/bin/<bin>，校验是 aarch64
extract_bin() {
	local ipk="$1" bin="$2" out="$3" tmp
	tmp="$(mktemp -d)"
	tar -xzf "$ipk" -C "$tmp" ./data.tar.gz 2>/dev/null || { rm -rf "$tmp"; return 1; }
	tar -xzf "$tmp/data.tar.gz" -C "$tmp" "./usr/bin/$bin" 2>/dev/null || { rm -rf "$tmp"; return 1; }
	[ -s "$tmp/usr/bin/$bin" ] || { rm -rf "$tmp"; return 1; }
	# e_machine = 0xb7 (EM_AARCH64)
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

# 取 aarch64_generic ipk 地址（expanded_assets 免 token）
asset_url() {
	local tag="$1" prefix="$2"
	curl "${CURL_OPTS[@]}" "https://github.com/$REPO/releases/expanded_assets/$tag" 2>/dev/null |
		grep -oE "releases/download/[^\"/]+/${prefix}_[^\"]*\.ipk" |
		grep -- "_$ARCH_LABEL-" | head -n 1 | sed "s|^|https://github.com/$REPO/|"
}

HONK_FULL="$(sed -n 's/^HONK_SRC_VERSION:=//p' "$REPO_DIR/honk/Makefile" | head -n 1 | tr -d '\r[:space:]')"
DAE_FULL="$(sed -n 's/^DAE_SRC_VERSION:=//p' "$REPO_DIR/dae/Makefile" | head -n 1 | tr -d '\r[:space:]')"
HONK_VER="$(pkg_version "$REPO_DIR/honk/Makefile")"
DAE_VER="$(pkg_version "$REPO_DIR/dae/Makefile")"
LUCI_VER="$(pkg_version "$REPO_DIR/luci-app-daeuniverse/Makefile")"
LUCI_REL="$(sed -n 's/^PKG_RELEASE:=//p' "$REPO_DIR/luci-app-daeuniverse/Makefile" | head -n 1 | tr -d '\r[:space:]')"

if [ -z "$HONK_VER" ] || [ -z "$DAE_VER" ] || [ -z "$LUCI_VER" ]; then
	echo "::error::无法从 $REPO_DIR 读取版本号，跳过预编译"
	exit 1
fi

HONK_HASH="${HONK_VER##*\~}"
HONK_REV="${HONK_FULL:0:12}"
DAE_HASH="${DAE_VER##*\~}"
WANT_TAG="daeuniverse_${LUCI_VER}-r${LUCI_REL}_honk_${HONK_VER//\~/_}_dae_${DAE_VER//\~/_}"

echo "预编译目标：luci $LUCI_VER-r$LUCI_REL / honk $HONK_VER / dae $DAE_VER"

# 精确 tag 优先，再按短 hash 兜底
TAGS=("$WANT_TAG")
while read -r t; do
	[ -n "$t" ] && [ "$t" != "$WANT_TAG" ] && TAGS+=("$t")
done < <(curl "${CURL_OPTS[@]}" "https://github.com/$REPO/releases" 2>/dev/null |
	grep -oE "releases/tag/daeuniverse_[^\"]*" | sed 's|releases/tag/||' | sort -u |
	grep "$HONK_HASH" | grep "$DAE_HASH")

# qemu 跑 --version 验证
qemu_check() {
	local path="$1" want="$2" qemu="" out rc
	for c in qemu-aarch64-static qemu-aarch64; do
		command -v "$c" >/dev/null 2>&1 && { qemu="$c"; break; }
	done
	if [ -z "$qemu" ]; then
		echo "::notice::没有 qemu-aarch64-static，跳过动态校验"
		return 0
	fi
	out="$("$qemu" "$path" --version 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ]; then
		echo "::warning::qemu 运行失败 rc=$rc：$(printf '%s' "$out" | head -3)"
		return 1
	fi
	if ! printf '%s' "$out" | grep -qi "$want"; then
		echo "::warning::版本输出不含 $want：$(printf '%s' "$out" | head -1)"
		return 1
	fi
	echo "动态校验通过：$(printf '%s' "$out" | head -1)"
	return 0
}

# 先落盘再 grep -q，避免 SIGPIPE
verify_honk() {
	local p="$1" strs rc=0
	strs="$(mktemp)"
	strings -a "$p" >"$strs" 2>/dev/null || true
	grep -q 'aarch64-unknown-linux-musl' "$strs" || { echo "::warning::honk 目标三元组不是 aarch64 musl"; rc=1; }
	grep -q 'x86_64-unknown-linux-musl' "$strs" && { echo "::warning::honk 里出现 x86_64 三元组"; rc=1; }
	[ -n "$HONK_REV" ] && ! grep -q "$HONK_REV" "$strs" && { echo "::warning::honk 不含 commit $HONK_REV"; rc=1; }
	rm -f "$strs"
	[ "$rc" -eq 0 ] || return 1
	qemu_check "$p" "$HONK_HASH"
}

verify_dae() {
	local p="$1" strs rc=0
	strs="$(mktemp)"
	strings -a "$p" >"$strs" 2>/dev/null || true
	grep -q "$DAE_HASH" "$strs" || { echo "::warning::dae 不含 commit $DAE_HASH"; rc=1; }
	rm -f "$strs"
	[ "$rc" -eq 0 ] || return 1
	if command -v go >/dev/null 2>&1; then
		go version -m "$p" 2>/dev/null | grep -q 'GOARCH=arm64' || { echo "::warning::dae 的 GOARCH 不是 arm64"; return 1; }
	fi
	qemu_check "$p" "$DAE_HASH"
}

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
		if ! "verify_$name" "$out"; then
			rm -f "$out"
			echo "::warning::$name 校验未通过（$tag），回退源码编译"
			continue
		fi
		local sha
		sha="$(sha256_of "$out")"
		echo "$name OK：$(du -h "$out" | cut -f1) sha256=$sha"
		[ -n "${LOCK_FILE:-}" ] && echo "$name-prebuilt $url $sha" >>"$LOCK_FILE"
		return 0
	done
	echo "::warning::$name 没有可用的 $ARCH_LABEL 预编译包"
	return 1
}

mkfield() {
	sed -n "s/^[[:space:]]*$1:=//p" "$2" | head -n 1 | tr -d '\r[:space:]'
}

write_stamp() {
	local core="$1" out="$2" url rev target meta
	case "$core" in
	honk)
		url="$(mkfield HONK_SRC_URL "$REPO_DIR/honk/Makefile")"
		rev="$(mkfield HONK_SRC_VERSION "$REPO_DIR/honk/Makefile")"
		target="aarch64-unknown-linux-musl"
		[ -f "$REPO_DIR/honk/build_honk_core.sh" ] && [ -f "$REPO_DIR/honk/honk_toolchain.sh" ] || return 1
		meta="$(printf '%s\n' "format=2" "core=honk" "source_url=$url" "revision=$rev" \
			"target=$target" "recipe=$(sha256_of "$REPO_DIR/honk/build_honk_core.sh")" \
			"toolchain_recipe=$(sha256_of "$REPO_DIR/honk/honk_toolchain.sh")" \
			"RUSTFLAGS=${RUSTFLAGS:-}" "CARGO_ENCODED_RUSTFLAGS=${CARGO_ENCODED_RUSTFLAGS:-}")"
		;;
	dae)
		url="$(mkfield DAE_SRC_URL "$REPO_DIR/dae/Makefile")"
		rev="$(mkfield DAE_SRC_VERSION "$REPO_DIR/dae/Makefile")"
		target="aarch64-linux"
		[ -f "$REPO_DIR/dae/build_dae_core.sh" ] || return 1
		meta="$(printf '%s\n' "format=2" "core=dae" "source_url=$url" "revision=$rev" \
			"target=$target" "recipe=$(sha256_of "$REPO_DIR/dae/build_dae_core.sh")" \
			"GOFLAGS=${GOFLAGS:-}" "GOAMD64=${GOAMD64:-v1}")"
		;;
	*) return 1 ;;
	esac
	[ -n "$url" ] && [ -n "$rev" ] || return 1
	printf '%s\nsha256=%s\n' "$meta" "$(sha256_of "$out")" >"$out.stamp" || return 1
	echo "$core stamp 已写入：$(basename "$out").stamp"
}

ok=0
if fetch_one honk honk-core "$REPO_DIR/honk/files/honk-core.bin"; then
	write_stamp honk "$REPO_DIR/honk/files/honk-core.bin" ||
		echo "::warning::honk stamp 写入失败，构建时会回退源码编译"
	ok=$((ok + 1))
fi
if fetch_one dae dae "$REPO_DIR/dae/files/dae.bin"; then
	write_stamp dae "$REPO_DIR/dae/files/dae.bin" ||
		echo "::warning::dae stamp 写入失败，构建时会回退源码编译"
	ok=$((ok + 1))
fi

if [ "$ok" -eq 0 ]; then
	echo "::warning::两个核心都没有可用预编译包，全部回退源码编译"
	exit 1
fi

echo "预编译核心就绪：$ok/2"
