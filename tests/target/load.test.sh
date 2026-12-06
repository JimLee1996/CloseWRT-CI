#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/target.sh 的 load 子命令：读出 target.conf 的四个必填键，缺一即阻塞。
#失败路径比成功路径重要，所以"缺键"和"目录不存在"两条都在，且都断言了错误信息里
#同时带上**文件路径**与**键名**——否则报错了也不知道去哪个文件改哪一行。
#
#夹具寻址：CLI 收的始终是 targets/ 下的**目录名**，夹具通过 TARGETS_DIR 换根
#（默认 targets/），这样 fixtures/ 与真实 targets/ 走的是同一条代码路径。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/../lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

LIB_TARGET="$REPO_ROOT/lib/target.sh"
if [ ! -f "$LIB_TARGET" ]; then
	printf 'not ok - lib/target.sh 不存在：%s\n' "$LIB_TARGET" >&2
	exit 1
fi

#错误信息里会带上相对于仓库根的路径，所以断言与工作目录无关地成立
cd "$REPO_ROOT" || exit 1

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

OUT=""
ERR=""
RC=0

#run_cli <TARGETS_DIR 或空> <参数...>
#把 stdout / stderr / 退出码分别收起来，后面的断言各取所需。
#退出码必须在当前 shell 里取，不能包进 $( ) 之后再问，否则拿到的是命令替换的退出码。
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

#---------------- 1. 成功路径：四个键按固定顺序原样读出 ----------------
#期望值是独立写死的字面量（来自 target.conf 的实际内容），不是"再读一遍文件"算出来的，
#否则实现把值读错时断言会跟着一起错，测不出问题。
run_cli "" load mt7981
assert_eq "0" "$RC" "load mt7981 应当退出 0"
assert_eq "$(printf '%s\n%s\n%s\n%s' \
	'TARGET_SOURCE=chasey-dev/immortalwrt-mt798x-rebase' \
	'TARGET_BRANCH=25.12' \
	'TARGET_PLATFORM=mediatek' \
	'TARGET_SUBTARGET=filogic')" "$OUT" "load 应当按固定顺序打印四个 key=value"
assert_eq "" "$ERR" "load 成功时不应往 stderr 写东西"
assert_not_contains "$OUT" "::warning::" "load 成功时不应发出 warning"

#第二条源码线同样要读得出来（证明没有把 mt7981 的值写死）
run_cli "" load mt7986
assert_eq "0" "$RC" "load mt7986 应当退出 0"
assert_contains "$OUT" "TARGET_SOURCE=chasey-dev/immortalwrt-mt798x-rebase" "load mt7986 应当读出 TARGET_SOURCE"
assert_contains "$OUT" "TARGET_BRANCH=25.12" "load mt7986 应当读出 TARGET_BRANCH"

#---------------- 2. 缺键：退出码 1，stderr 同时带文件路径与键名 ----------------
#这两个断言缺一不可：只带路径不知道缺什么，只带键名不知道去哪个文件补。
run_cli tests/fixtures load missing-key
assert_eq "1" "$RC" "target.conf 缺键时 load 应当退出 1"
assert_contains "$ERR" "tests/fixtures/missing-key/target.conf" "缺键的错误信息必须包含 target.conf 的路径"
assert_contains "$ERR" "TARGET_BRANCH" "缺键的错误信息必须包含缺失的键名"
assert_eq "" "$OUT" "缺键时不应往 stdout 输出半份声明"

#---------------- 3. 目录不存在：退出码 1，信息里带目录路径 ----------------
run_cli tests/fixtures load no-such-target
assert_eq "1" "$RC" "target 目录不存在时 load 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-such-target" "目录不存在的错误信息必须包含目录路径"

#---------------- 4. 用法错误：退出码 2 ----------------
#用法错误与前置失败必须区分开：前者是调用方把命令写错了，后者是被调方的声明有问题。
run_cli "" load
assert_eq "2" "$RC" "load 不带 target 参数应当退出 2（用法错误）"

run_cli ""
assert_eq "2" "$RC" "不带任何子命令应当退出 2（用法错误）"

run_cli "" no-such-subcommand mt7981
assert_eq "2" "$RC" "未知子命令应当退出 2（用法错误）"

printf 'ok - target/load\n'
exit 0
