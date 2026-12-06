#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#workflow 的文本契约测试。
#
#为什么不测"构建成功"：那需要 GitHub runner、网络与 20 分钟以上编译，本地无法断言。
#能测的是 workflow 与仓库其余部分之间的契约——它读哪个文件、调哪个命令、把哪些变量
#写进环境、以及那些曾经让错误看起来是绿色的分支是否真的没了。
#
#测试手法有两种，各用在该用的地方：
#  1. **真的跑一遍 step**：`Initialization Values` 是纯 shell（读 target.conf、拼缓存前缀、
#     写 $GITHUB_ENV），可以在本地用桩环境执行，于是"声明缺失必须阻塞""不一致只告警"
#     这两条可以直接断言退出码与输出，而不是断言某行代码存在。
#  2. **文本断言**：涉及 `make defconfig`、克隆源码、发布产物的 step 无法本地执行，
#     只断言它们的**结构契约**（顺序、重定向方式、不再出现的旧分支）。
#
#关于 macOS：本测试在 GNU bash 3.2 下跑，不使用关联数组 / mapfile / grep -P。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/../lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

WORKFLOWS="$REPO_ROOT/.github/workflows"
CORE="$WORKFLOWS/WRT-CORE.yml"
ALL="$WORKFLOWS/CWRT-ALL.yml"
TEST_WF="$WORKFLOWS/WRT-TEST.yml"

for file in "$CORE" "$ALL" "$TEST_WF"; do
	if [ ! -f "$file" ]; then
		printf 'not ok - %s 不存在\n' "${file#"$REPO_ROOT"/}" >&2
		exit 1
	fi
done

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

#extract_run_block <workflow 文件> <step 名>
#打印该 step 的 `run: |` 块正文，已去掉 YAML 的块缩进（10 个空格）。
#找不到该 step 或该 step 没有 run 块时打印空串。
extract_run_block() {
	local file=$1
	local want=$2
	awk -v want="$want" '
		$0 ~ /^[[:space:]]*- name:/ {
			if (found || inrun) { exit }
			if ($0 ~ ("^[[:space:]]*- name:[[:space:]]*" want "[[:space:]]*$")) { found = 1 }
			next
		}
		found && /^[[:space:]]*run:[[:space:]]*\|[[:space:]]*$/ { inrun = 1; next }
		inrun {
			if ($0 ~ /^[[:space:]]*$/) { print ""; next }
			if ($0 !~ /^          /) { exit }
			sub(/^          /, "")
			print
		}
	' "$file"
}

#extract_job <workflow 文件> <job id>
#打印 `  <id>:` 到下一个同级 job 之间的正文（含 job 头那一行）。
#放在这里而不是第一次用到的地方：下面的 extract_needs 与好几段断言都靠它，
#定义在中途会让"它到底适用于哪些文件"变得靠猜。
extract_job() {
	awk -v id="$2" '
		$0 == "  " id ":" { found = 1; print; next }
		found && /^  [A-Za-z_][A-Za-z0-9_-]*:[[:space:]]*$/ { exit }
		found { print }
	' "$1"
}

#extract_needs：从 **stdin** 读一个 job 的正文，打印它的 needs 块。
#needs 决定"上游失败时这个 job 会不会启动"，所以它在两处都要断言（config 与 prepare）。
#两处曾经各抄一份同样的 awk——那种重复的危险不在字数，而在分叉：job 的缩进或写法一变，
#只会有一处被改到，另一处安静地返回空串，而"空串"在两个调用点都被当成"缺少 needs"
#报错，看起来像是 workflow 的问题。抽成一份，两个调用点就不会给出不同答案。
#读 stdin 而不是接 job 名：调用方手里已经有 job 正文了，再按名字取一遍等于重复解析。
extract_needs() {
	awk '
		/^    needs:/ { found = 1; print; next }
		found && /^    [A-Za-z_]+:/ { exit }
		found { print }
	'
}

#code_only 现在在 tests/lib/shell.sh 里（与 tests/docs 共用一份，取更严的写法）。
# shellcheck source=tests/lib/shell.sh
. "$TESTS_DIR/../lib/shell.sh" || {
	printf 'not ok - 无法加载 tests/lib/shell.sh\n' >&2
	exit 1
}

#---------------- 0. 提取器自检 ----------------
#提取器坏了会让后面所有断言"因为拿到空串而恰好通过"，所以先证明它拿得到东西。
INIT_BLOCK=$(extract_run_block "$CORE" "Initialization Values")
if [ -z "$INIT_BLOCK" ]; then
	printf 'not ok - 提取器没能从 WRT-CORE.yml 取出 Initialization Values 的 run 块\n' >&2
	exit 1
fi
assert_not_contains "$INIT_BLOCK" "run: |" "run 块正文不应包含 YAML 的 run: | 行"
assert_not_contains "$INIT_BLOCK" "- name:" "run 块正文不应包含下一个 step 的名字"

#---------------- 1. 变量改名（术语纠偏） ----------------
#旧语义里 WRT_TARGET=mediatek（平台）、WRT_CONFIG=MT7981（构建目标）。改名后：
#WRT_TARGET 是构建目标（mt7981），WRT_PLATFORM 是平台（mediatek）。旧名必须彻底消失——
#留下任何一处 WRT_CONFIG，都是"两个名字指同一个东西"的分叉，正是本次重构要消灭的。

#1a. 全 .github/ 范围不得再有 WRT_CONFIG（含 .github/scripts/）
if hits=$(grep -rn 'WRT_CONFIG' "$REPO_ROOT/.github" 2> /dev/null); then
	printf 'not ok - .github/ 里仍有 WRT_CONFIG 残留：\n%s\n' "$hits" >&2
	exit 1
fi

#1b. workflow_call 的输入名是 WRT_TARGET（不是 WRT_CONFIG）
grep -q '^      WRT_TARGET:$' "$CORE" || {
	printf 'not ok - WRT-CORE.yml 的 workflow_call 应当声明 WRT_TARGET 输入\n' >&2
	exit 1
}
#1c. env 块把输入透传给 shell 时同样叫 WRT_TARGET
grep -q '^  WRT_TARGET: \${{inputs\.WRT_TARGET}}$' "$CORE" || {
	printf 'not ok - WRT-CORE.yml 的 env 块应当有 WRT_TARGET: ${{inputs.WRT_TARGET}}\n' >&2
	exit 1
}

