#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/target.sh 的 check 子命令：把"声明是否自洽、是否与源码库对得上"一次性查完。
#
#失败分层是本文件的核心：
#  - 阻塞（退出 1）：声明本身不成立——缺目录/缺键/缺配置文件/配置里又声明设备。
#    这类情况下产物确定不可信，编出来只浪费一次完整编译。
#  - warning（退出 0，stdout 上的 ::warning::）：声明可能已过时——设备清单为空、
#    设备名不在源码库符号清单里。源码库的设备名随源码线变动，阻塞会让发布卡死，
#    但必须留下显式信号，不能静默通过。
#
#warning 走 stdout 是因为 GitHub Actions 只从 stdout 收集 ::warning:: 注解。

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

#---------------- 1. 全部合法：退出 0，无 warning ----------------
#真实 target + 一份含真实设备名的符号清单 → 应该完全静默通过。
run_cli "" check mt7981 tests/fixtures/symbols/with-device.txt
assert_eq "0" "$RC" "声明与符号清单都对得上时 check 应当退出 0"
assert_not_contains "$OUT" "::warning::" "一切正常时不应发出 warning"
assert_eq "" "$ERR" "一切正常时不应往 stderr 写东西"

#---------------- 2. 不带符号清单：跳过符号校验，仍然退出 0 ----------------
#符号清单是可选的：没有源码库源码时也要能检查声明自洽性。
run_cli "" check mt7981
assert_eq "0" "$RC" "不提供符号清单时 check 应当退出 0"
assert_not_contains "$OUT" "::warning::" "不提供符号清单时不应发出符号相关 warning"

#第二条源码线同样干净
run_cli "" check mt7986 tests/fixtures/symbols/with-device.txt
assert_eq "0" "$RC" "check mt7986 应当退出 0"

#---------------- 3. 设备名不在符号清单里：::warning:: + 退出 0 ----------------
#非阻塞：源码库的设备名会随源码线变动，阻塞会让发布卡死。但 warning 必须同时带
#设备名与 devices.txt 路径——只说"有个设备名不对"没法定位。
run_cli "" check mt7981 tests/fixtures/symbols/without-device.txt
assert_eq "0" "$RC" "设备名不在符号清单里时 check 仍应退出 0（warning 不阻塞）"
assert_contains "$OUT" "::warning::" "设备名不在符号清单里时必须发出 ::warning::"
assert_contains "$OUT" "zhao_7981r128-mtkuboot" "warning 必须包含出问题的设备名"
assert_contains "$OUT" "targets/mt7981/devices.txt" "warning 必须包含 devices.txt 的路径"

#warning 走 stdout：GitHub Actions 只从 stdout 收集注解
assert_eq "" "$ERR" "warning 不应写到 stderr（Actions 只从 stdout 收集）"

#---------------- 4. 空设备清单：::warning:: + 退出 0 ----------------
#"这台机器暂时不编设备"是合法状态，不是错误；但静默通过会让人以为设备在编。
run_cli tests/fixtures check empty-devices
assert_eq "0" "$RC" "devices.txt 为空时 check 应当退出 0（warning 不阻塞）"
assert_contains "$OUT" "::warning::" "devices.txt 为空时必须发出 ::warning::"
assert_contains "$OUT" "tests/fixtures/empty-devices/devices.txt" "空清单的 warning 必须包含 devices.txt 的路径"

#---------------- 4b. devices.txt 完全不存在：阻塞，不是 warning ----------------
#文件不存在意味着声明没写完——产物确定不可信（零设备），必须阻塞。
#这一条与第 4 条是同一条判据的两面：**存在但空**是声明，**不存在**是声明缺失。
#把两者都改成失败会误伤合法的「暂时不产出」；都放过则会让漏提交的清单静默产出空固件。
run_cli tests/fixtures check missing-devices
assert_eq "1" "$RC" "devices.txt 不存在时 check 应当退出 1（声明不完整）"
assert_contains "$ERR" "devices.txt" "devices.txt 缺失的错误信息必须点名 devices.txt"
assert_contains "$ERR" "tests/fixtures/missing-devices/devices.txt" \
	"devices.txt 缺失的错误信息必须包含缺失文件的路径"
assert_not_contains "$OUT" "::warning::" \
	"devices.txt 缺失是阻塞失败，不应降级成「设备清单为空」的 warning"

#---------------- 5. 阻塞：缺键 ----------------
run_cli tests/fixtures check missing-key
assert_eq "1" "$RC" "target.conf 缺键时 check 应当退出 1"
assert_contains "$ERR" "tests/fixtures/missing-key/target.conf" "缺键的错误信息必须包含 target.conf 的路径"
assert_contains "$ERR" "TARGET_BRANCH" "缺键的错误信息必须包含缺失的键名"

#---------------- 6. 阻塞：缺配置文件 ----------------
run_cli tests/fixtures check no-packages
assert_eq "1" "$RC" "缺 packages.config 时 check 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-packages/packages.config" "缺文件的错误信息必须包含缺失文件的路径"

#---------------- 7. 阻塞：配置文件里出现 CONFIG_TARGET_DEVICE_ ----------------
run_cli tests/fixtures check device-in-config
assert_eq "1" "$RC" "配置文件里含 CONFIG_TARGET_DEVICE_ 时 check 应当退出 1"
assert_contains "$ERR" "tests/fixtures/device-in-config/chip.config" "冲突错误信息必须指出是哪个文件"
assert_contains "$ERR" "chip.config:3" "冲突错误信息必须指出是第几行"

#---------------- 8. 阻塞：目录不存在 ----------------
run_cli tests/fixtures check no-such-target
assert_eq "1" "$RC" "target 目录不存在时 check 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-such-target" "目录不存在的错误信息必须包含目录路径"

#---------------- 9. 阻塞：符号清单路径给了但文件不存在 ----------------
#调用方明确给了清单却读不到，属于用法/环境错误，不能当成"没提供清单"静默放过。
run_cli "" check mt7981 tests/fixtures/symbols/no-such-file.txt
assert_eq "1" "$RC" "符号清单文件不存在时 check 应当退出 1"
assert_contains "$ERR" "tests/fixtures/symbols/no-such-file.txt" "符号清单缺失的错误信息必须包含其路径"

#---------------- 10. 用法错误：退出码 2 ----------------
run_cli "" check
assert_eq "2" "$RC" "check 不带 target 参数应当退出 2（用法错误）"

run_cli "" check mt7981 a.txt b.txt
assert_eq "2" "$RC" "check 收到多余参数应当退出 2（用法错误）"

#---------------- 11. 阻塞优先于 warning ----------------
#声明都不成立时不应再报"设备名对不上"这类衍生问题：那只会淹没真正的原因。
run_cli tests/fixtures check no-packages tests/fixtures/symbols/without-device.txt
assert_eq "1" "$RC" "缺文件时即使给了符号清单也应当退出 1"
assert_not_contains "$OUT" "::warning::" "阻塞失败时不应再输出 warning（避免淹没根因）"

printf 'ok - target/check\n'
exit 0
