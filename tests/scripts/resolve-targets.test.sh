#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#.github/scripts/resolve-targets.sh 的契约测试。
#
#这个脚本是"人写的选择串"与"CI 矩阵"之间唯一的翻译层，所以失败路径比成功路径重要：
#  1. 留空 → 全部 target（与现在全编的行为一致，定时触发不受影响）
#  2. 逗号或空格分隔，去重，**保持输入顺序**（矩阵顺序决定日志顺序与并发顺序）
#  3. 名字必须在 `lib/target.sh list` 里，否则点名报错、退出 1、不产出半份 JSON
#  4. 解析结果为空 → 报错退出 1。`fromJSON('[]')` 的矩阵报错只会在 GitHub 的
#     表达式求值里冒出来，指向的是 workflow 而不是用户的输入，必须挡在前面。
#  5. 用法错误退出 2；`::error::` 只在 GITHUB_ACTIONS 有值时输出
#
#白名单不写死：脚本必须真的去问 `lib/target.sh list`，否则 `targets/` 新增目录后
#还要回来改一次脚本——那正是本议题要消灭的"名单抄两份"。
#测试通过 TARGETS_DIR 注入一个形状不同的根来证明这一点。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/../lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

RESOLVER="$REPO_ROOT/.github/scripts/resolve-targets.sh"
if [ ! -f "$RESOLVER" ]; then
	printf 'not ok - .github/scripts/resolve-targets.sh 不存在\n' >&2
	exit 1
fi
if ! command -v jq > /dev/null 2>&1; then
	printf 'not ok - 需要 jq 才能校验 resolver 的输出（runner 上保证有）\n' >&2
	exit 1
fi

cd "$REPO_ROOT" || exit 1

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

RC=0
OUT=""
ERR=""

#run_resolver <环境...> -- <参数...>
#不包成 $( ) 取退出码：那样拿到的是命令替换的退出码，永远是 0。
#`--` 之前是 env 赋值（TARGETS_DIR=...、GITHUB_ACTIONS=1），之后是脚本参数。
run_resolver() {
	local envs=""
	while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
		envs="$envs $1"
		shift
	done
	if [ "$#" -gt 0 ]; then
		shift
	fi

	RC=0
	if [ -n "$envs" ]; then
		# shellcheck disable=SC2086
		env $envs bash "$RESOLVER" "$@" > "$TMP/stdout" 2> "$TMP/stderr" || RC=$?
	else
		bash "$RESOLVER" "$@" > "$TMP/stdout" 2> "$TMP/stderr" || RC=$?
	fi
	OUT=$(cat "$TMP/stdout")
	ERR=$(cat "$TMP/stderr")
}

#jq_names <JSON>：把数组摊成一行一个名字，便于与字面量比较。
jq_names() {
	printf '%s' "${1:-}" | jq -r '.[]' 2> /dev/null || true
}

#---------------- 0. 输出必须是合法 JSON 数组 ----------------
#先钉住"形状"再谈内容：不是数组的话，`fromJSON` 在矩阵里会以另一种方式炸掉，
#而那时的报错指向 workflow 表达式，看不出是 resolver 的锅。
run_resolver "" --
assert_eq "0" "$RC" "空选择串应当退出 0"$'\n'"$ERR"
assert_eq "array" "$(printf '%s' "$OUT" | jq -r 'type' 2> /dev/null || printf 'not-json')" \
	"resolver 的输出必须是 JSON 数组"
assert_eq "" "$ERR" "成功时不应往 stderr 写东西"
assert_not_contains "$OUT" "::error::" "成功时不应发出 ::error::"
assert_not_contains "$OUT" "::warning::" "成功时不应发出 ::warning::"

#单行输出：workflow 用 `>> "$GITHUB_OUTPUT"` 写多行值时要加 heredoc 分隔符，
#一行 JSON 让调用点保持最简单的那种写法。
assert_eq "1" "$(printf '%s\n' "$OUT" | grep -c . || true)" "resolver 的输出应当只有一行"

