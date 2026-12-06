#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#固件发布清理统一入口：Clean 手动清理与编译后裁剪共用
#  prune-release.sh                        清空全部发布
#  prune-release.sh <KEEP>                 每个 target 保留最近 <KEEP> 条，其余删除
#  PRUNE_DRY_RUN=1                         只列出将删除的内容，不真删
#  PRUNE_FORCE=1                           跳过"有编译正在进行"的检查
#
#保留数按 target 分别计算，不是全局：全局保留会让编得勤的 target 把另一个
#  target 的发布历史挤空，而 run 一路全绿。分组名单以 target.sh list 为准。

set -euo pipefail

KEEP_ARG=""
while [ $# -gt 0 ]; do
	case "$1" in
		--)
			shift
			break
			;;
		--*)
			echo "未知参数：$1" >&2
			exit 2
			;;
		-[0-9]*)
			#负数不在这里拦：交给下面的整数校验，报错才能点明是保留数不对
			KEEP_ARG=$1
			shift
			;;
		-*)
			echo "未知参数：$1" >&2
			exit 2
			;;
		*)
			KEEP_ARG=$1
			shift
			;;
	esac
done

REPO=${GH_REPO:-${GITHUB_REPOSITORY:-}}
if [ -z "$REPO" ]; then
	echo "缺少仓库信息：请设置 GH_REPO 或 GITHUB_REPOSITORY" >&2
	exit 2
fi

#留空等于 0，即全部删除；除此之外必须是非负整数
KEEP=$(printf '%s' "$KEEP_ARG" | tr -d '[:space:]')
if [ -z "$KEEP" ]; then
	KEEP=0
fi
if ! printf '%s' "$KEEP" | grep -Eq '^[0-9]+$'; then
	echo "保留数必须是非负整数（留空或 0 表示全部删除），当前为：$KEEP_ARG" >&2
	exit 2
fi

#Actions 里打一条注释，避免绿色运行掩盖了被跳过的动作
annotate() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then
		echo "::warning::$*"
	fi
	echo "$*"
}

#编译进行中时拒绝清理：此时可能有发布正在写入
#与 prune-cache.sh 各查各的：一边被跳过不该连带另一边静默不执行
if [ -z "${PRUNE_FORCE:-}" ]; then
	if ! IN_PROGRESS=$(gh run list --repo "$REPO" --status in_progress \
		--limit 100 --json databaseId --jq '.[].databaseId'); then
		annotate "无法查询编译状态，已跳过发布清理"
		exit 0
	fi

	BUSY=""
	while IFS= read -r RUN_ID; do
		[ -n "$RUN_ID" ] || continue
		#matrix 的多行属于同一个 run，排除自身即可
		if [ "$RUN_ID" = "${GITHUB_RUN_ID:-}" ]; then
			continue
		fi
		BUSY=$RUN_ID
		break
	done <<< "$IN_PROGRESS"

	if [ -n "$BUSY" ]; then
		annotate "有编译正在进行（run ${BUSY}），已跳过发布清理"
		exit 0
	fi
fi

#分组名单的唯一权威：新增 target 目录后这里自动认得，不必改脚本
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
if ! TARGETS=$(bash "$REPO_ROOT/lib/target.sh" list); then
	echo "无法读取 target 清单，已中止" >&2
	exit 1
fi
if [ -z "$TARGETS" ]; then
	echo "target 清单为空，已中止" >&2
	exit 1
fi

#先取列表再删除：列表失败要中止，不能静默报"删了 0 个"
LIST_LIMIT=1000
if ! RELEASE_LIST=$(gh release list --repo "$REPO" --limit "$LIST_LIMIT" \
	--json tagName,createdAt --jq '.[] | [.tagName, .createdAt] | @tsv'); then
	echo "无法查询发布列表，已中止" >&2
	exit 1
fi

if [ -n "$RELEASE_LIST" ]; then
	TOTAL=$(printf '%s\n' "$RELEASE_LIST" | wc -l | tr -d '[:space:]')
	if [ "$TOTAL" -ge "$LIST_LIMIT" ]; then
		annotate "发布列表已达查询上限 $LIST_LIMIT 条，结果可能被截断"
	fi
