#!/usr/bin/env bash
# 核心二进制供给与 init 补丁
# 用法：Cores.sh prebuilt [daeuniverse 源码目录] | Cores.sh toolchain | Cores.sh patch-init [init 文件]

set -uo pipefail

# 工具链版本固定：与 honk 仓库 .github/ci/pins.env 对齐，升级时两处一起改
BPF_LINKER_VERSION="0.11.0"
BPF_LINKER_SHA256="10f62ba9ab7e544d538370552660efcb4f1a19153d5752bbf0f6b51f3bada450"
ZIG_VERSION="0.17.1"
ZIG_SHA256="3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a"
RUST_CHANNEL="1.100.0"
EBPF_CHANNEL="nightly-2026-10-20"
CARGO_ZIGBUILD_VERSION="0.24.1"

# daeuniverse init DNS 补丁：掏空 hijack/restore_resolv_conf。
# mv 原子替换丢执行位（0755->0644），luci.mk cp -pR 原样保留会让 S96 起不来；
# 故 mv 前还原权限、mv 后复查结构与执行位。
DAEU_MARK='不接管 /tmp/resolv.conf'

# 读权限位，GNU/BSD 兼容
daeu_file_mode() {
	local f="$1" m
	[ -f "$f" ] || return 1
	if m="$(stat -c '%a' "$f" 2>/dev/null)" && [ -n "$m" ]; then
		printf '%s\n' "$m"
		return 0
	fi
	if m="$(stat -f '%Lp' "$f" 2>/dev/null)" && [ -n "$m" ]; then
		printf '%s\n' "$m"
		return 0
	fi
	return 1
}

# 函数头后塞 return 0，跳过原函数体到 }；未闭合视为失败
daeu_init_patch_stream() {
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			print
			print "    return 0  # 不接管 /tmp/resolv.conf，dnsmasq 上游归 netifd"
			skip = 1
			next
		}
		skip && /^\}[[:space:]]*$/ { skip = 0; print; next }
		skip { next }
		{ print }
		END { exit (skip ? 1 : 0) }
	' "$1"
}

# 结构校验：两个函数体都只剩一行 return 0，无残留/未闭合
daeu_init_structure_ok() {
	awk '
		/^[[:space:]]*(hijack|restore)_resolv_conf\(\)[[:space:]]*\{[[:space:]]*$/ {
			inside = 1; lines = 0; body_ok = 1; next
		}
		inside {
			if ($0 ~ /^\}[[:space:]]*$/) {
				if (lines != 1 || !body_ok) bad = 1
				else ok++
				inside = 0; next
			}
			if ($0 ~ /^[[:space:]]*$/) next
			lines++
			if ($0 !~ /^[[:space:]]*return 0([[:space:]]|$)/) body_ok = 0
		}
		END { exit ((ok == 2 && !bad && !inside) ? 0 : 1) }
	' "$1"
}

# 综合校验：结构 / 标记数 / sh 语法
daeu_init_patch_ok() {
	local init="$1" n
	[ -f "$init" ] || return 1
	daeu_init_structure_ok "$init" || return 1
	n="$(grep -c "$DAEU_MARK" "$init" 2>/dev/null || true)"
	[ "${n:-0}" -eq 2 ] || return 1
	command -v sh >/dev/null 2>&1 && { sh -n "$init" 2>/dev/null || return 1; }
	return 0
}

patch_daeu_init() {
	local init="${1:-$PWD/luci-app-daeuniverse/luci-app-daeuniverse/root/etc/init.d/daeuniverse}"
	local dir base tmp want
	if [ ! -f "$init" ]; then
		echo "::error::找不到 $init —— luci-app-daeuniverse 的 init 补丁没打上"
		return 1
	fi
	dir="$(dirname "$init")"
	base="$(basename "$init")"
	want="$(daeu_file_mode "$init")" || want=""
	# 同目录 mktemp，rename 才原子
	tmp="$(mktemp "$dir/.$base.XXXXXX")" || {
		echo "::error::init 补丁失败（临时文件建不出来：$dir）"
		return 1
	}
	daeu_init_patch_stream "$init" >"$tmp" || {
		rm -f "$tmp"
		echo "::error::init 补丁失败（awk 写入失败或函数体没闭合）"
		return 1
	}
	# 先校验临时文件再覆盖，失败时原文件一字节不动
	if ! daeu_init_patch_ok "$tmp"; then
		rm -f "$tmp"
		echo "::error::init 补丁结构不对 —— DNS 遮罩没生效，中止构建"
		return 1
	fi
	# mv 不继承权限：原文件可执行就还原原权限，否则强制 0755
	if [ -x "$init" ] && [ -n "$want" ]; then
		chmod "$want" "$tmp" || { rm -f "$tmp"; echo "::error::init 补丁失败（权限还原：$want）"; return 1; }
	else
		echo "::warning::$init 上游没有执行位（${want:-未知}），强制 0755"
		chmod 0755 "$tmp" || { rm -f "$tmp"; echo "::error::init 补丁失败（权限设置：0755）"; return 1; }
	fi
	mv -f "$tmp" "$init" || { rm -f "$tmp"; echo "::error::init 补丁失败（mv 覆盖）"; return 1; }
	[ -x "$init" ] || {
		echo "::error::$init 打补丁后不可执行（权限 $(daeu_file_mode "$init" || echo unknown)）—— 固件里 S96 会启动失败"
		return 1
	}
	echo "init 补丁已生效：$init（权限 $(daeu_file_mode "$init" || echo unknown)）"
}

