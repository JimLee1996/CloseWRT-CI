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
#
#关于 jq：输出是**逐字节**比对的字面量，不用任何解析器。这比"用 jq 读回来再看名字"
#更严（连空格、逗号、转义都钉住了），也让本用例与 `tests/run.sh` 的"不依赖任何外部包"
#保持一致：本地没装 jq 的人跑 `bash tests/run.sh` 不该看到红。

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

cd "$REPO_ROOT" || exit 1

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

RC=0
OUT=""
ERR=""

#调用脚手架来自 tests/lib/cli.sh（与 tests/target/* 共用一份）：
#run_script <脚本> [VAR=VALUE ...] -- <参数...>，结束后设置 RC / OUT / ERR。
#不再逐文件复制一段 `env $envs` 的调用代码——那正是 cli.sh 抽出来要消灭的重复，
#而它偏偏是最容易随调用约定变化而需要改的一处。
# shellcheck source=tests/lib/cli.sh
. "$TESTS_DIR/../lib/cli.sh" || {
	printf 'not ok - 无法加载 tests/lib/cli.sh\n' >&2
	exit 1
}

#---------------- 0. 输出必须是一行紧凑 JSON 数组 ----------------
#先钉住"形状"再谈内容：不是数组的话，`fromJSON` 在矩阵里会以另一种方式炸掉，
#而那时的报错指向 workflow 表达式，看不出是 resolver 的锅。
#期望值是**逐字节**的字面量：空格、引号、逗号都被钉住，比"解析回来再看名字"更严。
run_script "$RESOLVER" --
assert_eq "0" "$RC" "空选择串应当退出 0"$'\n'"$ERR"
assert_eq '["mt7981","mt7986"]' "$OUT" \
	"resolver 的输出必须是 JSON 数组（留空 → 全部，按 list 顺序）"
assert_eq "" "$ERR" "成功时不应往 stderr 写东西"
assert_not_contains "$OUT" "::error::" "成功时不应发出 ::error::"
assert_not_contains "$OUT" "::warning::" "成功时不应发出 ::warning::"

#单行输出：workflow 用 `>> "$GITHUB_OUTPUT"` 写多行值时要加 heredoc 分隔符，
#一行 JSON 让调用点保持最简单的那种写法。
assert_eq "1" "$(printf '%s\n' "$OUT" | grep -c . || true)" "resolver 的输出应当只有一行"

#---------------- 1. 留空 → 全部，顺序为 list 的顺序 ----------------
run_script "$RESOLVER" --
assert_eq "0" "$RC" "空选择串应当退出 0"
assert_eq '["mt7981","mt7986"]' "$OUT" \
	"留空应当解析成全部 target，顺序与 lib/target.sh list 一致"

#不给参数与给空串是同一件事：workflow 里 `${{inputs.TARGETS}}` 未填时渲染成空串，
#但本地手跑时更自然的写法是干脆不传。
run_script "$RESOLVER" -- ""
assert_eq "0" "$RC" "不传参数应当退出 0（等价于留空）"
assert_eq '["mt7981","mt7986"]' "$OUT" "不传参数应当解析成全部 target"

#---------------- 2. 单个名字 → 只编那一个 ----------------
run_script "$RESOLVER" -- mt7986
assert_eq "0" "$RC" "选择单个 target 应当退出 0"
assert_eq '["mt7986"]' "$OUT" "选择 mt7986 应当只解析出 mt7986"

#---------------- 3. 逗号/空格分隔，去重，保持输入顺序 ----------------
#顺序必须**按输入**而不是按 list：矩阵顺序决定日志里 job 的排列，
#把 mt7986 写在前面的人期望先看到 mt7986。
run_script "$RESOLVER" -- "mt7986,mt7981"
assert_eq "0" "$RC" "逗号分隔应当退出 0"
assert_eq '["mt7986","mt7981"]' "$OUT" \
	"逗号分隔应当保持输入顺序（不是 list 的顺序）"

run_script "$RESOLVER" -- "mt7981 mt7986"
assert_eq "0" "$RC" "空格分隔应当退出 0"
assert_eq '["mt7981","mt7986"]' "$OUT" "空格分隔应当解析出两个 target"

