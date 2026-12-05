#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 复用 runner 自带的 Go / LLVM，并关掉 host Python 的 PGO，省掉几轮 host 编译
# 由 WRT-CORE 的 Custom Settings 在 Settings.sh 之后、make defconfig 之前调用（cwd = 源码树根）

set -euo pipefail

GO_ROOT=$(go env GOROOT)
test -x "$GO_ROOT/bin/go"

sed -i '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d; /^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d; /^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' .config
printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\nCONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$GO_ROOT" >> .config

PYTHON_MAKEFILE=feeds/packages/lang/python/python3/Makefile
if [ -f "$PYTHON_MAKEFILE" ]; then
	sed -i '/^HOST_CONFIGURE_ARGS[[:space:]]*+=/,/^$/s/--enable-optimizations/--disable-optimizations/' "$PYTHON_MAKEFILE"
	HOST_PYTHON_ARGS=$(make --no-print-directory -s \
		-C feeds/packages/lang/python/python3 -f Makefile -f - TOPDIR="$PWD" ci-host-python-args <<'MAKE'
.PHONY: ci-host-python-args
ci-host-python-args:
	@printf '%s\n' '$(HOST_CONFIGURE_ARGS)'
MAKE
	)
	case " $HOST_PYTHON_ARGS " in
	*" --enable-optimizations "*)
		echo "failed to disable host Python PGO" >&2
		exit 1
		;;
	*" --disable-optimizations "*) ;;
	*) echo "::warning::host Python 没有 optimization 开关，跳过 PGO 处理" ;;
	esac
fi

LLVM_ROOT=$(llvm-config --prefix)
for tool in clang llc opt llvm-dis llvm-strip; do
	test -x "$LLVM_ROOT/bin/$tool"
done

# 冒烟验证：runner 的 LLVM 必须能产出 bpfel 目标
SMOKE="${RUNNER_TEMP:-/tmp}/wrt-bpf-smoke"
mkdir -p "$SMOKE"
printf 'int wrt_bpf_smoke(void) { return 0; }\n' > "$SMOKE/smoke.c"
"$LLVM_ROOT/bin/clang" --target=bpfel -O2 -emit-llvm -c "$SMOKE/smoke.c" -o "$SMOKE/smoke.bc"
"$LLVM_ROOT/bin/opt" -O2 -mtriple=bpfel < "$SMOKE/smoke.bc" > "$SMOKE/smoke.opt"
"$LLVM_ROOT/bin/llvm-dis" < "$SMOKE/smoke.opt" > "$SMOKE/smoke.S"
"$LLVM_ROOT/bin/llc" -march=bpfel -mcpu=v3 -filetype=obj -o "$SMOKE/smoke.o" < "$SMOKE/smoke.S"
"$LLVM_ROOT/bin/llvm-strip" --strip-debug "$SMOKE/smoke.o"

# 所有目标的 BPF 工具链统一用 runner 的 LLVM
sed -i '/^CONFIG_BPF_TOOLCHAIN_/d; /^# CONFIG_BPF_TOOLCHAIN_.* is not set$/d' .config
printf 'CONFIG_BPF_TOOLCHAIN_HOST=y\nCONFIG_BPF_TOOLCHAIN_HOST_PATH="%s"\n' "$LLVM_ROOT" >> .config

echo "Go bootstrap root: $GO_ROOT"
echo "BPF LLVM prefix:   $LLVM_ROOT"
"$LLVM_ROOT/bin/clang" --version | head -n 1
