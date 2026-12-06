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

#code_only <文本>
#去掉整行注释与行尾注释，只留真正会执行的 shell。
#为什么需要：本仓库的注释会大段引用被禁掉的写法（"绝不重写 feeds.conf"），
#直接对全文做 assert_not_contains 会被注释自己撞响。
code_only() {
	sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' -e '/^[[:space:]]*$/d' <<< "$1"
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

#1d. 矩阵值是 target 目录名，必须小写
grep -q 'NAME: "mt7981"' "$ALL" || {
	printf 'not ok - CWRT-ALL.yml 的矩阵应当使用小写 target 名 mt7981\n' >&2
	exit 1
}
grep -q 'NAME: "mt7986"' "$ALL" || {
	printf 'not ok - CWRT-ALL.yml 的矩阵应当使用小写 target 名 mt7986\n' >&2
	exit 1
}
if hits=$(grep -n 'NAME: "MT' "$ALL" 2> /dev/null); then
	printf 'not ok - CWRT-ALL.yml 仍有大写矩阵名（target 目录名是小写）：\n%s\n' "$hits" >&2
	exit 1
fi
#1e. 调用方传参名必须与 workflow_call 的输入名一致
grep -q 'WRT_TARGET: \${{matrix\.REPO_INFO\.NAME}}' "$ALL" || {
	printf 'not ok - CWRT-ALL.yml 应当把矩阵 NAME 传给 WRT_TARGET\n' >&2
	exit 1
}

#1f. 手动测试工作流：输入从 CONFIG 改名为 TARGET，选项小写，且没有 TEST 配置项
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
run_init_step() {
	: > "$GITHUB_ENV_FILE"
	: > "$GITHUB_OUTPUT_FILE"
	INIT_RC=0
	INIT_OUT=$(cd "$REPO_ROOT" && env \
		GITHUB_WORKSPACE="$REPO_ROOT" \
		GITHUB_ENV="$GITHUB_ENV_FILE" \
		GITHUB_OUTPUT="$GITHUB_OUTPUT_FILE" \
		GITHUB_REPOSITORY="JimLee1996/CloseWRT-CI" \
		WRT_SOURCE="chasey-dev/immortalwrt-mt798x-rebase" \
		WRT_REPO="https://github.com/chasey-dev/immortalwrt-mt798x-rebase.git" \
		WRT_BRANCH="25.12" \
		"$@" \
		bash -e "$INIT_SCRIPT" 2>&1) || INIT_RC=$?
}

#2a. 正常路径：四个声明值进环境，平台/子平台来自 target.conf
run_init_step WRT_TARGET=mt7981
assert_eq "0" "$INIT_RC" "Initialization Values 在 mt7981 上应当退出 0"$'\n'"$INIT_OUT"
assert_not_contains "$INIT_OUT" "::warning::" "声明与矩阵一致时不应发出 warning"
ENV_TEXT=$(cat "$GITHUB_ENV_FILE")
assert_contains "$ENV_TEXT" "WRT_TARGET=mt7981" "WRT_TARGET 应当是构建目标名 mt7981"
assert_contains "$ENV_TEXT" "WRT_PLATFORM=mediatek" "WRT_PLATFORM 应当是平台 mediatek（来自 target.conf）"
assert_contains "$ENV_TEXT" "WRT_SUBTARGET=filogic" "WRT_SUBTARGET 应当是子平台 filogic（来自 target.conf）"
assert_contains "$ENV_TEXT" "WRT_INFO=chasey-dev" "WRT_INFO 应当取自 target.conf 的 TARGET_SOURCE"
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
#target.conf 是源码库声明的权威来源；上游换源是正常操作，阻塞会让发布卡死。
run_init_step WRT_TARGET=mt7981 \
	WRT_REPO="https://github.com/someone-else/another-tree.git" \
	WRT_BRANCH="openwrt-24.10"
assert_eq "0" "$INIT_RC" "矩阵与 target.conf 不一致时不应阻塞（上游换源是正常操作）"$'\n'"$INIT_OUT"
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
#不用管道/tee：Actions 的 shell 带 pipefail，下游提前退出会让上游收到 SIGPIPE(141)，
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
#feeds.conf 一旦被重写，上游带的闭源驱动 feeds 会静默消失，编译却依然成功。
FEEDS_BLOCK=$(extract_run_block "$CORE" "Update Feeds")
assert_contains "$FEEDS_BLOCK" './scripts/feeds update -a' 'Update Feeds 应当保留 feeds update -a'
assert_contains "$FEEDS_BLOCK" './scripts/feeds install -a' 'Update Feeds 应当保留 feeds install -a'
assert_not_contains "$(code_only "$FEEDS_BLOCK")" 'feeds.conf' 'Update Feeds 不得重写 feeds.conf'
assert_not_contains "$(code_only "$FEEDS_BLOCK")" '>>' 'Update Feeds 不得追加写 feeds 配置'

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
