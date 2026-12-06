#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/target.sh 的 render 子命令：把 target 目录拼成完整的 .config 片段。
#
#段序固定：devices.txt 生成的设备行 → chip.config → packages.config → general.config。
#注意这个顺序意味着 PACKAGES 段落在 MISC 段落之后（chip.config 里已含 MISC），
#这是 Issue #2 已知并接受的结构变化，不是缺陷：render 不得为此重排配置内容。
#
#本文件重点覆盖三件事：
#  1. 逐字节保真——三份 config 的内容必须原样出现，不做规范化/去重/排序。
#  2. 无粘连——chip.config 末字节是 y（无换行），直接 cat 会把它的末行与下一文件
#     首行粘成 `CONFIG_...=y#######...`。对 bool 无害，对 int/hex/string 会让整个
#     符号丢失，而以 # 开头的粘连行会被 conf 读成 unexpected data 丢弃。
#  3. 声明冲突——配置文件里出现 CONFIG_TARGET_DEVICE_ 即阻塞。
#
#比较手法：把 render 输出落盘，按"设备块 / chip / packages / general"切成段，
#逐段与源文件 cmp。期望侧用 `awk 1`（只在末字节不是换行时补一个换行，其余逐字节
#原样）——它与被测实现（cat + tail -c 1 判末字节）走的是不同机制，所以不是把
#实现重抄一遍。分段 cmp 而不是整段字符串比较，是为了失败时只显示真正不同的那一段，
#而不是把 310 行配置全打到日志里。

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

#把某个 target 的 render 输出落盘，后面按行切片比较
render_to_file() {
	local target=${1:-}
	local root=${2:-}
	local out="$TMP/render.$target"
	RC=0
	if [ -n "$root" ]; then
		TARGETS_DIR="$root" bash "$LIB_TARGET" render "$target" > "$out" 2> "$TMP/stderr" || RC=$?
	else
		bash "$LIB_TARGET" render "$target" > "$out" 2> "$TMP/stderr" || RC=$?
	fi
	printf '%s' "$out"
}

#assert_files_equal <期望文件> <实际文件> <消息>
#失败时只把第一处差异的前 6 行打到 stderr，避免整段配置刷屏。
assert_files_equal() {
	local expected=${1:-}
	local actual=${2:-}
	local message=${3:-}
	if cmp -s -- "$expected" "$actual"; then
		return 0
	fi
	{
		printf '# 断言失败：%s\n' "$message"
		printf '#   期望文件：%s（%s 字节，%s 行）\n' \
			"$expected" "$(wc -c < "$expected" | tr -d ' ')" "$(wc -l < "$expected" | tr -d ' ')"
		printf '#   实际文件：%s（%s 字节，%s 行）\n' \
			"$actual" "$(wc -c < "$actual" | tr -d ' ')" "$(wc -l < "$actual" | tr -d ' ')"
		printf '#   首处差异：\n'
		diff -- "$expected" "$actual" 2> /dev/null | head -6 | sed -e 's/^/#     /' || true
	} >&2
	return 1
}

#---------------- 1. mt7981：以两行设备声明开头 ----------------
run_cli "" render mt7981
assert_eq "0" "$RC" "render mt7981 应当退出 0"
assert_eq "$(printf '%s\n%s' \
	'CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_zhao_7981r128-mtkuboot=y' \
	'CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_zhao_7981r128-mtkuboot=""')" \
	"$(printf '%s\n' "$OUT" | head -2)" \
	"render 应当以「启用行 + 包覆盖行」两行开头，格式固定"
assert_eq "" "$ERR" "render 成功时不应往 stderr 写东西"

#---------------- 2. mt7986：两台设备共四行，顺序与 devices.txt 一致 ----------------
#设备名 netcore_n60-pro 是 netcore_n60-pro-mtkuboot 的前缀，正好能暴露"按名字做
#子串匹配"的实现错误。
run_cli "" render mt7986
assert_eq "0" "$RC" "render mt7986 应当退出 0"
assert_eq "$(printf '%s\n%s\n%s\n%s' \
	'CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_netcore_n60-pro-mtkuboot=y' \
	'CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_netcore_n60-pro-mtkuboot=""' \
	'CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_netcore_n60-pro=y' \
	'CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_netcore_n60-pro=""')" \
	"$(printf '%s\n' "$OUT" | head -4)" \
	"render 应当为每台设备连出两行，设备顺序与 devices.txt 一致"

