#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#脚手架自检：用断言辅助函数测断言辅助函数本身。
#重点不是"断言能过"，而是"断言在应当失败时真的会失败"——所以失败场景一律放进子 shell 里跑，
#捕获它的退出码，避免自检自己被判失败。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

#加载失败必须立即退出：否则下面的断言函数未定义，脚本会一路飘到结尾误报通过
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

#恒真断言必须通过
assert_eq "same" "same" "相同字符串应当通过"
assert_contains "hello world" "lo wo" "子串应当被找到"
assert_status 0 true "true 的退出码应当是 0"
assert_status 3 bash -c 'exit 3' "非 0 期望退出码应当被正确比对"

#assert_eq 对不等值必须失败（返回非 0），且消息里要带上期望与实际
if ( assert_eq "expected" "actual" "不等值应当失败" ) > /dev/null 2>&1; then
	printf 'not ok - assert_eq 未能捕获不等值\n' >&2
	exit 1
fi
detail=$( ( assert_eq "expected" "actual" "不等值应当失败" ) 2>&1 || true )
assert_contains "$detail" "expected" "失败输出应当包含期望值"
assert_contains "$detail" "actual" "失败输出应当包含实际值"

#assert_contains 对缺失子串必须失败
if ( assert_contains "hello world" "goodbye" "缺失子串应当失败" ) > /dev/null 2>&1; then
	printf 'not ok - assert_contains 未能捕获缺失子串\n' >&2
	exit 1
fi

#assert_status 对退出码不符必须失败
if ( assert_status 0 false "退出码不符应当失败" ) > /dev/null 2>&1; then
	printf 'not ok - assert_status 未能捕获退出码不符\n' >&2
	exit 1
fi

#断言辅助函数不得污染调用方环境：失败断言不应改动调用方的变量或工作目录
before_pwd=$PWD
( assert_eq "a" "b" "子 shell 里的失败断言" ) > /dev/null 2>&1 || true
assert_eq "$before_pwd" "$PWD" "失败断言不得改变调用方工作目录"

#跑在 set -e 下的调用方也不能被断言辅助函数打断
if ! ( set -e; assert_eq "same" "same" "set -e 下的成功断言"; printf 'reached\n' ) > /dev/null 2>&1; then
	printf 'not ok - 成功断言在 set -e 下不应中断调用方\n' >&2
	exit 1
fi

exit 0