#---------------- 1. 留空 → 全部，顺序为 list 的顺序 ----------------
run_resolver "" --
assert_eq "0" "$RC" "空选择串应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7981' 'mt7986')" "$(jq_names "$OUT")" \
	"留空应当解析成全部 target，顺序与 lib/target.sh list 一致"

#不给参数与给空串是同一件事：workflow 里 `${{inputs.TARGETS}}` 未填时渲染成空串，
#但本地手跑时更自然的写法是干脆不传。
run_resolver "" 
assert_eq "0" "$RC" "不传参数应当退出 0（等价于留空）"
assert_eq "$(printf '%s\n%s' 'mt7981' 'mt7986')" "$(jq_names "$OUT")" \
	"不传参数应当解析成全部 target"

#---------------- 2. 单个名字 → 只编那一个 ----------------
run_resolver "" -- mt7986
assert_eq "0" "$RC" "选择单个 target 应当退出 0"
assert_eq "mt7986" "$(jq_names "$OUT")" "选择 mt7986 应当只解析出 mt7986"

#---------------- 3. 逗号/空格分隔，去重，保持输入顺序 ----------------
#顺序必须**按输入**而不是按 list：矩阵顺序决定日志里 job 的排列，
#把 mt7986 写在前面的人期望先看到 mt7986。
run_resolver "" -- "mt7986,mt7981"
assert_eq "0" "$RC" "逗号分隔应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7986' 'mt7981')" "$(jq_names "$OUT")" \
	"逗号分隔应当保持输入顺序（不是 list 的顺序）"

run_resolver "" -- "mt7981 mt7986"
assert_eq "0" "$RC" "空格分隔应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7981' 'mt7986')" "$(jq_names "$OUT")" \
	"空格分隔应当解析出两个 target"

#去重：重复的名字只出现一次。不去重时矩阵会出现同名 job，日志与缓存键都会撞。
run_resolver "" -- "mt7986,mt7981 mt7986"
assert_eq "0" "$RC" "含重复项的选择串应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7986' 'mt7981')" "$(jq_names "$OUT")" \
	"重复的名字应当去重，且保留首次出现的位置"

#混合分隔符与多余空白：逗号两侧的空格、连续空格、首尾空白都不该造出空名字
run_resolver "" -- "  mt7981 , mt7986  "
assert_eq "0" "$RC" "带多余空白的逗号分隔应当退出 0"
assert_eq "$(printf '%s\n%s' 'mt7981' 'mt7986')" "$(jq_names "$OUT")" \
	"多余空白与逗号两侧空格不应造出空名字"

#---------------- 4. 不存在 → 退出 1，点名，且不产出半份 JSON ----------------
run_resolver "" -- mt7988
assert_eq "1" "$RC" "选择不存在的 target 应当退出 1"
assert_contains "$ERR" "mt7988" "不存在的名字必须在错误信息里被点名"
assert_eq "" "$OUT" "失败时不应往 stdout 输出 JSON（否则矩阵会拿到半份清单）"

#一个合法名混一个非法名：整体失败，不能"把能认的编了、把不认的悄悄丢掉"。
#静默丢弃会让一次手滑变成一次"少编了一个 target"的绿色运行。
run_resolver "" -- "mt7981,mt7988"
assert_eq "1" "$RC" "合法名与非法名混选时应当退出 1"
assert_contains "$ERR" "mt7988" "混合选择失败时仍必须点名那个非法名"
assert_eq "" "$OUT" "混合选择失败时不应输出半份 JSON"

#多个非法名一次报全：只报第一个的话，改一个跑一次，几次才能改完。
run_resolver "" -- "mt7988,mt7999"
assert_eq "1" "$RC" "多个非法名应当退出 1"
assert_contains "$ERR" "mt7988" "多个非法名应当全部点名（mt7988）"
assert_contains "$ERR" "mt7999" "多个非法名应当全部点名（mt7999）"

#前缀不是匹配：mt798 是 mt7981 的前缀，但它不是任何 target 的名字。
#按子串/前缀匹配的实现会把它悄悄展开成 mt7981，从而编出一台用户没要的机器。
run_resolver "" -- mt798
assert_eq "1" "$RC" "target 名的前缀不应当被当成合法名字"