#设备行总数必须恰好是 设备数 x 2：多一行意味着实现在别处又声明了一次设备
device_lines=$(printf '%s\n' "$OUT" | grep -c '^CONFIG_TARGET_DEVICE_' || true)
assert_eq "4" "$device_lines" "render mt7986 应当恰好输出 4 行设备声明（2 台 x 2）"

#---------------- 3. 行数守恒：输出行数 = 设备行 + 三份 config 的行数 ----------------
#行数守恒能抓到"丢了几行""多插了空行""合并了两行"这三类最常见的拼接缺陷。
check_line_count() {
	local target=${1:-}
	local rendered=${2:-}
	local dev_count chip_nr packages_nr general_nr expected_nr actual_nr
	dev_count=$(bash "$LIB_TARGET" devices "$target" | grep -c . || true)
	chip_nr=$(awk 'END { print NR }' "targets/$target/chip.config")
	packages_nr=$(awk 'END { print NR }' "targets/$target/packages.config")
	general_nr=$(awk 'END { print NR }' "targets/$target/general.config")
	expected_nr=$((dev_count * 2 + chip_nr + packages_nr + general_nr))
	actual_nr=$(awk 'END { print NR }' "$rendered")
	assert_eq "$expected_nr" "$actual_nr" \
		"render $target 的行数应当 = 设备数 x 2 + chip($chip_nr) + packages($packages_nr) + general($general_nr)"
}

for target in mt7981 mt7986; do
	rendered=$(render_to_file "$target")
	assert_eq "0" "$RC" "render $target 应当退出 0"
	check_line_count "$target" "$rendered"
done

#---------------- 4. 逐段逐字节保真 ----------------
#把 render 输出切成"设备块 / chip / packages / general"四段，每段与源文件 cmp。
#期望侧用 awk 1 补末尾换行：它只在末字节不是换行时补，其余逐字节原样。
check_segments() {
	local target=${1:-}
	local rendered=${2:-}
	local dev_count dev_block chip_nr packages_nr offset
	local dir="targets/$target"

	dev_count=$(bash "$LIB_TARGET" devices "$target" | grep -c . || true)
	dev_block=$((dev_count * 2))
	chip_nr=$(awk 'END { print NR }' "$dir/chip.config")
	packages_nr=$(awk 'END { print NR }' "$dir/packages.config")

	#chip 段
	awk 1 "$dir/chip.config" > "$TMP/expected.chip"
	tail -n "+$((dev_block + 1))" "$rendered" | head -n "$chip_nr" > "$TMP/actual.chip"
	assert_files_equal "$TMP/expected.chip" "$TMP/actual.chip" \
		"render $target 的 chip.config 段应当逐字节原样（只允许补末尾换行）"

	#packages 段
	offset=$((dev_block + chip_nr))
	awk 1 "$dir/packages.config" > "$TMP/expected.packages"
	tail -n "+$((offset + 1))" "$rendered" | head -n "$packages_nr" > "$TMP/actual.packages"
	assert_files_equal "$TMP/expected.packages" "$TMP/actual.packages" \
		"render $target 的 packages.config 段应当逐字节原样"

	#general 段（最后一段，一直到文件末尾）
	offset=$((dev_block + chip_nr + packages_nr))
	awk 1 "$dir/general.config" > "$TMP/expected.general"
	tail -n "+$((offset + 1))" "$rendered" > "$TMP/actual.general"
	assert_files_equal "$TMP/expected.general" "$TMP/actual.general" \
		"render $target 的 general.config 段应当逐字节原样"
}

for target in mt7981 mt7986; do
	rendered=$(render_to_file "$target")
	check_segments "$target" "$rendered"
done