#去重：重复的名字只出现一次。不去重时矩阵会出现同名 job，日志与缓存键都会撞。
run_script "$RESOLVER" -- "mt7986,mt7981 mt7986"
assert_eq "0" "$RC" "含重复项的选择串应当退出 0"
assert_eq '["mt7986","mt7981"]' "$OUT" \
	"重复的名字应当去重，且保留首次出现的位置"

#混合分隔符与多余空白：逗号两侧的空格、连续空格、首尾空白都不该造出空名字
run_script "$RESOLVER" -- "  mt7981 , mt7986  "
assert_eq "0" "$RC" "带多余空白的逗号分隔应当退出 0"
assert_eq '["mt7981","mt7986"]' "$OUT" \
	"多余空白与逗号两侧空格不应造出空名字"

#---------------- 4. 不存在 → 退出 1，点名，且不产出半份 JSON ----------------
run_script "$RESOLVER" -- mt7988
assert_eq "1" "$RC" "选择不存在的 target 应当退出 1"
assert_contains "$ERR" "mt7988" "不存在的名字必须在错误信息里被点名"
assert_eq "" "$OUT" "失败时不应往 stdout 输出 JSON（否则矩阵会拿到半份清单）"

#一个合法名混一个非法名：整体失败，不能"把能认的编了、把不认的悄悄丢掉"。
#静默丢弃会让一次手滑变成一次"少编了一个 target"的绿色运行。
run_script "$RESOLVER" -- "mt7981,mt7988"
assert_eq "1" "$RC" "合法名与非法名混选时应当退出 1"
assert_contains "$ERR" "mt7988" "混合选择失败时仍必须点名那个非法名"
assert_eq "" "$OUT" "混合选择失败时不应输出半份 JSON"

#多个非法名一次报全：只报第一个的话，改一个跑一次，几次才能改完。
run_script "$RESOLVER" -- "mt7988,mt7999"
assert_eq "1" "$RC" "多个非法名应当退出 1"
assert_contains "$ERR" "mt7988" "多个非法名应当全部点名（mt7988）"
assert_contains "$ERR" "mt7999" "多个非法名应当全部点名（mt7999）"

#前缀不是匹配：mt798 是 mt7981 的前缀，但它不是任何 target 的名字。
#按子串/前缀匹配的实现会把它悄悄展开成 mt7981，从而编出一台用户没要的机器。
run_script "$RESOLVER" -- mt798
assert_eq "1" "$RC" "target 名的前缀不应当被当成合法名字"

#---------------- 5. 解析结果为空 → 退出 1 ----------------
#只有分隔符的选择串不是"留空"：用户表达了"我要选一些东西"，但一个名字都没给出。
#如果把它当成留空，一次手滑就会变成全量编译。
run_script "$RESOLVER" -- ","
assert_eq "1" "$RC" "只有逗号的选择串应当退出 1（解析结果为空）"
assert_eq "" "$OUT" "解析结果为空时不应输出 JSON"
assert_contains "$ERR" "为空" "解析结果为空时错误信息应当说明这件事"

run_script "$RESOLVER" -- "   "
assert_eq "1" "$RC" "只有空白的选择串应当退出 1（解析结果为空）"

#而根目录里一个 target 都没有时，留空同样解析为空 —— 也要报错，
#否则 CI 会拿一张空矩阵跑完，以"没有要编译的目标"的样子全绿。
EMPTY_ROOT="$TMP/empty-root"
mkdir -p "$EMPTY_ROOT"
run_script "$RESOLVER" "TARGETS_DIR=$EMPTY_ROOT" --
assert_eq "1" "$RC" "根目录下没有任何 target 时应当退出 1"
assert_contains "$ERR" "为空" "没有任何 target 时错误信息应当说明解析结果为空"

