#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/target.sh 的 list 子命令：列出 targets/*/ 的目录名，一行一个。
#
#它是"有哪些 target"的唯一答案：CI 的矩阵、resolver 的白名单都从这里取。
#所以三件事必须成立：
#  1. **顺序稳定**：LC_ALL=C sort。不排序时顺序取决于文件系统（ext4 与 APFS 给出
#     不同的目录序），同一份仓库在两台机器上会列出两种顺序，日志与矩阵没法对照。
#  2. **只认目录**：targets/README.md 这类文件不是 target，不能被列进来。
#  3. **零参数**：list 列的是全部 target，给它一个名字就说明调用方想调别的子命令，
#     静默忽略会把它变成一个"看起来成功、其实什么也没做"的调用。
#
#夹具为什么建在 TMP 而不是 tests/fixtures/：这一层要验的是**根目录的形状**
#（创建顺序 vs 排序、根里混进普通文件、空根、根不存在），而不是某一份 target 声明。
#造在 tests/fixtures/ 里会多出几个没有 target.conf 的目录，它们看起来像坏掉的
#target，会误导后来读夹具的人。TARGETS_DIR 是仓库公开的覆盖机制，从 TMP 注入
#与真实 targets/ 走的是同一条代码路径。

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

# shellcheck source=tests/lib/cli.sh
. "$TESTS_DIR/../lib/cli.sh" || {
	printf 'not ok - 无法加载 tests/lib/cli.sh\n' >&2
	exit 1
}

#---------------- 1. 真实 targets/：两个目录，按 C 序 ----------------
run_cli "" list
assert_eq "0" "$RC" "list 应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7981' 'mt7986')" "$OUT" \
	"list 应当按 LC_ALL=C sort 的顺序输出 targets/ 下的目录名，一行一个"
assert_eq "" "$ERR" "list 成功时不应往 stderr 写东西"
#列的是裸目录名：带 targets/ 前缀会让调用方（resolver、矩阵）拿到路径而不是名字
assert_not_contains "$OUT" "targets/" "list 不得输出带 targets/ 前缀的路径"
assert_not_contains "$OUT" "README" "list 不得把 targets/README.md 当成一个 target"

#---------------- 1b. TARGETS_DIR 的两种"没给"必须等价 ----------------
#覆盖机制只有一条规则：TARGETS_DIR 有值就用它，没值就用 <仓库根>/targets。
#而"没给"在真实环境里有两种样子：变量不存在（本地直接跑），以及变量存在但为空串
#（workflow 的 env: 块把未定义的输入渲染成空串，导出的就是空的）。两者必须走到
#同一个兜底值，否则 CI 里"没传"会变成一个空路径，而本地跑却正常——这类差异只会在
#CI 上暴露。用同一个夹具根把三种情形并排比一次。
EMPTY_VAR_ROOT="$TMP/empty-var-root"
mkdir -p "$EMPTY_VAR_ROOT/solo"
run_cli "" list
UNSET_OUT=$OUT
run_script "$LIB_TARGET" "TARGETS_DIR=" -- list
assert_eq "0" "$RC" "TARGETS_DIR 为空串时 list 应当退出 0"$'\n'"$ERR"
assert_eq "$UNSET_OUT" "$OUT" \
	"TARGETS_DIR 为空串与未设置应当等价（都回落到 <仓库根>/targets）"
run_script "$LIB_TARGET" "TARGETS_DIR=$EMPTY_VAR_ROOT" -- list
assert_eq "solo" "$OUT" \
	"TARGETS_DIR 有值时应当用它（覆盖机制只有这一条规则）"

#---------------- 2. 顺序与创建顺序无关，且只认目录 ----------------
#创建顺序刻意与 C 序相反；大小写混排用来把 LC_ALL=C 与语言环境排序区分开
#（en_US 下 alpha 在 Beta 之前，C 序下大写字母在前）。
LIST_ROOT="$TMP/list-root"
mkdir -p "$LIST_ROOT/zeta" "$LIST_ROOT/alpha" "$LIST_ROOT/Beta"
#普通文件与隐藏目录都不是 target：前者是 README，后者是 .git 之类
: > "$LIST_ROOT/README.md"
mkdir -p "$LIST_ROOT/.hidden"
#target 目录内部的子目录不属于这一层：list 只看根下一级
mkdir -p "$LIST_ROOT/alpha/scripts"

run_cli "$LIST_ROOT" list
assert_eq "0" "$RC" "夹具根上 list 应当退出 0"
assert_eq "$(printf '%s\n%s\n%s' 'Beta' 'alpha' 'zeta')" "$OUT" \
	"list 应当按 LC_ALL=C sort 排序，与目录创建顺序无关"
assert_not_contains "$OUT" "README.md" "list 不得把普通文件列成 target"
assert_not_contains "$OUT" ".hidden" "list 不得把隐藏目录列成 target"
assert_not_contains "$OUT" "scripts" "list 只列根下一级，不得递归进 target 内部"

#---------------- 3. 空根：没有 target 不是错误，退出 0、输出空 ----------------
EMPTY_ROOT="$TMP/empty-root"
mkdir -p "$EMPTY_ROOT"
run_cli "$EMPTY_ROOT" list
assert_eq "0" "$RC" "根目录为空时 list 应当退出 0（由调用方决定空清单算不算问题）"
assert_eq "" "$OUT" "根目录为空时 list 不应输出任何内容"
assert_eq "" "$ERR" "根目录为空时 list 不应往 stderr 写东西"

#---------------- 4. 根不存在：前置条件不成立，退出 1 ----------------
#这里不能退化成"空清单 + 0"：targets/ 整个丢了与"一个 target 都没有"是两件事，
#前者是仓库坏了，后者是合法的中间状态。混为一谈会让 CI 拿着一张空矩阵去跑，
#然后以"没有需要编译的目标"的样子全绿结束。
run_cli "$TMP/no-such-root" list
assert_eq "1" "$RC" "根目录不存在时 list 应当退出 1"
assert_contains "$ERR" "$TMP/no-such-root" "根目录不存在时错误信息必须包含该路径"
assert_eq "" "$OUT" "根目录不存在时不应输出任何内容"

#---------------- 5. 用法错误：退出码 2 ----------------
#list 不接受 <target>：它列的是全部。静默忽略参数会让
#`list mt7981` 看起来"查了 mt7981"，实际列出了全部——调用方据此做判断就会错。
run_cli "" list mt7981
assert_eq "2" "$RC" "list 带参数应当退出 2（用法错误）"
assert_eq "" "$OUT" "用法错误时不应输出 target 清单"

run_cli "" list --all
assert_eq "2" "$RC" "list 带未知选项应当退出 2（用法错误）"

printf 'ok - target/list\n'
exit 0
