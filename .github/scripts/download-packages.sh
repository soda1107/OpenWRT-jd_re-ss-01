#!/bin/bash
# SPDX-License-Identifier: MIT
# 用法：download-packages.sh [源码树目录，默认 wrt]（日志写到源码树的上级目录）

set -eo pipefail

SRC_DIR="${1:-wrt}"
LOG_FILE="../download.log"
RETRIES="${DOWNLOAD_RETRIES:-3}"
GEODATA_CACHE="tmp/.v2ray-geodata"
if command -v nproc >/dev/null 2>&1; then
	JOBS="$(nproc)"
else
	JOBS="${DOWNLOAD_JOBS:-4}"
fi

# 诊断同时写到 stdout（GitHub annotation）和可上传日志。
log() {
	local line="$*"
	printf '%s\n' "$line"
	printf '%s\n' "$line" >>"$LOG_FILE"
}

# 把一行里的失败包名拆到多行写入日志，便于统计与复查。
log_failed_packages() {
	local prefix="$1" packages="$2" pkg
	for pkg in $packages; do
		log "$prefix$pkg"
	done
}

# make download 可能打印 ERROR 却返回 0，须结合日志判断失败包。
# 用 awk 读完 sort 的全部输出，避免 head 在 pipefail 下触发 SIGPIPE。
failed_packages() {
	local logfile="${1:-}"
	[ -n "$logfile" ] || return 0
	[ -f "$logfile" ] || return 0
	sed -n -E 's#.*ERROR: (package/[^ ]+).*failed.*#\1#p' "$logfile" |
		sort -u |
		awk 'NR <= 20'
}

# 与 package/v2ray-geodata/Makefile 的 GEODATA_RESOLVED 格式一致：
# 首条合法条目必须是 2 个字段、10-14 位数字 tag + 小写 64 位 sha256。
geodata_sha() {
	awk 'NF==2 && $1 ~ /^[0-9]{10,14}$/ && $2 ~ /^[0-9a-f]{64}$/ {print $2; exit}' \
		"$GEODATA_CACHE" 2>/dev/null || true
}

# 返回实际 sha256；工具缺失或读取失败返回非零，与“哈希不匹配”分开。
hash256_file() {
	local file="$1"
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$file" 2>/dev/null | awk '{print $1}'
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
	else
		return 3
	fi
}

# 校验 dl/rules.zip。
# 0=有效；1=清单缺失/非法（不删文件）；2=文件坏（空或哈希不匹配）；3=工具/读取失败；4=文件缺失。
verify_rules() {
	local quiet="${1:-0}" level="${2:-warning}" sha actual hash_rc=0
	sha="$(geodata_sha)"
	if [ -z "$sha" ]; then
		if [ "$quiet" -eq 0 ]; then
			log "::$level::$GEODATA_CACHE 缺失、为空或无首条合法的 tag/sha256；无法校验 dl/rules.zip"
		fi
		return 1
	fi
	if [ ! -s dl/rules.zip ]; then
		if [ "$quiet" -eq 0 ]; then
			log "::$level::dl/rules.zip 缺失或为空 —— geodata 下载失败"
		fi
		if [ -e dl/rules.zip ]; then return 2; else return 4; fi
	fi
	actual="$(hash256_file dl/rules.zip)" || hash_rc=$?
	if [ "$hash_rc" -ne 0 ] || [ -z "$actual" ]; then
		if [ "$quiet" -eq 0 ]; then
			log "::$level::无法计算 dl/rules.zip 的 sha256（哈希工具缺失或读取失败）"
		fi
		return 3
	fi
	if [ "$actual" != "$sha" ]; then
		if [ "$quiet" -eq 0 ]; then
			log "::$level::dl/rules.zip 的 sha256 与 $GEODATA_CACHE 首条合法值不一致"
		fi
		return 2
	fi
	return 0
}