#---------------- 5. 解析结果为空 → 退出 1 ----------------
#只有分隔符的选择串不是"留空"：用户表达了"我要选一些东西"，但一个名字都没给出。
#如果把它当成留空，一次手滑就会变成全量编译。
run_resolver "" -- ","
assert_eq "1" "$RC" "只有逗号的选择串应当退出 1（解析结果为空）"
assert_eq "" "$OUT" "解析结果为空时不应输出 JSON"
assert_contains "$ERR" "为空" "解析结果为空时错误信息应当说明这件事"

run_resolver "" -- "   "
assert_eq "1" "$RC" "只有空白的选择串应当退出 1（解析结果为空）"

#而根目录里一个 target 都没有时，留空同样解析为空 —— 也要报错，
#否则 CI 会拿一张空矩阵跑完，以"没有要编译的目标"的样子全绿。
EMPTY_ROOT="$TMP/empty-root"
mkdir -p "$EMPTY_ROOT"
run_resolver "TARGETS_DIR=$EMPTY_ROOT" --
assert_eq "1" "$RC" "根目录下没有任何 target 时应当退出 1"
assert_contains "$ERR" "为空" "没有任何 target 时错误信息应当说明解析结果为空"

#---------------- 6. 白名单来自 lib/target.sh list，不写死 ----------------
#形状与真实 targets/ 不同的夹具根：能列出 beta/alpha（且按 C 序），
#就证明脚本真的去问了 list，而不是内置了 mt7981/mt7986。
LIST_ROOT="$TMP/list-root"
mkdir -p "$LIST_ROOT/beta" "$LIST_ROOT/alpha"
run_resolver "TARGETS_DIR=$LIST_ROOT" -- alpha
assert_eq "0" "$RC" "夹具根上的合法名字应当退出 0"$'\n'"$ERR"
assert_eq "alpha" "$(jq_names "$OUT")" "夹具根上的合法名字应当被接受"
run_resolver "TARGETS_DIR=$LIST_ROOT" -- mt7981
assert_eq "1" "$RC" "真实 targets/ 里的名字在夹具根上应当被拒绝（白名单是动态的）"

run_resolver "TARGETS_DIR=$LIST_ROOT" --
assert_eq "0" "$RC" "夹具根留空应当退出 0"
assert_eq "$(printf '%s\n%s' 'alpha' 'beta')" "$(jq_names "$OUT")" \
	"夹具根留空应当列出它的全部 target，按 LC_ALL=C sort"

#根目录不存在：不能退化成"空清单 + 0"，那会让 CI 拿空矩阵全绿通过
run_resolver "TARGETS_DIR=$TMP/no-such-root" --
assert_eq "1" "$RC" "target 根目录不存在时应当退出 1"
assert_eq "" "$OUT" "target 根目录不存在时不应输出 JSON"

#---------------- 7. GITHUB_ACTIONS 有值时才发 ::error:: ----------------
#注解走 stdout：GitHub Actions 只从 stdout 收集注解（与本仓库 lib/target.sh 的约定一致）。
#但它是**条件**输出：本地手跑时 `::error::` 只是噪音，会混进 grep 结果里。
run_resolver "" -- mt7988
assert_eq "1" "$RC" "本地跑时非法名字仍然退出 1"
assert_not_contains "$OUT" "::error::" "GITHUB_ACTIONS 未设置时不应输出 ::error::"
assert_contains "$ERR" "mt7988" "GITHUB_ACTIONS 未设置时错误信息仍然要写 stderr"

run_resolver "GITHUB_ACTIONS=true" -- mt7988
assert_eq "1" "$RC" "Actions 里非法名字应当退出 1"
assert_contains "$OUT" "::error::" "GITHUB_ACTIONS 有值时必须发出 ::error::"
assert_contains "$OUT" "mt7988" "::error:: 注解必须点名那个非法名字"

