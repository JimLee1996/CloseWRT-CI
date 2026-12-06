#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#把 workflow_dispatch 的 TARGETS 选择串解析成 JSON 数组，写到 stdout。
#
#  resolve-targets.sh                留空 → 全部 target（与定时触发的全编行为一致）
#  resolve-targets.sh "mt7981"       只编一个
#  resolve-targets.sh "mt7981 mt7986" 或 "mt7981,mt7986" → 两个
#
#契约：
#  - 输出是**一行** JSON 数组，名字顺序 = 输入顺序（矩阵顺序决定日志顺序），重复项只留首次。
#  - 名单不写死在这里：白名单来自 `lib/target.sh list`，所以 `targets/` 新增目录后
#    不用改本脚本，也不用改 workflow。
#  - 选择串里的名字必须出现在清单里，否则点名报错并退出 1；有非法名字时**不输出**
#    任何 JSON——半份清单会让矩阵少编一个 target 却仍然全绿。
#  - 解析结果为空（只有分隔符/空白，或清单本身为空）→ 报错退出 1。
#    `fromJSON('[]')` 的矩阵报错只会出现在 GitHub 的表达式求值里，指向 workflow 而不是
#    用户的输入，必须挡在前面。
#  - 用法错误（多个选择串、未知选项）→ 退出 2。
#  - `::error::` 只在 GITHUB_ACTIONS 有值时输出（本地手跑时它只是噪音），
#    走 stdout，与 Actions 收集注解的通道一致；中文错误一律写 stderr。

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd)
LIB_TARGET="$REPO_ROOT/lib/target.sh"

#注解 + stderr 各一份：Actions 从 stdout 收集 ::error::，本地人读 stderr。
#两边都写，是因为 CI 日志里注解会被折叠到 step 顶部，正文才是完整上下文。
fail() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then
		printf '::error::%s\n' "$*"
	fi
	printf '%s\n' "$*" >&2
}

usage() {
	printf '用法：%s [<选择串>]\n' "${BASH_SOURCE[0]}" >&2
	printf '  选择串：逗号或空格分隔的 target 名，留空表示全部\n' >&2
}

#---------------- 参数 ----------------
#最多一个位置参数。`--` 之后的内容一律当位置参数（即使以 - 开头），
#这样名字本身以短横线开头时仍能传进来，不必在调用点做转义。
#`SELECTION` 为空串 = 没给 = 全部，所以不需要另立一个"是否给过"的标志：
#workflow 里未填的 input 渲染成空串，两种来源本来就该走同一条路。
SELECTION=""
while [ "$#" -gt 0 ]; do
	case "$1" in
		--)
			shift
			break
			;;
		-*)
			printf '未知选项：%s\n' "$1" >&2
			usage
			exit 2
			;;
		*)
			break
			;;
	esac
done

if [ "$#" -gt 0 ]; then
	SELECTION=$1
	shift
fi

#剩下的都算多余参数：两个选择串会让"到底听谁的"变成隐式规则
if [ "$#" -gt 0 ]; then
	printf '只接受一个选择串参数（多余：%s）\n' "$1" >&2
	usage
	exit 2
fi

if [ ! -f "$LIB_TARGET" ]; then
	fail "缺少 target 读取器：${LIB_TARGET#"$REPO_ROOT"/}"
	exit 1
fi

if ! command -v jq > /dev/null 2>&1; then
	fail "缺少 jq，无法生成矩阵用的 JSON"
	exit 1
fi

#---------------- 清单：唯一真相来源 ----------------
#只能调 list。`check` 是本地自查入口，接进 CI 会让一次源码库改名阻塞整次发布。
#stderr 不并进 stdout：并进去的话，一条 warning 就会变成清单里的一个"名字"。
LIST=""
if ! LIST=$(bash "$LIB_TARGET" list); then
	fail "无法读取 target 清单：lib/target.sh list 执行失败"
	exit 1
fi

#in_list <名字> <换行分隔的清单>：精确到整行的成员判断。
#用 `grep -x` 而不是子串匹配：`mt798` 是 `mt7981` 的前缀，子串匹配会把它悄悄
#展开成一台用户没要的机器。-e 让以短横线开头的名字不被当成选项。
in_list() {
	printf '%s\n' "$2" | grep -Fxq -e "$1"
}

#---------------- 解析 ----------------
#只有**零长度**的选择串算留空 → 全部。`"   "` 与 `","` 都不算：用户往框里放了东西，
#只是没给出任何名字，那种情况必须报错而不是退化成全量编译——一次手滑变成一次全编，
#是最难从 CI 日志里看出原因的一类事故。这也让"留空=全部"这条规则只有一个入口，
#不必再维护一份"哪些空白算空"的判断。
if [ -z "$SELECTION" ]; then
	SELECTION=$LIST
fi

#逗号与各类空白都当分隔符，然后一行一个地过。
#用换行分隔而不是 `|` 之类的哨兵：哨兵字符一旦出现在名字里，去重与拼接就会错位。
RESOLVED=""
UNKNOWN=""
while IFS= read -r name; do
	[ -n "$name" ] || continue
	if ! in_list "$name" "$LIST"; then
		UNKNOWN="$UNKNOWN $name"
		continue
	fi
	#去重，保留首次出现的位置：矩阵里出现同名 job 会让日志与缓存键撞在一起
	if in_list "$name" "$RESOLVED"; then
		continue
	fi
	RESOLVED="$RESOLVED$name"$'\n'
done <<EOF
$(printf '%s' "$SELECTION" | tr ',' ' ' | tr '[:space:]' '\n')
EOF

#先把所有非法名一次报全：只报第一个的话，改一个跑一次，几次才能改完。
#报错时一个字节的 JSON 都不输出——半份清单比彻底失败更危险。
if [ -n "$UNKNOWN" ]; then
	fail "未知的 target：${UNKNOWN# }（可用：$(printf '%s' "$LIST" | tr '\n' ' ' | sed 's/ $//')）"
	exit 1
fi

if [ -z "$RESOLVED" ]; then
	fail "target 选择串解析结果为空：没有可编译的 target（留空表示全部，逗号或空格分隔）"
	exit 1
fi

#一行紧凑 JSON：调用点可以直接 `echo "targets=$JSON" >> "$GITHUB_OUTPUT"`，
#不必为多行值套 heredoc 分隔符。转义交给 jq：名字里有引号或反斜杠也拼不出坏 JSON。
printf '%s' "$RESOLVED" | jq -R -s -c 'split("\n") | map(select(length > 0))'