#1d. CWRT-ALL 的 TARGETS 输入：字符串，不是写死的选项列表
#choice 只能单选，且选项列表写死在文件里——用它等于把"名单抄两份"从矩阵搬进输入框。
#它还表达不了"留空"：留空=全部是本次的默认路径，必须是一个可以不填的字符串输入。
grep -q '^      TARGETS:$' "$ALL" || {
	printf 'not ok - CWRT-ALL.yml 的 workflow_dispatch 应当声明 TARGETS 输入\n' >&2
	exit 1
}
TARGETS_INPUT=$(awk '
	$0 == "      TARGETS:" { found = 1; next }
	found && $0 !~ /^        / && $0 !~ /^[[:space:]]*$/ { exit }
	found { print }
' "$ALL")
if [ -z "$TARGETS_INPUT" ]; then
	printf 'not ok - 取不到 TARGETS 输入的声明块（解析可能已失效）\n' >&2
	exit 1
fi
assert_contains "$TARGETS_INPUT" 'type: string' \
	'TARGETS 必须是字符串输入：多选与"留空=全部"都不是 choice 能表达的'
if hits=$(printf '%s\n' "$TARGETS_INPUT" | grep -n 'type: choice'); then
	printf 'not ok - TARGETS 不能用 choice（选项列表会写死在 workflow 里）：\n%s\n' "$hits" >&2
	exit 1
fi
assert_contains "$TARGETS_INPUT" 'required: false' \
	'TARGETS 必须是可选输入：留空表示全部 target'

#1d2. 输入框的说明必须交代"只有空白/逗号会被拒绝"
#resolver 的规则是：**零长度**才算留空=全部，`"   "` 与 `","` 一律报错退出 1。
#这条规则在 CI 里的唯一提示就是输入框那一行 description——填的人在网页上看到的就是它。
#说明里只写"留空=全部"时，"填几个空格算不算留空"只能靠试；而试错的代价是一次失败的
#workflow。断言措辞用"空白"与"逗号"两个关键词，而不是整句字面量：
#句式可以改，这两件事不能不说。
assert_contains "$TARGETS_INPUT" '空白' \
	'TARGETS 的说明应当指出只有空白不算留空（否则用户以为空格等于全编）'
assert_contains "$TARGETS_INPUT" '逗号' \
	'TARGETS 的说明应当指出只有逗号会被拒绝（解析结果为空即报错）'
assert_contains "$TARGETS_INPUT" '留空=全部' \
	'TARGETS 的说明仍须保留"留空=全部"这条主用法'

#1e. 矩阵来自 prepare 的解析结果，不再是写死的行
#写死一行矩阵就是又抄了一份 target 名单：targets/ 新增目录后必须回来改文件，
#漏改时 CI 全绿、新 target 静默不编——这正是本议题要消灭的失败模式。
#所以这里不只断言"有 prepare 这个词"，而是钉住矩阵的取值表达式，
#并反过来证明文件里**没有任何一个** target 名。
CONFIG_JOB=$(extract_job "$ALL" config)
if [ -z "$CONFIG_JOB" ]; then
	printf 'not ok - 提取器没能从 CWRT-ALL.yml 取出 config job\n' >&2
	exit 1
fi
assert_contains "$CONFIG_JOB" 'WRT-CORE.yml' \
	'config job 应当调用 WRT-CORE.yml（提取器自检：取到的确实是 config job）'
assert_contains "$CONFIG_JOB" 'TARGET: ${{fromJSON(needs.prepare.outputs.targets)}}' \
	'矩阵必须取自 needs.prepare.outputs.targets（fromJSON），而不是写死的行'

#矩阵里不得再有任何字面量行：写死的一行就是一份要维护的名单。
#这条挡的是"保留 fromJSON 行、又偷偷加回几行备选"的回归。
MATRIX_ROWS=$(printf '%s\n' "$CONFIG_JOB" | grep -E '^[[:space:]]*- ' || true)
assert_eq "" "$MATRIX_ROWS" \
	'矩阵必须是 fromJSON 表达式，不得再写死任何一行（- {NAME: ...} 这类）'

#整份文件都不许出现 target 名：注释里留着旧矩阵同样会让下一个人以为那是有效配置。
#名字从 targets/ 现读，不手抄——新增 target 时这条断言必须自动跟上，而不是需要人记得改。
ALL_TEXT=$(cat "$ALL")
TARGET_LIST=$(bash "$REPO_ROOT/lib/target.sh" list) || {
	printf 'not ok - lib/target.sh list 执行失败，无法做写死名单的检查\n' >&2
	exit 1
}
if [ -z "$TARGET_LIST" ]; then
	printf 'not ok - lib/target.sh list 为空——"workflow 里没有写死 target 名"会变成一句空话\n' >&2
	exit 1
fi
HARDCODED=""
while IFS= read -r name; do
	[ -n "$name" ] || continue
	if printf '%s\n' "$ALL_TEXT" | grep -Fq -- "$name"; then
		HARDCODED="$HARDCODED$name"$'\n'
	fi
done <<EOF
$TARGET_LIST
EOF
if [ -n "$HARDCODED" ]; then
	printf 'not ok - CWRT-ALL.yml 里写死了 target 名（矩阵应当来自 targets/ 目录）：\n%s' \
		"$HARDCODED" >&2
	exit 1
fi

#needs 决定"prepare 失败时 config 不启动"。cleanup 留在里面是为了保持
#先清理旧 release 再编译的顺序，而不是因为 prepare 依赖它。
CONFIG_NEEDS=$(printf '%s\n' "$CONFIG_JOB" | extract_needs)
if [ -z "$CONFIG_NEEDS" ]; then
	printf 'not ok - config 缺少 needs\n' >&2
	exit 1
fi
assert_contains "$CONFIG_NEEDS" 'prepare' \
	'config 的 needs 必须含 prepare：prepare 失败时 config 不得启动'
assert_contains "$CONFIG_NEEDS" 'cleanup' \
	'config 的 needs 必须含 cleanup：先清理旧 release 再编译'
assert_not_contains "$CONFIG_JOB" 'always()' \
	'config 不得用 always() 绕过 needs：prepare 失败时它必须不启动'

#构建目标来自矩阵元素，而不是某个写死的名字
assert_contains "$CONFIG_JOB" 'WRT_TARGET: ${{matrix.TARGET}}' \
	'构建目标应当来自矩阵的 TARGET 元素'

#源码库/分支/来源不再从调用方传：target.conf 是唯一来源（#10 已让三个输入可选）
for name in WRT_REPO WRT_BRANCH WRT_SOURCE; do
	if hits=$(printf '%s\n' "$CONFIG_JOB" | grep -n "^      $name:"); then
		printf 'not ok - CWRT-ALL.yml 不应再传 %s（源码库/分支由 target.conf 声明）：\n%s\n' \
			"$name" "$hits" >&2
		exit 1
	fi
done
if hits=$(printf '%s\n' "$ALL_TEXT" | grep -n 'REPO_INFO'); then
	printf 'not ok - CWRT-ALL.yml 仍有 REPO_INFO 矩阵（含注释掉的备选行）：\n%s\n' "$hits" >&2
	exit 1
fi

#这两条是矩阵的既有行为，改结构时不该顺手丢掉
assert_contains "$CONFIG_JOB" 'fail-fast: false' \
	'保留 fail-fast: false：一个 target 失败不该取消其余 target'
assert_contains "$CONFIG_JOB" '#max-parallel: 4' \
	'保留 #max-parallel: 4（注释掉的并发上限，不改变行为）'

#prepare 自己就是矩阵的唯一来源，所以它必须是普通 job（要自己 checkout 仓库）。
PREPARE_JOB=$(extract_job "$ALL" prepare)
if [ -z "$PREPARE_JOB" ]; then
	printf 'not ok - CWRT-ALL.yml 缺少 prepare job（矩阵的唯一来源）\n' >&2
	exit 1
fi
assert_contains "$PREPARE_JOB" 'runs-on: ubuntu-latest' \
	'prepare 是普通 job，不是 reusable workflow 调用'
assert_contains "$PREPARE_JOB" 'actions/checkout@main' \
	'prepare 必须自己 checkout：reusable workflow 里的 checkout 在 core job 里，它拿不到'
assert_contains "$PREPARE_JOB" 'resolve-targets.sh' \
	'选择串的解析必须走 .github/scripts/resolve-targets.sh（清单与白名单的唯一实现）'

#选择串必须真的从 dispatch 输入接到 step 上。
#缺了这一句，resolver 收到的是空串 → 永远全编：用户在框里填了 mt7986，CI 却编了全部，
#而且日志全绿，看不出输入被忽略。下面 §1f 是直接给 step 喂 env 的，喂的是"输入存在"
#的世界，抓不到"workflow 没把输入接进去"，所以这条结构断言不能省。
assert_contains "$PREPARE_JOB" 'inputs.TARGETS' \
	'prepare 必须把 workflow_dispatch 的 TARGETS 输入接到解析 step 上（否则永远全编）'

#prepare 必须无条件运行：它的输出就是矩阵，跳过它等于本次构建没有任何 target。
#用 if 把它挂在某个条件上（例如"填了选择串才跑"）会让"留空=全部"悄悄变成"留空=不编"。
if hits=$(printf '%s\n' "$PREPARE_JOB" | grep -n '^    if:'); then
	printf 'not ok - prepare 不得加 if 条件（跳过 prepare 等于本次构建没有任何 target）：\n%s\n' \
		"$hits" >&2
	exit 1
fi

#prepare 排在 cleanup 之后：先删旧 release 再编译，顺序不能反。
PREPARE_NEEDS=$(printf '%s\n' "$PREPARE_JOB" | extract_needs)
if [ -z "$PREPARE_NEEDS" ]; then
	printf 'not ok - prepare 缺少 needs（应当在 cleanup 之后运行）\n' >&2
	exit 1
fi
assert_contains "$PREPARE_NEEDS" 'cleanup' \
	'prepare 的 needs 必须含 cleanup：先清理旧 release 再编译'

#needs.prepare.outputs.targets 必须真的接在某个 step 的输出上：
#job outputs 少一行，矩阵拿到的是空串，fromJSON 会在求值阶段炸掉，
#而报错指向 workflow 表达式，看不出是漏了 outputs。
PREPARE_OUTPUT_REF=$(printf '%s\n' "$PREPARE_JOB" \
	| grep -o 'steps\.[A-Za-z0-9_-]*\.outputs\.targets' | head -n 1)
if [ -z "$PREPARE_OUTPUT_REF" ]; then
	printf 'not ok - prepare 没有把 step 输出 targets 暴露成 job output（needs.prepare.outputs.targets 会恒为空）\n' >&2
	exit 1
fi
PREPARE_STEP_ID=${PREPARE_OUTPUT_REF#steps.}
PREPARE_STEP_ID=${PREPARE_STEP_ID%.outputs.targets}
if ! printf '%s\n' "$PREPARE_JOB" | grep -q "^        id: $PREPARE_STEP_ID$"; then
	printf 'not ok - prepare 的 outputs 引用了不存在的 step id：%s\n' "$PREPARE_STEP_ID" >&2
	exit 1
fi

#1f. prepare 的 Resolve Targets 真的能把选择串解析成矩阵用的 JSON
#前面都是结构断言，这里真的跑一遍那个 step：它是纯 shell（调 resolver、写 $GITHUB_OUTPUT），
#可以在本地用桩环境执行。判据是"矩阵会拿到什么"，而不是"文件里有没有 prepare 这个词"。
PREPARE_BLOCK=$(extract_run_block "$ALL" "Resolve Targets")
if [ -z "$PREPARE_BLOCK" ]; then
	printf 'not ok - 提取器没能从 CWRT-ALL.yml 取出 Resolve Targets 的 run 块\n' >&2
	exit 1
fi
PREPARE_SCRIPT="$TMP/resolve-targets-step.sh"
printf '%s\n' "$PREPARE_BLOCK" > "$PREPARE_SCRIPT"
PREPARE_OUTPUT_FILE="$TMP/prepare_output"
PREPARE_RC=0
PREPARE_OUT=""

#run_prepare_step <TARGETS 值> [额外 env 赋值...]
#与 Actions 的 bash -e 等价；GITHUB_WORKSPACE 指向仓库（脚本路径由它拼出），
#GITHUB_OUTPUT 落到临时文件。GITHUB_ACTIONS 是 runner 注入的，resolver 靠它决定
#是否发 ::error:: 注解——桩环境不补这一项，"失败要有注解"就会因为环境不同而假红。
#额外的 env 赋值用来覆盖 TARGETS_DIR 之类。
run_prepare_step() {
	local selection=$1
	shift
	: > "$PREPARE_OUTPUT_FILE"
	PREPARE_RC=0
	PREPARE_OUT=$(cd "$REPO_ROOT" && env \
		GITHUB_ACTIONS=true \
		GITHUB_WORKSPACE="$REPO_ROOT" \
		GITHUB_OUTPUT="$PREPARE_OUTPUT_FILE" \
		TARGETS="$selection" \
		"$@" \
		bash -e "$PREPARE_SCRIPT" 2>&1) || PREPARE_RC=$?
}

#a. 留空 → 全部 target。期望值从 targets/ 现读（那是唯一真相来源），不手抄名单：
#手抄的名单在新增 target 时会悄悄落后，让这条断言变成"复述自己"。
EXPECT_ALL=""
while IFS= read -r name; do
	[ -n "$name" ] || continue
	EXPECT_ALL="$EXPECT_ALL${EXPECT_ALL:+,}\"$name\""
done <<EOF
$TARGET_LIST
EOF
EXPECT_ALL="[$EXPECT_ALL]"
run_prepare_step ""
assert_eq "0" "$PREPARE_RC" "留空时 Resolve Targets 应当退出 0"$'\n'"$PREPARE_OUT"
assert_eq "targets=$EXPECT_ALL" "$(cat "$PREPARE_OUTPUT_FILE")" \
	'留空应当把全部 target 写进 $GITHUB_OUTPUT 的 targets'
assert_not_contains "$PREPARE_OUT" "::error::" '成功时不应发出 ::error::'

#b. 单个名字 → 只编那一个
run_prepare_step "mt7986"
assert_eq "0" "$PREPARE_RC" "选择 mt7986 时应当退出 0"$'\n'"$PREPARE_OUT"
assert_eq 'targets=["mt7986"]' "$(cat "$PREPARE_OUTPUT_FILE")" \
	'选择 mt7986 应当只解析出 mt7986'

#c. 顺序按输入保留：矩阵顺序决定日志与并发顺序
run_prepare_step "mt7986,mt7981"
assert_eq "0" "$PREPARE_RC" "逗号分隔应当退出 0"$'\n'"$PREPARE_OUT"
assert_eq 'targets=["mt7986","mt7981"]' "$(cat "$PREPARE_OUTPUT_FILE")" \
	'逗号分隔应当保持输入顺序（不是 list 的顺序）'

#d. 不存在的名字 → step 失败，且不写半份 targets
#半份清单会让矩阵少编一个 target 却仍然全绿；不写 targets 则让矩阵在求值阶段失败，
#config 一个都不会被排出来——这正是"报错点名、不进入编译"。
run_prepare_step "mt7981,no-such-target"
if [ "$PREPARE_RC" -eq 0 ]; then
	printf 'not ok - 选择串含未知 target 时 Resolve Targets 必须失败，实际退出 0\n#   %s\n' \
		"$PREPARE_OUT" >&2
	exit 1
fi
assert_contains "$PREPARE_OUT" "no-such-target" '失败信息应当点名那个不存在的 target'
assert_contains "$PREPARE_OUT" "::error::" '失败时必须发出 ::error:: 注解（CI 日志顶部要看得见）'
assert_not_contains "$(cat "$PREPARE_OUTPUT_FILE")" "targets=" \
	'解析失败时不得写半份 targets（否则矩阵会少编一个 target 却仍然全绿）'

#e. targets/ 新增目录后不改 workflow 就能选到
#用 TARGETS_DIR 换根：走的是与真实 targets/ 完全相同的代码路径（resolver → lib/target.sh list），
#不是另造一条"测试专用"分支。期望值是字面量，证明这个名字不是从 workflow 里读出来的。
NEW_ROOT="$TMP/new-targets-root"
mkdir -p "$NEW_ROOT/an7581"
run_prepare_step "an7581" "TARGETS_DIR=$NEW_ROOT"
assert_eq "0" "$PREPARE_RC" "新增目录后应当能选到它（不改 workflow）"$'\n'"$PREPARE_OUT"
assert_eq 'targets=["an7581"]' "$(cat "$PREPARE_OUTPUT_FILE")" \
	'矩阵应当能编到 targets/ 下新增的目录，而不需要改 workflow'

#1g. 手动测试工作流：输入从 CONFIG 改名为 TARGET，选项小写，且没有 TEST 配置项
#（TEST.txt 指向不存在的子平台与设备，是错误示范；它的可达路径随子串分支一起删除）
grep -q '^      TARGET:$' "$TEST_WF" || {
	printf 'not ok - WRT-TEST.yml 的输入应当改名为 TARGET\n' >&2
	exit 1
}
grep -q '^          - mt7981$' "$TEST_WF" || {
	printf 'not ok - WRT-TEST.yml 的 TARGET 选项应当包含小写 mt7981\n' >&2
	exit 1
}
grep -q '^          - mt7986$' "$TEST_WF" || {
	printf 'not ok - WRT-TEST.yml 的 TARGET 选项应当包含小写 mt7986\n' >&2
	exit 1
}
if hits=$(grep -n '^          - TEST$' "$TEST_WF" 2> /dev/null); then
	printf 'not ok - WRT-TEST.yml 不应再有 TEST 选项（无对应 target 目录）：\n%s\n' "$hits" >&2
	exit 1
fi
grep -q 'WRT_TARGET: \${{inputs\.TARGET}}' "$TEST_WF" || {
	printf 'not ok - WRT-TEST.yml 应当把 TARGET 输入传给 WRT_TARGET\n' >&2
	exit 1
}

#1e. WRT-TEST.yml 的 SOURCE/BRANCH 默认值必须与 target.conf 的声明一致。
#为什么值得一条测试：这两个默认值一旦与声明不符，手动触发 WRT-TEST（开发期最常用的
#入口）每次都会触发漂移告警。一条永远在响的告警等于没有告警——真漂移时没人会注意。
#期望值从 target.conf 现读、不硬编码：将来改了 target.conf 却忘了改 workflow，
#这条断言必须变红，否则它只是在复述自己。
#
#注意单一默认值能同时满足所有 target 的前提是"各 target 声明相同"。前提不成立时
#这里先失败并说明原因，而不是让 workflow 悄悄偏向其中一个。
test_default() {
	#test_default <输入名>：从 WRT-TEST.yml 取该输入的 default 值
	sed -n "/^      $1:\$/,/^      [A-Z]/p" "$TEST_WF" \
		| sed -n "s/^        default: '\(.*\)'\$/\\1/p" \
		| head -n 1
}

CONF_SOURCES=""
CONF_BRANCHES=""
for target in mt7981 mt7986; do
	conf="$REPO_ROOT/targets/$target/target.conf"
	if [ ! -f "$conf" ]; then
		printf 'not ok - %s 不存在\n' "${conf#"$REPO_ROOT"/}" >&2
		exit 1
	fi
	#从 target.conf 里按名取值（shell 赋值格式，与 lib/target.sh 的读取契约一致）
	source_val=$(sed -n 's/^TARGET_SOURCE="\(.*\)"$/\1/p' "$conf")
	branch_val=$(sed -n 's/^TARGET_BRANCH="\(.*\)"$/\1/p' "$conf")
	if [ -z "$source_val" ] || [ -z "$branch_val" ]; then
		printf 'not ok - targets/%s/target.conf 读不出 TARGET_SOURCE/TARGET_BRANCH\n' "$target" >&2
		exit 1
	fi
	CONF_SOURCES="$CONF_SOURCES$source_val"$'\n'
	CONF_BRANCHES="$CONF_BRANCHES$branch_val"$'\n'
done

UNIQ_SOURCES=$(printf '%s' "$CONF_SOURCES" | sort -u | sed '/^$/d')
UNIQ_BRANCHES=$(printf '%s' "$CONF_BRANCHES" | sort -u | sed '/^$/d')
if [ "$(printf '%s\n' "$UNIQ_SOURCES" | wc -l | tr -d ' ')" != "1" ] \
	|| [ "$(printf '%s\n' "$UNIQ_BRANCHES" | wc -l | tr -d ' ')" != "1" ]; then
	printf 'not ok - 各 target 的 TARGET_SOURCE/TARGET_BRANCH 已不一致，WRT-TEST.yml 的单一默认值不再够用：\n%s%s' \
		"$CONF_SOURCES" "$CONF_BRANCHES" >&2
	exit 1
fi

WF_SOURCE=$(test_default SOURCE)
WF_BRANCH=$(test_default BRANCH)
if [ -z "$WF_SOURCE" ] || [ -z "$WF_BRANCH" ]; then
	printf 'not ok - WRT-TEST.yml 的 SOURCE/BRANCH 缺少 default（实际 "%s" / "%s"）\n' \
		"$WF_SOURCE" "$WF_BRANCH" >&2
	exit 1
fi
assert_eq "$UNIQ_SOURCES" "$WF_SOURCE" \
	'WRT-TEST.yml 的 SOURCE 默认值应当等于 targets/*/target.conf 的 TARGET_SOURCE'
assert_eq "$UNIQ_BRANCHES" "$WF_BRANCH" \
	'WRT-TEST.yml 的 BRANCH 默认值应当等于 targets/*/target.conf 的 TARGET_BRANCH'

#---------------- 2. Initialization Values：声明驱动，缺声明即阻塞 ----------------
#这一段真的执行 workflow 里那段 shell（bash -e，与 GitHub Actions 的默认 shell 一致），
#桩环境只提供 $GITHUB_ENV / $GITHUB_OUTPUT / $GITHUB_WORKSPACE 与矩阵传参。
INIT_SCRIPT="$TMP/init-values.sh"
printf '%s\n' "$INIT_BLOCK" > "$INIT_SCRIPT"

INIT_RC=0
INIT_OUT=""
GITHUB_ENV_FILE="$TMP/github_env"
GITHUB_OUTPUT_FILE="$TMP/github_output"

#run_init_step <WRT_TARGET=...> [其它 KEY=VALUE...]
#把 step 放进与 CI 等价的桩环境跑一次，结果留在 INIT_RC / INIT_OUT，
#写进 $GITHUB_ENV 的内容留在 GITHUB_ENV_FILE。
#
#三个源码参数是"默认给、可覆盖、可清空"：
#  - 默认值取 target.conf 的声明（§1e 已断言各 target 一致，这里不再手抄一份字面量，
#    否则改 target.conf 时这份默认值会悄悄落后）；
#  - 调用方传同名 KEY=VALUE 即以传入值为准（env 对同名赋值取最后一个）；
#  - 传 `WRT_SOURCE=` 即清空。"清空"正是 CI 里"未传"的样子：workflow 的 env: 块把
#    未传的输入渲染成空串，变量存在但为空。所以这里给空串，而不是把变量删掉——
#    删掉只能测出"未设置"，测不出线上真实发生的"设置为空"。
run_init_step() {
	: > "$GITHUB_ENV_FILE"
	: > "$GITHUB_OUTPUT_FILE"
	INIT_RC=0
	local -a init_env
	init_env=(
		"WRT_SOURCE=$UNIQ_SOURCES"
		"WRT_REPO=https://github.com/$UNIQ_SOURCES.git"
		"WRT_BRANCH=$UNIQ_BRANCHES"
	)
	INIT_OUT=$(cd "$REPO_ROOT" && env \
		GITHUB_WORKSPACE="$REPO_ROOT" \
		GITHUB_ENV="$GITHUB_ENV_FILE" \
		GITHUB_OUTPUT="$GITHUB_OUTPUT_FILE" \
		GITHUB_REPOSITORY="JimLee1996/CloseWRT-CI" \
		"${init_env[@]}" \
		"$@" \
		bash -e "$INIT_SCRIPT" 2>&1) || INIT_RC=$?
}

#2a0. 三个源码参数在 workflow_call 里必须是可选的
#这是"不传就按 target.conf"这条语义的前提：只要还有一个是 required: true，
#调用方少传一个，Actions 在排工作流阶段就直接拒绝，下面的回落逻辑一行都跑不到。
#所以这条不能用"跑一遍 step"来测——step 跑得通不代表 workflow 肯被调用。
input_required() {
	#input_required <输入名>：取该输入在 workflow_call 里的 required 值（缺省为 true）
	sed -n "/^      $1:\$/,/^      [A-Za-z_]*:\$/p" "$CORE" \
		| sed -n 's/^        required:[[:space:]]*\(.*\)$/\1/p' \
		| head -n 1
}
for name in WRT_REPO WRT_BRANCH WRT_SOURCE; do
	#先证明这一段真的取到了输入声明：sed 的地址范围写错时会返回空串，
	#而空串 != "true" 会让下面的断言恰好通过——那是一个永远成立的空话。
	if ! grep -q "^      $name:\$" "$CORE"; then
		printf 'not ok - WRT-CORE.yml 的 workflow_call 里没有 %s 输入\n' "$name" >&2
		exit 1
	fi
	required=$(input_required "$name")
	if [ -z "$required" ]; then
		printf 'not ok - 取不到 %s 的 required 值（输入声明的解析可能已失效）\n' "$name" >&2
		exit 1
	fi
	assert_eq "false" "$required" \
		"$name 必须是可选输入：required: true 会让'不传就按 target.conf'在排工作流阶段就被拒绝"
done

#2a. 正常路径：四个声明值进环境，平台/子平台来自 target.conf
run_init_step WRT_TARGET=mt7981
assert_eq "0" "$INIT_RC" "Initialization Values 在 mt7981 上应当退出 0"$'\n'"$INIT_OUT"
assert_not_contains "$INIT_OUT" "::warning::" "声明与矩阵一致时不应发出 warning"
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_TARGET=mt7981" "WRT_TARGET 应当是构建目标名 mt7981"
assert_contains "$ENV_TEXT" "WRT_PLATFORM=mediatek" "WRT_PLATFORM 应当是平台 mediatek（来自 target.conf）"
assert_contains "$ENV_TEXT" "WRT_SUBTARGET=filogic" "WRT_SUBTARGET 应当是子平台 filogic（来自 target.conf）"
assert_contains "$ENV_TEXT" "WRT_INFO=chasey-dev" "WRT_INFO 应当取自实际克隆的来源（默认即 target.conf 的 TARGET_SOURCE）"
#缓存前缀的构成规则不变：wrt-<源码>-<分支>-<target>-<平台>-<子平台>。
#期望值是独立写死的字面量，不是再按同样规则算一遍。
assert_contains "$ENV_TEXT" \
	"WRT_CACHE_PREFIX=wrt-chasey-dev-immortalwrt-mt798x-rebase-25.12-mt7981-mediatek-filogic" \
	"缓存前缀应当是 wrt-<源码>-<分支>-<target>-<平台>-<子平台>"
assert_contains "$(cat "$GITHUB_OUTPUT_FILE")" \
	"cache_prefix=wrt-chasey-dev-immortalwrt-mt798x-rebase-25.12-mt7981-mediatek-filogic" \
	"step 输出 cache_prefix 应当与 WRT_CACHE_PREFIX 一致"
#旧名不得出现在导出的环境里（否则下游脚本会读到一份与声明无关的平台值）
assert_not_contains "$ENV_TEXT" "WRT_CONFIG" "导出的环境里不应再有 WRT_CONFIG"

#2b. 声明缺失（目录不存在）：必须阻塞，且不得留下半份环境
run_init_step WRT_TARGET=no-such-target
if [ "$INIT_RC" -eq 0 ]; then
	printf 'not ok - target 目录不存在时 Initialization Values 必须失败，实际退出 0\n#   %s\n' "$INIT_OUT" >&2
	exit 1
fi
assert_contains "$INIT_OUT" "no-such-target" "阻塞时的信息应当指出是哪个 target"
assert_not_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_PLATFORM=" \
	'声明读取失败时不得往 $GITHUB_ENV 写入半份环境'

#2c. 平台/子平台不再从配置里 grep：两个 target 共用同一份 mediatek/filogic，
#    但 target 名必须跟着输入走，不能被写死成某一个。
run_init_step WRT_TARGET=mt7986
assert_eq "0" "$INIT_RC" "Initialization Values 在 mt7986 上应当退出 0"$'\n'"$INIT_OUT"
assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_TARGET=mt7986" "mt7986 的 WRT_TARGET 应当跟着输入走"
assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_PLATFORM=mediatek" "mt7986 的平台同样来自 target.conf"

#2d. 矩阵传参与 target.conf 不一致：只告警、不阻塞
#target.conf 是源码库声明的权威来源；源码库换源是正常操作，阻塞会让发布卡死。
run_init_step WRT_TARGET=mt7981 \
	WRT_REPO="https://github.com/someone-else/another-tree.git" \
	WRT_BRANCH="openwrt-24.10"
assert_eq "0" "$INIT_RC" "矩阵与 target.conf 不一致时不应阻塞（源码库换源是正常操作）"$'\n'"$INIT_OUT"
assert_contains "$INIT_OUT" "::warning::" "不一致时必须发出 ::warning::"
assert_contains "$INIT_OUT" "WRT_REPO" "不一致的告警应当点名 WRT_REPO"
assert_contains "$INIT_OUT" "WRT_BRANCH" "不一致的告警应当点名 WRT_BRANCH"
assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_TARGET=mt7981" "告警后仍应继续写出环境"

#2e. 分支不一致单独也要告警（只有分支写错时同样要看见）
run_init_step WRT_TARGET=mt7981 WRT_BRANCH="openwrt-24.10"
assert_eq "0" "$INIT_RC" "仅分支不一致时不应阻塞"$'\n'"$INIT_OUT"
assert_contains "$INIT_OUT" "::warning::" "仅分支不一致时也应当告警"

#2f. WRT_INFO 必须跟着"实际克隆的源码"（WRT_SOURCE），而不是 target.conf 的声明。
#这一条是 #6 里唯一需要做选择的地方，所以用一例把选择钉住：两者不一致时，
#产物名/发布标签必须指向真正编进去的那份源码。若改成 ${TARGET_SOURCE%%/*}，
#固件会被标成另一个来源——而它确实是从 WRT_REPO 编出来的。
run_init_step WRT_TARGET=mt7981 \
	WRT_SOURCE="someone-else/forked-tree" \
	WRT_REPO="https://github.com/someone-else/forked-tree.git"
assert_eq "0" "$INIT_RC" "源码与声明不一致时不应阻塞"$'\n'"$INIT_OUT"
assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_INFO=someone-else" \
	"WRT_INFO 应当取自实际克隆的 WRT_SOURCE，而不是 target.conf 的 TARGET_SOURCE"

#2g. 三个源码参数都不传：回落到 target.conf 的声明，且不告警
#这三个 workflow_call 输入是可选的：不传时顶部 env: 块把输入渲染成空串——变量存在但为空。
#所以这里传空串，而不是把变量删掉：删掉只能测出"未设置"，测不出线上真实发生的"设置为空"。
#期望值取 target.conf 的声明（§1e 已断言各 target 一致），不手抄字面量。
run_init_step WRT_TARGET=mt7981 WRT_REPO= WRT_BRANCH= WRT_SOURCE=
assert_eq "0" "$INIT_RC" "不传源码参数时应当按 target.conf 继续，不阻塞"$'\n'"$INIT_OUT"
assert_not_contains "$INIT_OUT" "::warning::" \
	'不传源码参数是"没有声明"，不是"声明不一致"，不应发出 warning'
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_INFO=${UNIQ_SOURCES%%/*}" \
	"不传 WRT_SOURCE 时 WRT_INFO 应当跟随实际克隆的源码（即 target.conf 的 TARGET_SOURCE）"
assert_contains "$ENV_TEXT" \
	"WRT_CACHE_PREFIX=wrt-${UNIQ_SOURCES//\//-}-${UNIQ_BRANCHES//\//-}-mt7981-mediatek-filogic" \
	"不传源码参数时缓存前缀应当用 target.conf 的声明"
#回落值必须落到 $GITHUB_ENV：下游的 Clone Code 与发布说明读的是 env.WRT_REPO / env.WRT_BRANCH，
#它们仍是顶部 env: 块渲染出的空串时，git clone --branch "" 会直接失败。
assert_contains "$ENV_TEXT" "WRT_REPO=https://github.com/$UNIQ_SOURCES.git" \
	'回落出的 WRT_REPO 必须写进 $GITHUB_ENV，供 Clone Code 使用'
assert_contains "$ENV_TEXT" "WRT_BRANCH=$UNIQ_BRANCHES" \
	'回落出的 WRT_BRANCH 必须写进 $GITHUB_ENV，供 Clone Code 使用'
assert_contains "$ENV_TEXT" "WRT_SOURCE=$UNIQ_SOURCES" \
	'回落出的 WRT_SOURCE 必须写进 $GITHUB_ENV，供发布说明使用'

#2h. 只传 WRT_BRANCH 且与声明不同：告警，但按传入值走
#三个参数各自独立回落：没传的用声明，传了的用传入值。混着来时告警必须只针对传了且不同的那个，
#否则"漏传"会被误报成"漂移"，告警就失去了指向性。
run_init_step WRT_TARGET=mt7981 WRT_REPO= WRT_SOURCE= WRT_BRANCH="openwrt-24.10"
assert_eq "0" "$INIT_RC" "只传分支且与声明不同时不应阻塞"$'\n'"$INIT_OUT"
assert_contains "$INIT_OUT" "::warning::" '传入的分支与声明不一致时应当告警'
assert_contains "$INIT_OUT" "WRT_BRANCH" '告警应当点名 WRT_BRANCH'
assert_not_contains "$INIT_OUT" "WRT_REPO" '未传 WRT_REPO（回落到声明）不应产生 WRT_REPO 的告警'
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_BRANCH=openwrt-24.10" '传入的分支应当照用，不被声明覆盖'
assert_contains "$ENV_TEXT" \
	"WRT_CACHE_PREFIX=wrt-${UNIQ_SOURCES//\//-}-openwrt-24.10-mt7981-mediatek-filogic" \
	'缓存前缀必须跟着实际克隆用的分支（传入值），否则会与声明分支共用一份缓存'

#2i. 只传 WRT_SOURCE（不传 WRT_REPO）：克隆地址必须跟着它走，产物名才没有说谎
#WRT_REPO 与 WRT_SOURCE 是同一件事的两种写法（克隆地址 / 产物名里的 owner/repo 标签）。
#若两者各自独立回落到声明，就会出现"从声明的库克隆、却按传入的 WRT_SOURCE 命名产物"——
#固件被标成另一个来源。所以只传其中一个时，另一个必须由它推出。
run_init_step WRT_TARGET=mt7981 WRT_REPO= WRT_SOURCE="someone-else/forked-tree"
assert_eq "0" "$INIT_RC" "只传 WRT_SOURCE 时不应阻塞"$'\n'"$INIT_OUT"
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_REPO=https://github.com/someone-else/forked-tree.git" \
	'只传 WRT_SOURCE 时 WRT_REPO 应当由它推出（否则克隆来源与产物名不一致）'
assert_contains "$ENV_TEXT" "WRT_INFO=someone-else" 'WRT_INFO 应当跟随实际克隆的来源'

#2j. 反过来：只传 WRT_REPO 时，产物名里的来源也要由它推出
#这条挡的是另一种错标：从别的库克隆，产物却还叫声明里的名字。
run_init_step WRT_TARGET=mt7981 WRT_REPO="https://github.com/someone-else/another-tree.git" WRT_SOURCE=
assert_eq "0" "$INIT_RC" "只传 WRT_REPO 时不应阻塞"$'\n'"$INIT_OUT"
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_SOURCE=someone-else/another-tree" \
	'只传 WRT_REPO 时 WRT_SOURCE 应当从克隆地址归一化得出'
assert_contains "$ENV_TEXT" "WRT_INFO=someone-else" \
	'只传 WRT_REPO 时 WRT_INFO 必须跟随实际克隆的库，而不是 target.conf 的声明'

#2k. 两个都传但互相矛盾：以克隆地址为准
#WRT_SOURCE 只是个标签，WRT_REPO 才是 git 真正会去拉的东西。矛盾时若让标签赢，
#产物名就会指向一份从未被克隆的源码——这正是"产物名不得谎报来源"要拦的情况。
run_init_step WRT_TARGET=mt7981 \
	WRT_REPO="https://github.com/someone-else/another-tree.git" \
	WRT_SOURCE="chasey-dev/immortalwrt-mt798x-rebase"
assert_eq "0" "$INIT_RC" "两者矛盾时不应阻塞"$'\n'"$INIT_OUT"
assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_INFO=someone-else" \
	'两者矛盾时 WRT_INFO 必须跟随真正被克隆的 WRT_REPO，而不是 WRT_SOURCE 标签'

#2l. WRT_SOURCE 被 WRT_REPO 覆盖时必须告警，且点名两个值
#§2k 钉住了"谁赢"，这里钉住"别静默"：WRT_SOURCE 只是个标签，WRT_REPO 才是 git 真的会去
#拉的东西，所以让克隆地址赢是对的；但赢的方式不能是把用户填的值悄悄丢掉——那样产物名与
#用户预期不符时，CI 日志里找不到任何线索。告警必须同时写出被忽略的值与生效的值，
#否则读者不知道该改哪一个。
run_init_step WRT_TARGET=mt7981 \
	WRT_REPO="https://github.com/someone-else/another-tree.git" \
	WRT_SOURCE="chasey-dev/immortalwrt-mt798x-rebase"
assert_eq "0" "$INIT_RC" "WRT_SOURCE 与 WRT_REPO 矛盾时不应阻塞"$'\n'"$INIT_OUT"
assert_contains "$INIT_OUT" "::warning::" '显式传入的 WRT_SOURCE 被忽略时必须发出 ::warning::'
assert_contains "$INIT_OUT" "WRT_SOURCE=chasey-dev/immortalwrt-mt798x-rebase" \
	'告警必须点名被忽略的 WRT_SOURCE 传入值（否则用户不知道自己填的那个去哪了）'
assert_contains "$INIT_OUT" "someone-else/another-tree" \
	'告警必须点名实际生效的来源（由 WRT_REPO 推出），否则不知道该改哪一个'
#只有真的传了值才比：没传 WRT_SOURCE 时"标签与地址不一致"这件事不存在
run_init_step WRT_TARGET=mt7981 \
	WRT_REPO="https://github.com/someone-else/another-tree.git" \
	WRT_SOURCE=
assert_not_contains "$INIT_OUT" "WRT_SOURCE=" \
	'没传 WRT_SOURCE 时不应出现"WRT_SOURCE 与 WRT_REPO 不一致"的告警'

#2m. 四种克隆地址写法归一化成同一个 owner/repo
#来源标签是从克隆地址推出来的，而地址有四种常见写法（https/http/ssh/带不带 .git）。
#这条是"把重复的归一化链抽成一个函数"的 characterization：抽取前后行为必须逐字一致，
#所以四种写法在这里都被钉住——抽错了会立刻红，而不是等某次 CI 用 ssh 地址时才发现
#WRT_INFO 变成了 git@github.com:chasey-dev。
#地址一律取 target.conf 声明的那个来源：这样"与声明一致"也一并钉住，
#任何归一化漏掉的分支都会同时让 WRT_SOURCE 与告警两条断言红。
for repo in \
	"https://github.com/$UNIQ_SOURCES.git" \
	"http://github.com/$UNIQ_SOURCES" \
	"git@github.com:$UNIQ_SOURCES.git" \
	"https://github.com/$UNIQ_SOURCES"; do
	run_init_step WRT_TARGET=mt7981 WRT_REPO="$repo" WRT_SOURCE=
	assert_eq "0" "$INIT_RC" "克隆地址 $repo 应当被接受"$'\n'"$INIT_OUT"
	assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_SOURCE=$UNIQ_SOURCES" \
		"克隆地址 $repo 应当归一化成 owner/repo"
	assert_contains "$(cat "$GITHUB_ENV_FILE")" "WRT_INFO=${UNIQ_SOURCES%%/*}" \
		"克隆地址 $repo 的 WRT_INFO 应当取 owner 部分"
	assert_not_contains "$INIT_OUT" "::warning::" \
		"克隆地址 $repo 与 target.conf 一致时不应当告警"
done

#---------------- 3. 配置组装：由声明渲染，不再拼 Config/ 文件 ----------------
#旧实现从 ./Config/<名字>.txt 里 grep 出平台、再 cat 两份 txt 拼 .config。
#那套做法的致命处不是难看，而是"配置文件里写了什么"与"targets/ 声明了什么"可以
#互相矛盾，而 workflow 只相信前者。现在 .config 只有一个来源。

#3a. .github/ 里不得再出现 Config/ 路径（含 Config/$ 这类拼接）
if hits=$(grep -rn 'Config/' "$REPO_ROOT/.github" 2> /dev/null); then
	printf 'not ok - .github/ 里仍有 Config/ 引用（配置应来自 targets/ 声明）：\n%s\n' "$hits" >&2
	exit 1
fi

SETTINGS_BLOCK=$(extract_run_block "$CORE" "Custom Settings")
if [ -z "$SETTINGS_BLOCK" ]; then
	printf 'not ok - 提取器没能取出 Custom Settings 的 run 块\n' >&2
	exit 1
fi

#3b. 必须用 render 生成 .config，且用 >> 追加
#不用管道/tee：Actions 的 shell 带 pipefail，下游提前退出会让写端收到 SIGPIPE(141)，
#整个 step 被判失败——一个"写配置文件"的步骤不该有这种失败模式。
assert_contains "$SETTINGS_BLOCK" 'lib/target.sh" render "$WRT_TARGET" >> .config' \
	'Custom Settings 应当用 lib/target.sh render 生成 .config'
case $SETTINGS_BLOCK in
	*'render "$WRT_TARGET" |'* | *'render "$WRT_TARGET" | tee'*)
		printf 'not ok - render 不得接管道（pipefail 下 SIGPIPE 会让 step 假失败）\n' >&2
		exit 1
		;;
esac

#3c. 顺序：render → post-config → prepare-build-host → make defconfig
#post-config.sh 要在 make defconfig 之前跑（它改源码、打补丁），prepare-build-host.sh
#必须在 make defconfig 之前把 host 工具备好。顺序错了编译会以难懂的方式失败。
order_pos() {
	awk -v pat="$1" 'index($0, pat) { print NR; exit }' <<< "$SETTINGS_BLOCK"
}
RENDER_POS=$(order_pos 'render "$WRT_TARGET" >> .config')
POST_POS=$(order_pos 'POST_CONFIG=')
HOST_POS=$(order_pos 'prepare-build-host.sh')
DEFCONFIG_POS=$(order_pos 'make defconfig -j')
for pair in "RENDER_POS:$RENDER_POS" "POST_POS:$POST_POS" "HOST_POS:$HOST_POS" "DEFCONFIG_POS:$DEFCONFIG_POS"; do
	if [ "${pair#*:}" = "" ]; then
		printf 'not ok - Custom Settings 缺少步骤：%s\n' "${pair%%:*}" >&2
		exit 1
	fi
done
if [ "$RENDER_POS" -ge "$POST_POS" ] || [ "$POST_POS" -ge "$HOST_POS" ] || [ "$HOST_POS" -ge "$DEFCONFIG_POS" ]; then
	printf 'not ok - Custom Settings 步骤顺序应为 render → post-config → prepare-build-host → make defconfig，实际 %s/%s/%s/%s\n' \
		"$RENDER_POS" "$POST_POS" "$HOST_POS" "$DEFCONFIG_POS" >&2
	exit 1
fi

#3d. "名字里带 test 就只输出配置文件"这条子串分支必须消失
#它是把一个 target 是否可编译，寄托在名字的拼写上。现在由声明决定。
if hits=$(grep -rn '\*"test"\*\|== \*test\*' "$CORE" 2> /dev/null); then
	printf 'not ok - 仍有按名字子串判断 test 配置的分支：\n%s\n' "$hits" >&2
	exit 1
fi

#---------------- 4. defconfig 目录探测不再决定成败 ----------------
#旧实现在 Clone Code 里 `if [ ! -d "defconfig" ]; then ... exit 0; fi`。
#exit 0 是这里最坏的东西：它让"缺少前置条件"以成功的样子结束，产物是空的，
#而 CI 是绿的。缺 defconfig 是前置条件不成立，该失败就失败。
if hits=$(grep -n 'defconfig directory not found' "$CORE" 2> /dev/null); then
	printf 'not ok - 仍有 defconfig 目录探测的提前退出：\n%s\n' "$hits" >&2
	exit 1
fi
CLONE_BLOCK=$(extract_run_block "$CORE" "Clone Code")
if [ -z "$CLONE_BLOCK" ]; then
	printf 'not ok - 提取器没能取出 Clone Code 的 run 块\n' >&2
	exit 1
fi
assert_not_contains "$CLONE_BLOCK" 'exit 0' 'Clone Code 不应以 exit 0 提前结束'

#---------------- 5. feeds 原样保留 ----------------
#feeds.conf 一旦被重写，源码库自带的闭源驱动 feeds 会静默消失，编译却依然成功。
FEEDS_BLOCK=$(extract_run_block "$CORE" "Update Feeds")
assert_contains "$FEEDS_BLOCK" './scripts/feeds update -a' 'Update Feeds 应当保留 feeds update -a'
assert_contains "$FEEDS_BLOCK" './scripts/feeds install -a' 'Update Feeds 应当保留 feeds install -a'
assert_not_contains "$(code_only <<< "$FEEDS_BLOCK")" 'feeds.conf' 'Update Feeds 不得重写 feeds.conf'
assert_not_contains "$(code_only <<< "$FEEDS_BLOCK")" '>>' 'Update Feeds 不得追加写 feeds 配置'

#---------------- 6. 产物命名只换变量语义，格式不变 ----------------
#发布标签/配置文件名的格式是外部契约（旧版本靠它比对），只能换里面的变量。
grep -q 'tag_name: \${{env\.WRT_TARGET}}-\${{env\.WRT_INFO}}-\${{env\.WRT_BRANCH}}-\${{env\.WRT_DATE}}' "$CORE" || {
	printf 'not ok - 发布标签格式应保持 <target>-<info>-<branch>-<date>\n' >&2
	exit 1
}
grep -q 'Config-"\$WRT_TARGET"-"\$WRT_INFO"-"\$WRT_BRANCH"-"\$WRT_DATE"\.txt' "$CORE" || {
	printf 'not ok - 上传的配置文件名应保持 Config-<target>-<info>-<branch>-<date>.txt\n' >&2
	exit 1
}
#产物文件名里带的是平台名（mediatek），不是 target 名（mt7981）——这是旧代码就有的行为，
#变量改名时必须跟着改语义，否则 find 会一个文件都匹配不到、产物静默漏掉。
grep -q 'find ./bin/targets/ -type f -iname "\*\$WRT_PLATFORM\*"' "$CORE" || {
	printf 'not ok - 产物改名循环应当按 WRT_PLATFORM 匹配（文件名里是 mediatek）\n' >&2
	exit 1
}
grep -q '平台：\${{env\.WRT_PLATFORM}}' "$CORE" || {
	printf 'not ok - 发布说明的"平台"应当取 WRT_PLATFORM\n' >&2
	exit 1
}

#---------------- 6b. env.WRT_* 引用不得悬空 ----------------
#改名最容易漏的地方不是赋值，是**引用**：${{env.WRT_CONFIG}} 在变量被删掉之后
#不会报错，只会渲染成空串。发布说明里出现"配置："后面什么都没有，或者 tag_name
#变成 "----" 这种，编译是绿的、错误在发布页上才看得见。
#
#这里做的是"引用 ⊆ 定义"的检查：WRT-CORE.yml 里出现的每个 env.WRT_X 都必须有来源——
#要么在文件顶部的 env: 块里，要么由某个 step 写进 $GITHUB_ENV。GITHUB_TOKEN 之类的
#上下文变量不在检查范围内（只看 WRT_ 前缀）。
ENV_DEFINED=$(
	{
		#顶部 env: 块里的键
		awk '/^env:/{f=1;next} /^jobs:/{f=0} f' "$CORE" | sed -n 's/^  \(WRT_[A-Z_]*\):.*$/\1/p'
		#各 step 写进 $GITHUB_ENV 的键（echo "WRT_X=..." >> $GITHUB_ENV）
		grep -o 'echo "WRT_[A-Z_]*=' "$CORE" | sed 's/^echo "//;s/=$//'
	} | sort -u
)
ENV_REFERENCED=$(grep -o 'env\.WRT_[A-Z_]*' "$CORE" | sed 's/^env\.//' | sort -u)

DANGLING=""
for name in $ENV_REFERENCED; do
	case $'\n'"$ENV_DEFINED"$'\n' in
		*$'\n'"$name"$'\n'*) ;;
		*) DANGLING="$DANGLING$name"$'\n' ;;
	esac
done
if [ -n "$DANGLING" ]; then
	printf 'not ok - WRT-CORE.yml 引用了未定义的 env 变量（会渲染成空串）：\n%s' "$DANGLING" >&2
	printf '#   已定义：%s\n' "$(printf '%s' "$ENV_DEFINED" | tr '\n' ' ')" >&2
	exit 1
fi

#发布说明里的"配置/平台"两行必须指向仍然存在的变量。
#env.WRT_CONFIG 已被删除，任何残留都会渲染成空——这正是上面那条检查想拦的情况，
#但这里单独钉一次，因为它的用户可见后果最直接（发布页上写着"配置："然后空白）。
if hits=$(grep -n 'env\.WRT_CONFIG' "$CORE" 2> /dev/null); then
	printf 'not ok - 仍有对已删除变量 env.WRT_CONFIG 的引用：\n%s\n' "$hits" >&2
	exit 1
fi
grep -q '配置：\${{env\.WRT_TARGET}}' "$CORE" || {
	printf 'not ok - 发布说明的"配置"应当取 WRT_TARGET\n' >&2
	exit 1
}
#上传的配置文件按 target 命名（原实现用 $WRT_CONFIG，语义上正是"构建目标"）
grep -q 'cp -f \./\.config \./upload/Config-"\$WRT_TARGET"' "$CORE" || {
	printf 'not ok - 上传的配置文件应当按 WRT_TARGET 命名\n' >&2
	exit 1
}

#---------------- 7. 三个 workflow 仍然能被 bash 解析 ----------------
#不是 YAML 校验（没有 PyYAML），但能挡住 ${{ }} 之外的低级错误：引号不配对、
#未转义的反斜杠把后面的行吃掉之类。
for file in "$CORE" "$ALL" "$TEST_WF"; do
	if ! out=$(bash -n "$file" 2>&1); then
		printf 'not ok - %s 无法被 bash 解析：\n%s\n' "${file#"$REPO_ROOT"/}" "$out" >&2
		exit 1
	fi
done

printf 'ok - workflow\n'
exit 0
