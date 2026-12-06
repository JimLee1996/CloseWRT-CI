#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/target.sh 的 devices 子命令：把 devices.txt 读成"裸设备名，一行一个"。
#这一层是设备的唯一真相来源，所以它必须严格按文件顺序、原样输出设备名，
#同时把注释与空行挡在外面——配置文件那边不再有机会声明设备。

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

cd "$REPO_ROOT" || exit 1

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

OUT=""
ERR=""
RC=0

# shellcheck source=tests/lib/cli.sh
. "$TESTS_DIR/../lib/cli.sh" || {
	printf 'not ok - 无法加载 tests/lib/cli.sh\n' >&2
	exit 1
}

#---------------- 1. 真实 target：只有裸设备名，没有注释、没有前缀 ----------------
run_cli "" devices mt7981
assert_eq "0" "$RC" "devices mt7981 应当退出 0"
assert_eq "zhao_7981r128-mtkuboot" "$OUT" "devices 应当只输出裸设备名（不带 mediatek_filogic_DEVICE_ 前缀）"

#---------------- 2. 顺序与 devices.txt 一致，注释与空行被跳过 ----------------
#mt7986 的 devices.txt 里注释夹在两台设备之间，正好能验证"跳过注释但不打乱顺序"
run_cli "" devices mt7986
assert_eq "0" "$RC" "devices mt7986 应当退出 0"
assert_eq "$(printf '%s\n%s' 'netcore_n60-pro-mtkuboot' 'netcore_n60-pro')" "$OUT" \
	"devices 应当按文件顺序输出两台设备，且跳过中间的注释行"
assert_not_contains "$OUT" "#" "devices 不得输出注释"
assert_not_contains "$OUT" "DEVICE_" "devices 不得输出带前缀的完整符号名"

#---------------- 3. 脏空白：注释带前导空白、行尾空白要剥掉 ----------------
#行尾空白必须去掉：设备名会直接拼进 CONFIG_..._DEVICE_<名字>=y，尾随空格会造出
#一个源码库里根本不存在的符号，而且这个错误只在构建时才暴露。
run_cli tests/fixtures devices whitespace-devices
assert_eq "0" "$RC" "devices 对带空白形态的清单应当退出 0"
assert_eq "$(printf '%s\n%s' 'first_device' 'second_device')" "$OUT" \
	"devices 应当剥掉行尾空白，并跳过只含空格的行与带前导空白的注释"

#---------------- 4. 空清单：打印空，退出码 0 ----------------
#"这台机器暂时不编设备"是合法状态，不属于前置失败；check 那边会发 warning。
run_cli tests/fixtures devices empty-devices
assert_eq "0" "$RC" "devices.txt 只有注释时应当退出 0（不算错）"
assert_eq "" "$OUT" "devices.txt 只有注释时应当什么都不打印"

#---------------- 4b. devices.txt 完全不存在：退出码 1，信息里点名文件 ----------------
#文件不存在 ≠ 声明了空清单。前者是声明没写完（阻塞），后者是合法的「暂时不产出」。
#旧实现把两者混为一谈，于是「设备清单忘了提交」表现为"这个 target 零设备"，全绿。
run_cli tests/fixtures devices missing-devices
assert_eq "1" "$RC" "devices.txt 不存在时 devices 应当退出 1（声明不完整）"
assert_contains "$ERR" "devices.txt" "devices.txt 缺失的错误信息必须点名 devices.txt"
assert_contains "$ERR" "tests/fixtures/missing-devices/devices.txt" \
	"devices.txt 缺失的错误信息必须包含缺失文件的路径"
assert_eq "" "$OUT" "devices.txt 不存在时不应输出任何设备名"

#---------------- 5. 目录不存在：退出码 1，信息里带路径 ----------------
run_cli tests/fixtures devices no-such-target
assert_eq "1" "$RC" "target 目录不存在时 devices 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-such-target" "目录不存在的错误信息必须包含目录路径"

#---------------- 6. 用法错误：退出码 2 ----------------
run_cli "" devices
assert_eq "2" "$RC" "devices 不带 target 参数应当退出 2（用法错误）"

printf 'ok - target/devices\n'
exit 0
