#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#tests/target/*.test.sh 共用的 CLI 调用脚手架。
#
#为什么抽出来：四个测试文件里这段代码曾经逐字节相同（md5 1b0c4aa6...），
#而它恰恰是最容易随 lib/target.sh 的接口变化而需要改的一处——四处各存一份，
#接口一变就有四份要同步，漏一份的表现是"某个测试仍然绿，但它测的是旧接口"。
#
#调用方必须先定义 LIB_TARGET 与 TMP，再 source 本文件。
#契约（与本文件的历史实现逐条一致，四个调用方都依赖它）：
#  - run_cli <TARGETS_DIR 或空> <参数...>：第一个参数是 target 根目录，空串表示用默认的
#    <仓库根>/targets。这样夹具与真实 target 走的是同一条代码路径。
#  - 结束后设置三个全局变量：RC（退出码）、OUT（stdout）、ERR（stderr）。
#  - 退出码在当前 shell 里取，不包进 $( )——否则拿到的是命令替换的退出码，永远是 0。
#  - 不 set -e：调用方自己决定哪个退出码算失败，断言负责报错。

#run_cli <TARGETS_DIR 或空> <参数...>
run_cli() {
	local root=${1:-}
	shift
	local out_file="$TMP/stdout" err_file="$TMP/stderr"
	RC=0
	if [ -n "$root" ]; then
		TARGETS_DIR="$root" bash "$LIB_TARGET" "$@" > "$out_file" 2> "$err_file" || RC=$?
	else
		bash "$LIB_TARGET" "$@" > "$out_file" 2> "$err_file" || RC=$?
	fi
	OUT=$(cat "$out_file")
	ERR=$(cat "$err_file")
}