#---------------- 6. 白名单来自 lib/target.sh list，不写死 ----------------
#形状与真实 targets/ 不同的夹具根：能列出 beta/alpha（且按 C 序），
#就证明脚本真的去问了 list，而不是内置了 mt7981/mt7986。
LIST_ROOT="$TMP/list-root"
mkdir -p "$LIST_ROOT/beta" "$LIST_ROOT/alpha"
run_script "$RESOLVER" "TARGETS_DIR=$LIST_ROOT" -- alpha
assert_eq "0" "$RC" "夹具根上的合法名字应当退出 0"$'\n'"$ERR"
assert_eq '["alpha"]' "$OUT" "夹具根上的合法名字应当被接受"
run_script "$RESOLVER" "TARGETS_DIR=$LIST_ROOT" -- mt7981
assert_eq "1" "$RC" "真实 targets/ 里的名字在夹具根上应当被拒绝（白名单是动态的）"

run_script "$RESOLVER" "TARGETS_DIR=$LIST_ROOT" --
assert_eq "0" "$RC" "夹具根留空应当退出 0"
assert_eq '["alpha","beta"]' "$OUT" \
	"夹具根留空应当列出它的全部 target，按 LC_ALL=C sort"

#根目录不存在：不能退化成"空清单 + 0"，那会让 CI 拿空矩阵全绿通过
run_script "$RESOLVER" "TARGETS_DIR=$TMP/no-such-root" --
assert_eq "1" "$RC" "target 根目录不存在时应当退出 1"
assert_eq "" "$OUT" "target 根目录不存在时不应输出 JSON"

#---------------- 6b. 名字里的引号、反斜杠、控制字符必须转义 ----------------
#名字来自目录名，而目录名可以含 `"`、`\` 与控制字符。不转义就会拼出坏 JSON：
#`fromJSON` 在矩阵求值阶段炸掉，报错指向 workflow 表达式，看不出是某个目录名的问题。
#期望值是逐字节的字面量，转义规则（`\\`、`\"`、`\uXXXX`）由 JSON 规范给定，
#不是"照着实现的输出抄一份"。
ODD_ROOT="$TMP/odd-root"
mkdir -p "$ODD_ROOT/back\\slash" "$ODD_ROOT/we\"ird" "$ODD_ROOT/ctl"$'\001'"name"
run_script "$RESOLVER" "TARGETS_DIR=$ODD_ROOT" --
assert_eq "0" "$RC" "名字里含引号/反斜杠/控制字符时仍应退出 0"$'\n'"$ERR"
assert_eq '["back\\slash","ctl\u0001name","we\"ird"]' "$OUT" \
	"名字里的引号、反斜杠与控制字符必须按 JSON 规范转义"

#---------------- 7. GITHUB_ACTIONS 有值时才发 ::error:: ----------------
#注解走 stdout：GitHub Actions 只从 stdout 收集注解（与本仓库 lib/target.sh 的约定一致）。
#但它是**条件**输出：本地手跑时 `::error::` 只是噪音，会混进 grep 结果里。
run_script "$RESOLVER" -- mt7988
assert_eq "1" "$RC" "本地跑时非法名字仍然退出 1"
assert_not_contains "$OUT" "::error::" "GITHUB_ACTIONS 未设置时不应输出 ::error::"
assert_contains "$ERR" "mt7988" "GITHUB_ACTIONS 未设置时错误信息仍然要写 stderr"

run_script "$RESOLVER" "GITHUB_ACTIONS=true" -- mt7988
assert_eq "1" "$RC" "Actions 里非法名字应当退出 1"
assert_contains "$OUT" "::error::" "GITHUB_ACTIONS 有值时必须发出 ::error::"
assert_contains "$OUT" "mt7988" "::error:: 注解必须点名那个非法名字"

#GITHUB_ACTIONS 设成空串与未设置等价（workflow 里未定义的变量展开成空串）
run_script "$RESOLVER" "GITHUB_ACTIONS=" -- mt7988
assert_not_contains "$OUT" "::error::" "GITHUB_ACTIONS 为空串时不应输出 ::error::"