case "${1:-}" in
patch-init)
	patch_daeu_init "${2:-}" || exit 1
	;;
prebuilt)

REPO_DIR="${2:-.}"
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

# ELF magic / 64 位 / 小端 / ET_EXEC|ET_DYN / EM_AARCH64
elf_ok() {
	local h
	h="$(od -An -tx1 -N 20 "$1" 2>/dev/null | tr -d ' \n')"
	[ "${#h}" -ge 40 ] || return 1
	[ "${h:0:8}" = "7f454c46" ] || return 1
	[ "${h:8:2}" = "02" ] || return 1
	[ "${h:10:2}" = "01" ] || return 1
	case "${h:32:4}" in 0200 | 0300) ;; *) return 1 ;; esac  # LE: ET_EXEC / ET_DYN
	[ "${h:36:4}" = "b700" ] || return 1
	return 0
}

# 从 ipk 解出 ./usr/bin/<bin>，校验是 aarch64 ELF
extract_bin() {
	local ipk="$1" bin="$2" out="$3" tmp
	tmp="$(mktemp -d)"
	tar -xzf "$ipk" -C "$tmp" ./data.tar.gz 2>/dev/null || { rm -rf "$tmp"; return 1; }
	tar -xzf "$tmp/data.tar.gz" -C "$tmp" "./usr/bin/$bin" 2>/dev/null || { rm -rf "$tmp"; return 1; }
	[ -s "$tmp/usr/bin/$bin" ] || { rm -rf "$tmp"; return 1; }
	elf_ok "$tmp/usr/bin/$bin" || {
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
	echo "::warning::无法从 $REPO_DIR 读取版本号，跳过预编译"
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
	# 只作参考：OpenWrt 打包会 strip 二进制，qemu 下常跑不出 --version
	out="$("$qemu" "$path" --version 2>&1)"
	rc=$?
	if [ "$rc" -ne 0 ] || ! printf '%s' "$out" | grep -qi "$want"; then
		echo "::notice::qemu 动态校验未通过 rc=$rc（仅供参考）：$(printf '%s' "$out" | head -1)"
	else
		echo "动态校验通过：$(printf '%s' "$out" | head -1)"
	fi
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

# 固定的 bpf-linker 必须跟 honk 该 revision 的 pins.env 一致（漂移只告警）
check_toolchain_pins() {
	local url rev path pins up
	url="$(mkfield HONK_SRC_URL "$REPO_DIR/honk/Makefile")"
	rev="$(mkfield HONK_SRC_VERSION "$REPO_DIR/honk/Makefile")"
	case "$url" in https://github.com/*) ;; *) return 0 ;; esac
	path="${url#https://github.com/}"
	path="${path%.git}"
	pins="$(curl "${CURL_OPTS[@]}" --max-time 30 \
		"https://raw.githubusercontent.com/$path/$rev/.github/ci/pins.env" 2>/dev/null)" || return 0
	up="$(printf '%s\n' "$pins" | sed -n 's/^\(export[[:space:]]*\)\{0,1\}BPF_LINKER_VERSION=//p' | head -n 1 | tr -d "\"'")"
	[ -n "$up" ] && [ "$up" != "$BPF_LINKER_VERSION" ] &&
		echo "::warning::honk $rev 要求 bpf-linker $up，Cores.sh 固定的是 $BPF_LINKER_VERSION"
	return 0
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

check_toolchain_pins

echo "预编译核心就绪：$ok/2"
	;;
toolchain)
	set -euo pipefail
	[ "$(id -u)" -eq 0 ] || { echo "[ERROR] 需要 root：sudo $0 toolchain" >&2; exit 1; }

CARGO_HOME="/usr/local/cargo"
RUSTUP_HOME="/usr/local/rustup"
export CARGO_HOME RUSTUP_HOME
export PATH="$CARGO_HOME/bin:$PATH"

CURL_OPTS=(-fsSL --retry 3 --retry-delay 5 --connect-timeout 15 --max-time 300)

echo "[INFO] Installing honk-core toolchain..."
apt install -y libbpf-dev cmake libclang-dev zstd file binutils

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
cd "$TMP_DIR"

curl "${CURL_OPTS[@]}" -o bpf-linker.tar.zst \
	"https://github.com/aya-rs/bpf-linker/releases/download/v${BPF_LINKER_VERSION}/bpf-linker-x86_64-unknown-linux-musl.tar.zst"
echo "$BPF_LINKER_SHA256  bpf-linker.tar.zst" | sha256sum -c -
tar --zstd -xf bpf-linker.tar.zst -C /usr/local/bin
chmod 0755 /usr/local/bin/bpf-linker

curl "${CURL_OPTS[@]}" -o zig.tar.xz \
	"https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz"
echo "$ZIG_SHA256  zig.tar.xz" | sha256sum -c -
tar -Jxf zig.tar.xz
# zig 靠可执行文件位置找 lib/，要整目录安装
ZIG_PREFIX="/opt/zig-${ZIG_VERSION}"
rm -rf "$ZIG_PREFIX"
mv "zig-x86_64-linux-${ZIG_VERSION}" "$ZIG_PREFIX"
ln -svf "$ZIG_PREFIX/zig" /usr/local/bin/zig
zig version
printf 'int main(void) { return 0; }\n' > "$TMP_DIR/zig-smoke.c"
zig cc -target aarch64-linux-musl -c "$TMP_DIR/zig-smoke.c" -o "$TMP_DIR/zig-smoke.o"
echo "[INFO] zig cc cross-compile smoke test passed"

if [ ! -x "$CARGO_HOME/bin/cargo" ]; then
	# 残留 rust 目录会让 rustup-init 拒绝安装
	rm -rf "${CARGO_HOME}" "${RUSTUP_HOME}"
	curl "${CURL_OPTS[@]}" -o rustup-init.sh "https://sh.rustup.rs"
	sh rustup-init.sh -y --profile minimal --default-toolchain none --no-modify-path
fi
rustup toolchain install "$RUST_CHANNEL" --profile minimal
rustup toolchain install "$EBPF_CHANNEL" --profile minimal --component rust-src,llvm-tools
rustup target add aarch64-unknown-linux-musl --toolchain "$RUST_CHANNEL"
rustup default "$RUST_CHANNEL" >/dev/null

for attempt in 1 2 3; do
	if cargo install --locked --version "$CARGO_ZIGBUILD_VERSION" cargo-zigbuild; then
		break
	fi
	[ "$attempt" -eq 3 ] && { echo "[ERROR] cargo install cargo-zigbuild 连续 3 次失败" >&2; exit 1; }
	echo "[WARN] cargo install 第 $attempt 次失败，10 秒后重试" >&2
	sleep 10
done

chmod -R a+rwX "$CARGO_HOME" "$RUSTUP_HOME"
ln -svf "$CARGO_HOME/bin/cargo-zigbuild" /usr/local/bin/cargo-zigbuild

[ "$(zig version 2>/dev/null)" = "$ZIG_VERSION" ] ||
	{ echo "[ERROR] zig 版本不符：$(zig version 2>&1)" >&2; exit 1; }
case "$(cargo-zigbuild --version 2>&1)" in
*"$CARGO_ZIGBUILD_VERSION"*) ;;
*) echo "[WARN] cargo-zigbuild 版本与固定值 $CARGO_ZIGBUILD_VERSION 不一致" >&2 ;;
esac

echo "[SUCCESS] honk toolchain ready (bpf-linker $BPF_LINKER_VERSION, zig $ZIG_VERSION, cargo-zigbuild $CARGO_ZIGBUILD_VERSION)."
	;;
*)
	echo "用法：$0 prebuilt [daeuniverse 源码目录] | $0 toolchain | $0 patch-init [init 文件]" >&2
	exit 2
	;;
esac