main() {
	cd "$SRC_DIR" || {
		log "::error::找不到源码树目录：$SRC_DIR"
		return 1
	}

	local ok=0 i make_rc tee_rc rc pipe_status verify_rc cleanup_rc failed pkg round_log_file serial_log serial_body bad
	for ((i = 1; i <= RETRIES; i++)); do
		# 每轮 make 输出到独立文件，只解析当轮；完整内容追加到可上传日志。
		round_log_file="$(mktemp "${TMPDIR:-/tmp}/download-round.XXXXXX")"
		make_rc=0
		tee_rc=0
		# set -e 下用 if 捕获管道，else 第一句立即复制完整 PIPESTATUS。
		if make download -j"$JOBS" 2>&1 | tee "$round_log_file"; then
			make_rc=0
		else
			pipe_status=("${PIPESTATUS[@]}")
			make_rc="${pipe_status[0]}"
			tee_rc="${pipe_status[1]:-0}"
		fi
		rc="$make_rc"
		{
			printf '::group::ROUND %s START\n' "$i"
			cat "$round_log_file"
			printf '::endgroup::ROUND %s END\n' "$i"
		} >>"$LOG_FILE"

		failed="$(failed_packages "$round_log_file")"
		verify_rc=0
		verify_rules || verify_rc=$?

		if [ "$rc" -eq 0 ] && [ "$tee_rc" -eq 0 ] && [ -z "$failed" ] && [ "$verify_rc" -eq 0 ]; then
			ok=1
			rm -f "$round_log_file"
			break
		fi

		[ "$rc" -eq 0 ] || log "::warning::download 第 $i 次 make 退出码 $rc"
		[ "$tee_rc" -eq 0 ] || log "::warning::download 第 $i 次 tee 写日志退出码 $tee_rc"
		if [ -n "$failed" ]; then
			log_failed_packages "::warning::download 第 $i 次失败包: " "$failed"
			# 串行诊断每轮都做（含末轮）；正文同时进 stdout 与 download.log。
			for pkg in $failed; do
				log "::group::$pkg 串行下载"
				serial_log="$(mktemp "${TMPDIR:-/tmp}/download-serial.XXXXXX")"
				if make -j1 V=s "$pkg/download" 2>&1 | tee "$serial_log"; then
					:
				else
					pipe_status=("${PIPESTATUS[@]}")
					log "::warning::$pkg 串行诊断退出码 make=${pipe_status[0]} tee=${pipe_status[1]:-0}"
				fi
				serial_body="$(tail -n 40 "$serial_log")"
				# tee 已实时输出全文，不再重复打印 tail
				printf '%s\n' "$serial_body" >>"$LOG_FILE"
				rm -f "$serial_log"
				log "::endgroup::"
			done
		fi
		log "::warning::download 第 $i 次未通过（rc=$rc，tee=$tee_rc，失败包: ${failed:-无}）"

		if [ "$i" -lt "$RETRIES" ]; then
			# 串行诊断可能已修复 zip，清理必须基于此刻的重新校验，不用已过期的 verify_rc。
			cleanup_rc=0
			verify_rules 1 || cleanup_rc=$?
			# 清单缺/非法(1)、哈希工具/读取失败(3) 都不删；仅确认文件坏(2) 时删该单一文件。
			if [ "$cleanup_rc" -eq 2 ] && [ -f dl/rules.zip ]; then
				log "::warning::删除校验失败的 dl/rules.zip 后重试"
				rm -f dl/rules.zip
			fi
			sleep 10
		fi
		rm -f "$round_log_file"
	done

	# 只查 dl 根目录归档，子目录里的 crate 测试桩文件不查；只告警不影响判定。
	bad="$(find dl -maxdepth 1 -type f -size 0 ! -name '*.lock' 2>/dev/null || true)"
	if [ -n "$bad" ]; then
		log "::warning::发现 0 字节文件（可能是下载残留，请留意）："
		log "$bad"
	fi

	[ "$ok" = "1" ] || {
		log "::error::make download 连续 $RETRIES 次未通过"
		return 1
	}
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
