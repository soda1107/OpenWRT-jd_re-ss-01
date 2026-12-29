#!/bin/bash
# SPDX-License-Identifier: MIT
# 精简版初始化环境，替代 immortalwrt 的 init_build_environment.sh。
# 与上游保持相同的编译依赖，但：
#   1. 不执行 apt full-upgrade（避免升级 runner 内核/基础包）；
#   2. 所有 apt install 加 --no-install-recommends（避免 asciidoc 等把 texlive 整套拉进来）；
#   3. 给 apt 增加超时/重试，避免单次下载卡死拖掉整个 job。

set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none

GCC_VERSION="13"
LLVM_VERSION="23"
GO_VERSION="1.27"

# 把 apt 包缓存放到 workspace，动作结束后可由 actions/cache/save 复用
APT_CACHE_ROOT="${GITHUB_WORKSPACE:-$(pwd)}/.apt-cache"
mkdir -p "$APT_CACHE_ROOT/archives/partial"

APT_OPTS=(
	-o Acquire::Retries=5
	-o Acquire::http::Timeout=30
	-o Acquire::https::Timeout=30
	-o Dpkg::Use-Pty=0
	-o Dpkg::Options::=--force-confdef
	-o Dpkg::Options::=--force-confold
	-o "Dir::Cache::archives=$APT_CACHE_ROOT/archives/"
)

apt_update() {
	apt-get "${APT_OPTS[@]}" update -y
}

apt_install() {
	apt-get "${APT_OPTS[@]}" install -y --no-install-recommends "$@"
}

fetch() {
	local url="$1" out="$2"
	curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 15 --max-time 120 "$url" -o "$out"
}

check_system() {
	VERSION_CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
	if [ "$VERSION_CODENAME" != "noble" ]; then
		echo "::error::init 脚本只支持 Ubuntu 24.04 (noble)，当前为 $VERSION_CODENAME"
		exit 1
	fi
	if [ "$(uname -m)" != "x86_64" ]; then
		echo "::error::init 脚本只支持 x86_64"
		exit 1
	fi
	if [ "$(id -u)" -ne 0 ]; then
		echo "::error::init 脚本需要 root 运行"
		exit 1
	fi
}

# 2026-12-24 日志显示 azure.archive.ubuntu.com 仅 56 kB/s，697 MB 下了 3.5h；
# 这里实测几个官方/公共镜像，优先选最快的 Ubuntu 源。
UBUNTU_MIRROR=""
UBUNTU_MIRROR_SPEED="0"

select_ubuntu_mirror() {
	local candidates=(
		"http://azure.archive.ubuntu.com/ubuntu/"
		"http://archive.ubuntu.com/ubuntu/"
		"https://mirrors.edge.kernel.org/ubuntu/"
		"https://mirror.math.princeton.edu/pub/ubuntu/"
		"https://mirrors.mit.edu/ubuntu/"
		"https://mirrors.ocf.berkeley.edu/ubuntu/"
	)
	local url speed best="" best_speed=0
	if command -v curl >/dev/null 2>&1; then
		for url in "${candidates[@]}"; do
			speed="$(curl -4 -fsSL --connect-timeout 4 --max-time 8 -o /dev/null \
				-w '%{speed_download}' "${url}dists/noble/InRelease" 2>/dev/null || true)"
			speed="${speed:-0}"
			echo "Ubuntu mirror test: ${url} -> ${speed} B/s"
			if awk -v s="$speed" -v b="$best_speed" 'BEGIN { exit !(s > b) }'; then
				best="$url"
				best_speed="$speed"
			fi
		done
	fi
	if [ -z "$best" ]; then
		best="http://azure.archive.ubuntu.com/ubuntu/"
		best_speed=0
	fi
	UBUNTU_MIRROR="$best"
	UBUNTU_MIRROR_SPEED="$best_speed"
	echo "Selected Ubuntu mirror: ${UBUNTU_MIRROR} (${UBUNTU_MIRROR_SPEED} B/s)"
}

