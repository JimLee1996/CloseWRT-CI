#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#tests/target/*.test.sh 与 tests/scripts/*.test.sh 共用的 CLI 调用脚手架。
#
#为什么抽出来：四个 target 测试文件里这段代码曾经逐字节相同（md5 1b0c4aa6...），
#而它恰恰是最容易随 lib/target.sh 的接口变化而需要改的一处——四处各存一份，
#接口一变就有四份要同步，漏一份的表现是"某个测试仍然绿，但它测的是旧接口"。
#tests/scripts/resolve-targets.test.sh 后来又长出了第三份（`env $envs` 那种写法，
#还被迫加了一行 SC2086 抑制），所以这里改成两层：通用的 run_script 负责"跑一个脚本、
#收好三样东西"，run_cli 只是它在 lib/target.sh 上的一个薄壳。
#
#调用方必须先定义 TMP，再 source 本文件。
#契约：
#  - run_script <脚本> [VAR=VALUE ...] [-- <参数...>]：`--` 之前是本次调用的环境变量，
#    之后是脚本参数。没有环境变量要传时 `--` 可省；**要传位置参数就必须写 `--`**，
#    否则一个普通参数会被当成写错的环境变量（那样报错比默默当成参数更安全）。
#  - run_cli <TARGETS_DIR 或空> <参数...>：第一个参数是 target 根目录，空串表示用默认的
#    <仓库根>/targets。这样夹具与真实 target 走的是同一条代码路径。
#  - 结束后设置三个全局变量：RC（退出码）、OUT（stdout）、ERR（stderr）。
#  - 退出码在当前 shell 里取，不包进 $( )——否则拿到的是命令替换的退出码，永远是 0。
#  - 环境变量只在本次调用里生效：它们在子 shell 里 export，不会泄漏给调用方。
#    这一点对 TARGETS_DIR 尤其重要——漏出去会让后面每一条断言都在另一份夹具上跑。
#  - 不 set -e：调用方自己决定哪个退出码算失败，断言负责报错。

#run_script <脚本> [VAR=VALUE ...] [-- <参数...>]
run_script() {
	local script=${1:-}
	shift
	local out_file="$TMP/stdout" err_file="$TMP/stderr"
	RC=0
	#整段调用放进子 shell：export 的变量不会带回来，而退出码是子 shell 自己的，
	#也就是被调脚本的——不经过 $( )，所以不会被"命令替换永远返回 0"吃掉。
	(
		while [ "$#" -gt 0 ]; do
			case $1 in
				--)
					shift
					break
					;;
				*=*)
					export "$1"
					;;
				*)
					printf 'run_script：环境变量必须写成 VAR=VALUE，位置参数请先写 --（收到：%s）\n' "$1" >&2
					exit 2
					;;
			esac
			shift
		done
		exec bash "$script" "$@" > "$out_file" 2> "$err_file"
	) || RC=$?
	OUT=$(cat "$out_file")
	ERR=$(cat "$err_file")
}

#run_cli <TARGETS_DIR 或空> <参数...>
run_cli() {
	local root=${1:-}
	shift
	if [ -n "$root" ]; then
		run_script "$LIB_TARGET" "TARGETS_DIR=$root" -- "$@"
	else
		run_script "$LIB_TARGET" -- "$@"
	fi
}
