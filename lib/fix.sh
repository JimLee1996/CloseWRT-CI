#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#修补机制：在已就绪的源码树里执行一条修补命令，并按"守卫路径"的内容哈希判断它是否真的生效。
#本文件只提供机制，不含任何具体补丁内容；具体补丁由调用方（各 target 的构建脚本）自己声明。
#
#契约：
#  - 可被 `.` 加载；加载过程不 cd、不改调用方的 shell 选项、不 exit。
#  - FIX 与 FIX_SUMMARY 永远返回 0：修补失败只发 ::warning:: 注解并记账，绝不中断构建。
#  - 计数器 FIX_APPLIED / FIX_NOCHANGE / FIX_FAILED / FIX_SKIPPED 是全局变量，调用方直接可读。

#---------------- 校验和工具探测 ----------------
#按 md5sum → sha256sum → shasum -a 256 取第一个可用的，macOS 与 Linux 双兼容。
#BSD 自带的 `md5` 输出格式不同（MD5 (f) = ...），故不采用。
#CHECKSUM 恒非空，`"${CHECKSUM[@]}"` 在 bash 3.2 的 set -u 下也是安全的。
if [ -z "${CHECKSUM+x}" ]; then
	if command -v md5sum > /dev/null 2>&1; then
		CHECKSUM=(md5sum)
	elif command -v sha256sum > /dev/null 2>&1; then
		CHECKSUM=(sha256sum)
	else
		CHECKSUM=(shasum -a 256)
	fi
fi

#---------------- 内容指纹 ----------------
#hash_path <路径>
#  目录 → 每个文件的摘要按路径排序后再压成一个摘要（内容或文件增减都会变，单纯 touch 不会变）
#  文件 → 该文件的摘要
#  其他 → 字面量 absent
#始终返回 0：路径不存在、权限不足、find 报错都只让指纹退化，不能把调用方拖垮。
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

#---------------- 计数器 ----------------
#全局可见：FIX 内部不加 local，否则在子 shell 里的改动调用方读不到
FIX_APPLIED=${FIX_APPLIED:-0}
FIX_NOCHANGE=${FIX_NOCHANGE:-0}
FIX_FAILED=${FIX_FAILED:-0}
FIX_SKIPPED=${FIX_SKIPPED:-0}

#---------------- 修补执行 ----------------
#FIX <名称> <守卫路径> <命令...>
#  守卫路径既不是目录也不是文件 → 该修补不适用，记跳过并返回 0（不算错误）
#  命令成功且守卫内容变了       → 记生效
#  命令成功但守卫内容没变       → 记无变化 + ::warning::（源码库可能已经自己改了）
#  命令失败                     → 记失败 + ::warning::
FIX() {
	local NAME=${1:-}
	local GUARD=${2:-}

	#参数不足属于调用方写错：记失败并告警，但仍不中断构建。
	#必须先判 $# 再 shift，否则 shift 2 会返回非 0，在 set -e 的调用方里直接把它打死。
	if [ "$#" -lt 2 ]; then
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::${NAME:-<unnamed>} 修补调用参数不足（需要名称与守卫路径），已跳过"
		return 0
	fi
	shift 2

	#先判存在再算指纹：守卫缺失是"不适用"，不能退化成 absent == absent 的"无变化"
	if [ ! -d "$GUARD" ] && [ ! -f "$GUARD" ]; then
		FIX_SKIPPED=$((FIX_SKIPPED + 1))
		return 0
	fi

	local BEFORE AFTER
	BEFORE=$(hash_path "$GUARD" || true)

	echo " "
	#空命令列表必须显式挡掉：`"$@"` 展开成零个词时 bash 视作"成功"，会被误判成"无变化"，
	#把调用方的笔误悄悄咽下去。这里按失败处理，让它带上 ::warning:: 冒出来。
	if [ "$#" -eq 0 ]; then
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::$NAME 修补命令为空，已跳过"
		echo "$NAME fix failed; continuing!"
		return 0
	fi

	#放进 if 条件里执行：命令非 0 退出不会触发调用方的 set -e。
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

#---------------- 汇总 ----------------
#打印四类计数与总项数；只要存在失败或无变化项，就追加一条 ::warning::
#（注解必须位于行首，Actions 才会渲染成注解而不是普通日志）
FIX_SUMMARY() {
	local total=$((FIX_APPLIED + FIX_NOCHANGE + FIX_FAILED + FIX_SKIPPED))
	echo " "
	echo "修补汇总：生效 $FIX_APPLIED 项，无变化 $FIX_NOCHANGE 项，失败 $FIX_FAILED 项，跳过 $FIX_SKIPPED 项（共 $total 项）"
	if [ "$FIX_FAILED" -gt 0 ] || [ "$FIX_NOCHANGE" -gt 0 ]; then
		echo "::warning::存在失败或无变化的修补项，请检查上方 ::warning:: 注解。"
	fi
	return 0
}