configure_ubuntu_mirror() {
	local file
	# runner 的 ubuntu.sources 使用 mirror+file:/etc/apt/apt-mirrors.txt
	printf '%s\n' "$UBUNTU_MIRROR" >/etc/apt/apt-mirrors.txt
	for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
		[ -f "$file" ] || continue
		if grep -q 'azure\.archive\.ubuntu\.com' "$file"; then
			sed -i -E "s|https?://azure\.archive\.ubuntu\.com/ubuntu/*|${UBUNTU_MIRROR}|g" "$file"
		fi
		if grep -q 'security\.ubuntu\.com' "$file"; then
			sed -i -E "s|https?://security\.ubuntu\.com/ubuntu/*|${UBUNTU_MIRROR}|g" "$file"
		fi
	done
}

configure_apt_sources() {
	mkdir -p /etc/apt/keyrings /etc/apt/sources.list.d /etc/apt/trusted.gpg.d

	# 写入新增源前需要 curl；runner 镜像通常已带，缺失时先用默认源安装
	if ! command -v curl >/dev/null 2>&1; then
		apt_update
		apt_install curl ca-certificates
	fi

	# LLVM 23（Ubuntu 24.04 默认源没有）
	fetch "https://apt.llvm.org/llvm-snapshot.gpg.key" /etc/apt/trusted.gpg.d/llvm-toolchain.asc
	cat <<EOF >/etc/apt/sources.list.d/llvm-toolchain.list
deb https://apt.llvm.org/noble/ llvm-toolchain-noble-${LLVM_VERSION} main
EOF

	# Go 1.27（Ubuntu 24.04 默认源只有 Go 1.22）
	fetch "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x876b22ba887ca91614b5323fc631127f87fa12d1" \
		/etc/apt/trusted.gpg.d/longsleep-ubuntu-golang-backports-noble.asc
	cat <<'EOF' >/etc/apt/sources.list.d/longsleep-ubuntu-golang-backports-noble.list
deb https://ppa.launchpadcontent.net/longsleep/golang-backports/ubuntu noble main
EOF

	# 构建 LuCI 需要较新的 nodejs 和 yarn
	fetch "https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key" \
		/etc/apt/trusted.gpg.d/nodesource.asc
	cat <<'EOF' >/etc/apt/sources.list.d/nodesource.list
deb https://deb.nodesource.com/node_26.x nodistro main
EOF

	fetch "https://dl.yarnpkg.com/debian/pubkey.gpg" /etc/apt/trusted.gpg.d/yarn.asc
	cat <<'EOF' >/etc/apt/sources.list.d/yarn.list
deb https://dl.yarnpkg.com/debian/ stable main
EOF

	apt_update
}