#解析结果为空的报错同样要有注解：这是"用户填错了"里最常见的一种
run_script "$RESOLVER" "GITHUB_ACTIONS=true" -- ","
assert_eq "1" "$RC" "Actions 里解析结果为空应当退出 1"
assert_contains "$OUT" "::error::" "解析结果为空时也必须发出 ::error::"

#---------------- 8. 用法错误：退出码 2 ----------------
#用法错误与"选择串内容不对"必须区分开：前者是调用点写错了，后者是用户填错了。
run_script "$RESOLVER" -- mt7981 mt7986
assert_eq "2" "$RC" "给两个选择串参数应当退出 2（用法错误）"
assert_eq "" "$OUT" "用法错误时不应输出 JSON"

run_script "$RESOLVER" -- --all
assert_eq "2" "$RC" "未知选项应当退出 2（用法错误）"
assert_contains "$ERR" "--all" "未知选项的错误信息应当点名该选项"

#`--` 分隔符曾经被支持过（让以短横线开头的名字能传进来），但规格没要求它，
#`targets/` 下也不可能出现以 - 开头的目录名。现在它落进同一条未知选项分支：
#留着这个钩子只会让下一个人以为它承担着什么契约。
run_script "$RESOLVER" -- --
assert_eq "2" "$RC" '`--` 不再被当作分隔符，应当按未知选项退出 2'
assert_eq "" "$OUT" '`--` 不应输出 JSON'

#---------------- 8b. 失败时 stdout 必须干净 ----------------
#把每一个失败分支的 stdout 都验一遍：workflow 里的写法是
#`targets=$(bash resolve-targets.sh "$INPUT")`，只要脚本往 stdout 吐了半行，
#矩阵就会拿到一个"看起来像 JSON"的东西，而真正的错误反而被这行噪音盖住。
#GITHUB_ACTIONS 有值时 ::error:: 走 stdout，所以这一条只在本地环境成立——
#也正因为如此，注解不能替代退出码。
for bad in "mt7988" "mt7981,mt7988" "," "   " "mt798"; do
	run_script "$RESOLVER" -- "$bad"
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
#拼 JSON 只能用 bash 自己：tests/run.sh 的承诺是"不依赖 bats / shellcheck / 任何外部包"。
#这一条是文本层面的兜底，真正会红的在下面 9b（PATH 里放一个一调用就失败的 jq）。
#查之前先用 code_only 去掉注释：本脚本的注释里就要解释"为什么不用 jq"，
#直接 grep 全文会被自己的注释撞响——那是误报，不是发现。
# shellcheck source=tests/lib/shell.sh
. "$TESTS_DIR/../lib/shell.sh" || {
	printf 'not ok - 无法加载 tests/lib/shell.sh\n' >&2
	exit 1
}
if code_only < "$RESOLVER" | grep -q 'jq'; then
	printf '# 断言失败：resolve-targets.sh 不得依赖 jq（测试入口承诺不依赖任何外部包）\n' >&2
	exit 1
fi

#---------------- 9b. 没有 jq 也必须能跑 ----------------
#PATH 最前面放一个假的 jq：它一被调用就退出 127。于是"脚本偷偷用 jq"会立刻变成
#一条失败的断言，而不是换一台没装 jq 的机器才暴露（那正是本地跑测试时最气人的红）。
NO_JQ_BIN="$TMP/no-jq-bin"
mkdir -p "$NO_JQ_BIN"
cat > "$NO_JQ_BIN/jq" <<'STUB_JQ'
#!/bin/bash
printf 'jq 不应被调用：resolver 必须用纯 bash 拼 JSON\n' >&2
exit 127
STUB_JQ
chmod +x "$NO_JQ_BIN/jq"
run_script "$RESOLVER" "PATH=$NO_JQ_BIN:$PATH" --
assert_eq "0" "$RC" "PATH 里没有可用的 jq 时仍应退出 0"$'\n'"$ERR"
assert_eq '["mt7981","mt7986"]' "$OUT" \
	"PATH 里没有可用的 jq 时输出应当与平时逐字节相同"
assert_eq "" "$ERR" "PATH 里没有可用的 jq 时不应往 stderr 写东西"

printf 'ok - scripts/resolve-targets\n'
exit 0