fi

#判定 tag 归属哪个 target：大小写不敏感，最长匹配优先
#最长优先是为了将来出现 mt7981 与 mt7981x 并存时不把后者错归到前者
match_target() {
	local TAG_LC=$1 TARGET TARGET_LC BEST=""
	while IFS= read -r TARGET; do
		[ -n "$TARGET" ] || continue
		TARGET_LC=$(printf '%s' "$TARGET" | tr '[:upper:]' '[:lower:]')
		case "$TAG_LC" in
			"$TARGET_LC"-*)
				if [ "${#TARGET_LC}" -gt "${#BEST}" ]; then
					BEST=$TARGET_LC
				fi
				;;
		esac
	done <<< "$TARGETS"
	printf '%s' "$BEST"
}

#每个 target 一组 "<createdAt>\t<tag>"，按创建时间倒序；同一时刻用 tag 名定序保证结果稳定
#用临时目录而非进程替换，是为了在 set -e 下能捕获分组阶段的失败
GROUP_DIR=$(mktemp -d)
trap 'rm -rf "$GROUP_DIR"' EXIT

UNKNOWN=""
while IFS=$'\t' read -r TAG CREATED; do
	[ -n "$TAG" ] || continue
	TAG_LC=$(printf '%s' "$TAG" | tr '[:upper:]' '[:lower:]')
	OWNER=$(match_target "$TAG_LC")
	if [ -z "$OWNER" ]; then
		UNKNOWN="${UNKNOWN}${TAG}"$'\n'
		continue
	fi
	printf '%s\t%s\n' "$CREATED" "$TAG" >> "$GROUP_DIR/$OWNER"
done <<< "$RELEASE_LIST"

if [ -n "$UNKNOWN" ]; then
	annotate "以下发布认不出所属 target，已跳过：$(printf '%s' "$UNKNOWN" | paste -sd ' ' -)"
fi

DELETED=0
KEPT=0
FAILED=0
for GROUP_FILE in "$GROUP_DIR"/*; do
	[ -e "$GROUP_FILE" ] || continue
	OWNER=$(basename "$GROUP_FILE")

	#倒序排列后逐行判定：前 KEEP 条保留，其余进候选
	INDEX=0
	while IFS=$'\t' read -r _ TAG; do
		[ -n "$TAG" ] || continue
		INDEX=$((INDEX + 1))
		if [ "$INDEX" -le "$KEEP" ]; then
			KEPT=$((KEPT + 1))
			continue
		fi

		if [ -n "${PRUNE_DRY_RUN:-}" ]; then
			echo "将删除发布：${TAG}（target ${OWNER}）"
			DELETED=$((DELETED + 1))
			continue
		fi

		#--cleanup-tag 连标签一起删，避免产生新的孤儿 tag
		if gh release delete "$TAG" --repo "$REPO" --cleanup-tag -y > /dev/null 2>&1; then
			DELETED=$((DELETED + 1))
			echo "已删除发布：${TAG}（target ${OWNER}）"
		else
			FAILED=$((FAILED + 1))
			annotate "删除发布 $TAG 失败"
		fi
	done <<< "$(sort -r "$GROUP_FILE")"
done

#保留数按 target 分组，只报一个合计会被读成"全局保留 N 个"——那正是本脚本要反对的口径，
#  所以把分组规则一起打出来，否则日志自己就在误导看日志的人
if [ "$KEEP" -eq 0 ]; then
	RETENTION="每个 target 全部删除"
else
	RETENTION="每个 target 各保留 $KEEP 条"
fi

if [ -n "${PRUNE_DRY_RUN:-}" ]; then
	echo "预演完成：将删除 $DELETED 个发布，保留 $KEPT 个（${RETENTION}；未删除任何内容）"
else
	echo "清理完成：删除 $DELETED 个发布，保留 $KEPT 个（${RETENTION}），失败 $FAILED 个"
fi

if [ "$FAILED" -gt 0 ]; then
	exit 1
fi
