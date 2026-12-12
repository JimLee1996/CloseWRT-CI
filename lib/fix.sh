#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 修补机制。FIX / FIX_SUMMARY 永远返回 0：失败只发 ::warning:: 并记账，绝不中断构建。
# 计数变量是全局的，调用方直接可读（见 ADR-0010）。

# md5sum → sha256sum → shasum -a 256；BSD 的 `md5` 输出格式不同，不能用。
if [ -z "${CHECKSUM+x}" ]; then
	if command -v md5sum > /dev/null 2>&1; then
		CHECKSUM=(md5sum)
	elif command -v sha256sum > /dev/null 2>&1; then
		CHECKSUM=(sha256sum)
	else
		CHECKSUM=(shasum -a 256)
	fi
fi

# 目录按文件内容排序后汇总，所以 touch 不算变化；其他情况返回字面量 absent。
# 始终返回 0：权限不足或 find 报错只让指纹退化，不能拖垮调用方。
hash_path() {
	local target=${1:-}
	if [ -d "$target" ]; then
		find "$target" -type f -exec "${CHECKSUM[@]}" {} + 2> /dev/null | LC_ALL=C sort | "${CHECKSUM[@]}" | cut -d' ' -f1
	elif [ -f "$target" ]; then
		"${CHECKSUM[@]}" "$target" 2> /dev/null | cut -d' ' -f1
	else
		echo "absent"
	fi
	return 0
}

# 不加 local：调用方要能读到计数。
FIX_APPLIED=${FIX_APPLIED:-0}
FIX_NOCHANGE=${FIX_NOCHANGE:-0}
FIX_FAILED=${FIX_FAILED:-0}
FIX_SKIPPED=${FIX_SKIPPED:-0}

# FIX <名称> <守卫路径> <命令...>
FIX() {
	local NAME=${1:-}
	local GUARD=${2:-}

	# 先判 $# 再 shift：shift 2 失败会在 set -e 的调用方里直接退出。
	if [ "$#" -lt 2 ]; then
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::${NAME:-<unnamed>} 修补调用参数不足（需要名称与守卫路径），已跳过"
		return 0
	fi
	shift 2

	# 守卫缺失是"不适用"，不能退化成 absent == absent 的"无变化"。
	if [ ! -d "$GUARD" ] && [ ! -f "$GUARD" ]; then
		FIX_SKIPPED=$((FIX_SKIPPED + 1))
		return 0
	fi

	local BEFORE AFTER
	BEFORE=$(hash_path "$GUARD" || true)

	echo " "
	# 空命令列表会被 bash 视作"成功"，从而误判成"无变化"；显式按失败处理。
	if [ "$#" -eq 0 ]; then
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::$NAME 修补命令为空，已跳过"
		echo "$NAME fix failed; continuing!"
		return 0
	fi

	# 放进 if 条件里执行：命令非 0 退出不会触发调用方的 set -e。
	if "$@"; then
		AFTER=$(hash_path "$GUARD" || true)
		if [ "$BEFORE" = "$AFTER" ]; then
			FIX_NOCHANGE=$((FIX_NOCHANGE + 1))
			echo "::warning::$NAME 修补命令执行成功，但 $GUARD 内容未变化，源码库可能已改动"
			echo "$NAME unchanged; the source tree may have changed."
		else
			FIX_APPLIED=$((FIX_APPLIED + 1))
			echo "$NAME has been fixed!"
		fi
	else
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::$NAME 修补命令执行失败，已跳过"
		echo "$NAME fix failed; continuing!"
	fi

	return 0
}

# 注解必须位于行首，Actions 才会渲染成注解而不是普通日志。
FIX_SUMMARY() {
	local total=$((FIX_APPLIED + FIX_NOCHANGE + FIX_FAILED + FIX_SKIPPED))
	echo " "
	echo "修补汇总：生效 $FIX_APPLIED 项，无变化 $FIX_NOCHANGE 项，失败 $FIX_FAILED 项，跳过 $FIX_SKIPPED 项（共 $total 项）"
	if [ "$FIX_FAILED" -gt 0 ] || [ "$FIX_NOCHANGE" -gt 0 ]; then
		echo "::warning::存在失败或无变化的修补项，请检查上方 ::warning:: 注解。"
	fi
	return 0
}
