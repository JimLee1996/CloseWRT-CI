#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#断言辅助函数集合。用法：在测试文件里 `. tests/lib/assert.sh`。
#约定：
#  - 断言成功返回 0，失败返回 1 并把"期望/实际"打到 stderr；**不**自行退出，
#    由调用方（测试文件）决定是继续收集失败还是一次失败即退出。
#  - 不修改调用方的 shell 选项、不 cd、不定义与业务同名的变量。
#  - 兼容 bash 3.2：只用 local / [[ ]] / case，不用关联数组与 mapfile。
#
#关于行尾换行：本文件的断言一律按"字面量字符串"比较，从不假定文本以换行结尾。
#  实际参数通常来自 $(cat 文件) 之类的命令替换，而命令替换会吃掉末尾换行，
#  所以 `printf 'a\ny'` 与 `printf 'a\ny\n'` 在这里比较结果相同——这是有意的：
#  断言不该因为"文件末尾少了/多了换行"而失败（仓库里的 Config/*.txt 就有这种历史情况）。
#  真需要区分末尾换行时，请自带哨兵字节再比较，例如：
#      assert_eq "$(cat f; printf x)" "$(printf 'a\ny\n'; printf x)" "…"

#失败诊断：把期望与实际分两行打印，便于在 CI 日志里一眼看出差异
#参数：<消息> <期望> <实际>
_assert_fail() {
	local message=${1:-}
	local expected=${2:-}
	local actual=${3:-}
	{
		printf '# 断言失败：%s\n' "$message"
		printf '#   期望：%s\n' "$expected"
		printf '#   实际：%s\n' "$actual"
	} >&2
	return 1
}

#assert_eq <期望> <实际> <消息>
assert_eq() {
	local expected=${1:-}
	local actual=${2:-}
	local message=${3:-}
	if [ "$expected" = "$actual" ]; then
		return 0
	fi
	_assert_fail "$message" "$expected" "$actual"
	return 1
}

#assert_contains <大文本> <子串> <消息>
#子串按字面量匹配（不加引号的模式字符不会被当作通配符）
assert_contains() {
	local haystack=${1:-}
	local needle=${2:-}
	local message=${3:-}
	case $haystack in
		*"$needle"*)
			return 0
			;;
	esac
	_assert_fail "$message" "包含 '$needle'" "$haystack"
	return 1
}

#assert_not_contains <大文本> <子串> <消息>
#用于断言"不该出现的东西确实没出现"，例如成功路径不得冒出 ::warning::
assert_not_contains() {
	local haystack=${1:-}
	local needle=${2:-}
	local message=${3:-}
	case $haystack in
		*"$needle"*)
			_assert_fail "$message" "不包含 '$needle'" "$haystack"
			return 1
			;;
	esac
	return 0
}

#assert_status <期望退出码> <命令...>
#命令的 stdout/stderr 原样透传，方便测试自己再对输出做断言
assert_status() {
	if [ "$#" -lt 2 ]; then
		_assert_fail "assert_status 用法：assert_status <期望退出码> <命令...>" "至少 2 个参数" "$# 个参数"
		return 1
	fi
	local expected=$1
	shift
	local command_desc=$*

	#放进 if 条件里执行：命令非 0 退出不会触发调用方的 set -e，同时还能拿到真实退出码
	local actual=0
	if "$@"; then
		actual=0
	else
		actual=$?
	fi

	if [ "$expected" = "$actual" ]; then
		return 0
	fi
	_assert_fail "'$command_desc' 的退出码不符" "$expected" "$actual"
	return 1
}