install_dependencies() {
	apt_install \
		bc apt-transport-https gnupg2 ca-certificates ack antlr3 asciidoc \
		autoconf automake autopoint binutils bison \
		build-essential bzip2 ccache cmake cpio curl device-tree-compiler ecj fakeroot \
		fastjar flex gawk gettext genisoimage gnutls-dev gperf haveged help2man intltool \
		irqbalance jq lib32gcc-s1 libc6-dev-i386 libelf-dev libglib2.0-dev libgmp3-dev \
		libltdl-dev libmpc-dev libmpfr-dev libncurses-dev libreadline-dev libssl-dev \
		libtool libyaml-dev libz-dev lrzsz msmtp nano ninja-build p7zip p7zip-full patch \
		pkgconf libpython3-dev python3 python3-pip python3-cryptography python3-docutils \
		python3-ply python3-pyelftools python3-requests qemu-utils quilt re2c rsync scons \
		sharutils squashfs-tools subversion swig texinfo uglifyjs unzip vim wget xmlto \
		zlib1g-dev zstd xxd libfuse-dev sparse qemu-user-static

	apt_install \
		"gcc-${GCC_VERSION}" "g++-${GCC_VERSION}" \
		"gcc-${GCC_VERSION}-multilib" "g++-${GCC_VERSION}-multilib"
	for i in "gcc-${GCC_VERSION}" "g++-${GCC_VERSION}" \
		"gcc-ar-${GCC_VERSION}" "gcc-nm-${GCC_VERSION}" "gcc-ranlib-${GCC_VERSION}"; do
		ln -sf "$i" "/usr/bin/${i%-$GCC_VERSION}"
	done
	ln -sf /usr/bin/g++ /usr/bin/c++
	if [ ! -e /usr/include/asm ]; then
		ln -sf "/usr/include/$(gcc -dumpmachine)/asm" /usr/include/asm
	fi

	apt_install \
		"clang-${LLVM_VERSION}" "libclang-${LLVM_VERSION}-dev" \
		"lld-${LLVM_VERSION}" "liblld-${LLVM_VERSION}-dev" \
		"llvm-${LLVM_VERSION}"
	for i in "/usr/lib/llvm-${LLVM_VERSION}/bin"/*; do
		ln -sf "$i" "/usr/bin/${i##*/}"
	done
	ln -sfn "/usr/lib/llvm-${LLVM_VERSION}" /usr/lib/llvm

	apt_install nodejs yarn "golang-${GO_VERSION}-go"
	rm -f /usr/bin/go /usr/bin/gofmt
	ln -sf "/usr/lib/go-${GO_VERSION}/bin/go" /usr/bin/go
	ln -sf "/usr/lib/go-${GO_VERSION}/bin/gofmt" /usr/bin/gofmt

	if ! command -v gh >/dev/null 2>&1; then
		apt_install gh
	fi
}

install_tools() {
	local tmpdir upx_rev
	tmpdir="$(mktemp -d)"
	# shellcheck disable=SC2064
	trap "rm -rf '$tmpdir'" EXIT

	# upx
	upx_rev="5.3.0"
	fetch "https://github.com/upx/upx/releases/download/v${upx_rev}/upx-${upx_rev}-amd64_linux.tar.xz" \
		"$tmpdir/upx.tar.xz"
	tar -Jxf "$tmpdir/upx.tar.xz" -C "$tmpdir"
	install -m 0755 "$tmpdir/upx-${upx_rev}-amd64_linux/upx" /usr/bin/upx-ucl
	ln -sf /usr/bin/upx-ucl /usr/bin/upx

	# padjffs2
	fetch "https://raw.githubusercontent.com/openwrt/openwrt/main/tools/padjffs2/src/padjffs2.c" \
		"$tmpdir/padjffs2.c"
	gcc -Wall -Werror -o "$tmpdir/padjffs2" "$tmpdir/padjffs2.c"
	strip "$tmpdir/padjffs2"
	install -m 0755 "$tmpdir/padjffs2" /usr/bin/padjffs2

	# po2lmo
	git clone --depth=1 --filter=blob:none --no-checkout \
		https://github.com/openwrt/luci.git "$tmpdir/po2lmo"
	git -C "$tmpdir/po2lmo" config core.sparseCheckout true
	printf '%s\n' modules/luci-base/src >"$tmpdir/po2lmo/.git/info/sparse-checkout"
	git -C "$tmpdir/po2lmo" checkout
	make -C "$tmpdir/po2lmo/modules/luci-base/src" po2lmo
	strip "$tmpdir/po2lmo/modules/luci-base/src/po2lmo"
	install -m 0755 "$tmpdir/po2lmo/modules/luci-base/src/po2lmo" /usr/bin/po2lmo

	rm -rf "$tmpdir"
	trap - EXIT
}

check_system
select_ubuntu_mirror
configure_ubuntu_mirror
configure_apt_sources
install_dependencies
install_tools
systemctl daemon-reload 2>/dev/null || true
echo "[SUCCESS] Optimized build environment installed."