#---------------- 5. 块间无粘连 ----------------
#判据：不存在"以 CONFIG_ 开头却含有 #"的行。粘连行正是这个形状
#（`CONFIG_PACKAGE_TURBOACC_INCLUDE_NO_FASTPATH=y#######...`）。
for target in mt7981 mt7986; do
	rendered=$(render_to_file "$target")
	glued=$(grep -E '^CONFIG_[^#]*#' "$rendered" || true)
	assert_eq "" "$glued" "render $target 不得产生「CONFIG_ 开头却含 #」的粘连行"

	#更强的定点判据：chip 段的末行必须独立成行，紧跟其后的必须是下一文件的首行。
	#粘连时这两行会被拼成一行，下面两条断言同时失败。
	dev_count=$(bash "$LIB_TARGET" devices "$target" | grep -c . || true)
	chip_last=$(tail -n 1 "targets/$target/chip.config")
	packages_first=$(head -n 1 "targets/$target/packages.config")
	boundary=$((dev_count * 2 + $(awk 'END { print NR }' "targets/$target/chip.config")))
	assert_eq "$chip_last" "$(sed -n "${boundary}p" "$rendered")" \
		"render $target 中 chip.config 的末行必须独立成行"
	assert_eq "$packages_first" "$(sed -n "$((boundary + 1))p" "$rendered")" \
		"render $target 中 packages.config 的首行必须独立成行（不得粘在上一行末尾）"
done

#包覆盖行必须单独占一行：粘连时下一文件的 banner 会挂在 ="" 后面
run_cli "" render mt7981
assert_contains "$OUT" 'CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_zhao_7981r128-mtkuboot=""' \
	"包覆盖行必须完整出现在单独一行上"

#---------------- 6. 配置文件里出现 CONFIG_TARGET_DEVICE_ → 声明冲突，阻塞 ----------------
#devices.txt 是设备的唯一真相来源。配置里再声明一次会让"哪台设备被启用"有两个答案。
run_cli tests/fixtures render device-in-config
assert_eq "1" "$RC" "配置文件里含 CONFIG_TARGET_DEVICE_ 时 render 应当退出 1"
assert_contains "$ERR" "tests/fixtures/device-in-config/chip.config" "冲突错误信息必须指出是哪个文件"
assert_contains "$ERR" "chip.config:3" "冲突错误信息必须指出是第几行"
assert_eq "" "$OUT" "声明冲突时不应输出半份配置"

#---------------- 7. 缺配置文件 → 阻塞，信息含缺失文件的路径 ----------------
run_cli tests/fixtures render no-packages
assert_eq "1" "$RC" "缺 packages.config 时 render 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-packages/packages.config" "缺文件的错误信息必须包含缺失文件的路径"

#---------------- 8. 空设备清单：只输出三份 config，仍然成功 ----------------
run_cli tests/fixtures render empty-devices
assert_eq "0" "$RC" "devices.txt 为空时 render 仍应退出 0"
assert_eq "" "$(printf '%s\n' "$OUT" | grep '^CONFIG_TARGET_DEVICE_' || true)" \
	"空清单时不应输出任何设备声明"

#---------------- 8b. devices.txt 完全不存在：声明不完整，阻塞 ----------------
#这是本文件最要紧的一条：devices.txt 是设备的唯一真相来源，文件**不存在**意味着
#这个 target 的声明没写完。旧实现把它当成"空清单"静默放过，于是 render 退出 0、
#零设备行、stderr 空——产出一份「全绿但零设备」的固件，编译却是绿的。
#
#与第 8 条的区别必须保持：文件**存在但只有注释**是合法的「暂时不产出」声明，
#那条路径必须继续退出 0。两者不能一起改成失败。
run_cli tests/fixtures render missing-devices
assert_eq "1" "$RC" "devices.txt 不存在时 render 应当退出 1（声明不完整）"
assert_contains "$ERR" "devices.txt" "devices.txt 缺失的错误信息必须点名 devices.txt"
assert_contains "$ERR" "tests/fixtures/missing-devices/devices.txt" \
	"devices.txt 缺失的错误信息必须包含缺失文件的路径"
assert_eq "" "$OUT" "devices.txt 缺失时不应输出半份配置"

#---------------- 9. 目录不存在 / 用法错误 ----------------
run_cli tests/fixtures render no-such-target
assert_eq "1" "$RC" "target 目录不存在时 render 应当退出 1"
assert_contains "$ERR" "tests/fixtures/no-such-target" "目录不存在的错误信息必须包含目录路径"

run_cli "" render
assert_eq "2" "$RC" "render 不带 target 参数应当退出 2（用法错误）"

printf 'ok - target/render\n'
exit 0