#GITHUB_ACTIONS 设成空串与未设置等价（workflow 里未定义的变量展开成空串）
run_resolver "GITHUB_ACTIONS=" -- mt7988
assert_not_contains "$OUT" "::error::" "GITHUB_ACTIONS 为空串时不应输出 ::error::"

#解析结果为空的报错同样要有注解：这是"用户填错了"里最常见的一种
run_resolver "GITHUB_ACTIONS=true" -- ","
assert_eq "1" "$RC" "Actions 里解析结果为空应当退出 1"
assert_contains "$OUT" "::error::" "解析结果为空时也必须发出 ::error::"

#---------------- 8. 用法错误：退出码 2 ----------------
#用法错误与"选择串内容不对"必须区分开：前者是调用点写错了，后者是用户填错了。
run_resolver "" -- mt7981 mt7986
assert_eq "2" "$RC" "给两个选择串参数应当退出 2（用法错误）"
assert_eq "" "$OUT" "用法错误时不应输出 JSON"

run_resolver "" -- --all
assert_eq "2" "$RC" "未知选项应当退出 2（用法错误）"
assert_contains "$ERR" "--all" "未知选项的错误信息应当点名该选项"

#`--` 之后一律当位置参数：名字本身以短横线开头时（或者调用点用变量拼接参数、
#拼出了空串以外的怪东西时），它是唯一能把值传进来的写法，不该被当成选项拒掉。
run_resolver "" -- -- mt7981
assert_eq "0" "$RC" '-- 之后的选择串应当被当作位置参数'"$ERR"
assert_eq "mt7981" "$(jq_names "$OUT")" '-- 之后的选择串应当正常解析'

#---------------- 8b. 失败时 stdout 必须干净 ----------------
#把每一个失败分支的 stdout 都验一遍：workflow 里的写法是
#`targets=$(bash resolve-targets.sh "$INPUT")`，只要脚本往 stdout 吐了半行，
#矩阵就会拿到一个"看起来像 JSON"的东西，而真正的错误反而被这行噪音盖住。
#GITHUB_ACTIONS 有值时 ::error:: 走 stdout，所以这一条只在本地环境成立——
#也正因为如此，注解不能替代退出码。
for bad in "mt7988" "mt7981,mt7988" "," "   " "mt798"; do
	run_resolver "" -- "$bad"
	assert_eq "1" "$RC" "选择串 [$bad] 应当退出 1"
	assert_eq "" "$OUT" "选择串 [$bad] 失败时 stdout 必须为空"
	if [ -z "$ERR" ]; then
		printf '# 断言失败：选择串 [%s] 失败时必须有 stderr 说明原因\n' "$bad" >&2
		exit 1
	fi
done

#---------------- 9. 脚本自身的形状 ----------------
#与 .github/scripts/ 下其它脚本一致：bash 起头、SPDX 头、set -euo pipefail。
#这几条是风格契约，不是功能；但缺了 set -u 的脚本在 CI 里会把拼写错误读成空串。
head -n 1 "$RESOLVER" | grep -qx '#!/bin/bash' || {
	printf '# 断言失败：resolve-targets.sh 应当以 #!/bin/bash 起头\n' >&2
	exit 1
}
grep -q 'SPDX-License-Identifier: MIT' "$RESOLVER" || {
	printf '# 断言失败：resolve-targets.sh 应当带 SPDX 许可证头\n' >&2
	exit 1
}
grep -q '^set -euo pipefail$' "$RESOLVER" || {
	printf '# 断言失败：resolve-targets.sh 应当 set -euo pipefail\n' >&2
	exit 1
}
#只能调 list：`check` 是本地自查入口，接进 CI 会让一次源码库改名阻塞整次发布
#（tests/docs/docs.test.sh 对 .github/ 有同样的检查，这里在脚本层面再钉一次）。
if grep -q 'target\.sh" check\|target\.sh check' "$RESOLVER"; then
	printf '# 断言失败：resolve-targets.sh 不得调用 lib/target.sh 的本地自查子命令\n' >&2
	exit 1
fi

printf 'ok - scripts/resolve-targets\n'
exit 0
