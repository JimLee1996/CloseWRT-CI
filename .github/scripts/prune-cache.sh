#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#缓存清理统一入口：Clean 手动清理与 cache-rollover 代际轮转共用
#  prune-cache.sh                         清空全部缓存
#  prune-cache.sh <PREFIX>                只清 <PREFIX>- 前缀的缓存
#  prune-cache.sh <PREFIX> --keep <KEY>   只清该前缀，保留 <KEY> 这一代
#  --ref <REF>                            限定分支引用，缺省覆盖所有分支
#  PRUNE_FORCE=1                          跳过"有编译正在进行"的检查
#  PRUNE_DRY_RUN=1                        只列出将删除的缓存，不真删

set -euo pipefail

PREFIX=""
KEEP=""
REF=""
while [ $# -gt 0 ]; do
	case "$1" in
		--keep)
			KEEP=${2:?--keep 需要缓存键}
			shift 2
			;;
		--ref)
			REF=${2:?--ref 需要分支引用}
			shift 2
			;;
		--)
			shift
			break
			;;
		-*)
			echo "未知参数：$1" >&2
			exit 2
			;;
		*)
			PREFIX=$1
			shift
			;;
	esac
done

REPO=${GH_REPO:-${GITHUB_REPOSITORY:-}}
if [ -z "$REPO" ]; then
	echo "缺少仓库信息：请设置 GH_REPO 或 GITHUB_REPOSITORY" >&2
	exit 2
fi

if [ -n "$KEEP" ] && [ -z "$PREFIX" ]; then
	echo "--keep 必须配合 PREFIX 使用" >&2
	exit 2
fi

#Actions 里打一条注释，避免绿色运行掩盖了被跳过的动作
annotate() {
	if [ -n "${GITHUB_ACTIONS:-}" ]; then
		echo "::warning::$*"
	fi
	echo "$*"
}

#列出匹配前缀的缓存，输出 "<id>\t<key>"
list_caches() {
	local KEY_PREFIX=$1
	if [ -n "$REF" ]; then
		gh cache list --repo "$REPO" --key "$KEY_PREFIX" --ref "$REF" \
			--limit 1000 --json id,key --jq '.[] | [.id, .key] | @tsv'
	else
		gh cache list --repo "$REPO" --key "$KEY_PREFIX" \
			--limit 1000 --json id,key --jq '.[] | [.id, .key] | @tsv'
	fi
}

#编译进行中时拒绝清理：此时缓存正被其他流程读写
if [ -z "${PRUNE_FORCE:-}" ]; then
	if ! IN_PROGRESS=$(gh run list --repo "$REPO" --status in_progress \
		--limit 100 --json databaseId --jq '.[].databaseId'); then
		annotate "无法查询编译状态，已跳过缓存清理"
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
		annotate "有编译正在进行（run ${BUSY}），已跳过缓存清理"
		exit 0
	fi
fi

if [ -z "$PREFIX" ]; then
	if [ -n "${PRUNE_DRY_RUN:-}" ]; then
		#预演要如实覆盖"全清"这条路径，不能因为没前缀就静默什么都不报
		if ! ALL_LIST=$(gh cache list --repo "$REPO" --limit 1000 \
			--json id,key --jq '.[] | [.id, .key] | @tsv'); then
			echo "无法查询缓存列表，已中止" >&2
			exit 1
		fi
		DELETED=0
		while IFS=$'\t' read -r CACHE_ID CACHE_KEY; do
			[ -n "$CACHE_ID" ] || continue
			echo "将删除缓存：$CACHE_KEY"
			DELETED=$((DELETED + 1))
		done <<< "$ALL_LIST"
		echo "预演完成：将清空全部缓存，共 $DELETED 个（未删除任何内容）"
		exit 0
	fi

	if [ -n "$REF" ]; then
		gh cache delete --all --succeed-on-no-caches --repo "$REPO" --ref "$REF"
	else
		gh cache delete --all --succeed-on-no-caches --repo "$REPO"
	fi
	echo "已清空全部缓存"
	exit 0
fi

#保留键必须先真实存在，否则会把该前缀的缓存清空而失去回退
if [ -n "$KEEP" ]; then
	if ! KEEP_LIST=$(list_caches "$KEEP"); then
		echo "无法查询缓存列表，已中止" >&2
		exit 1
	fi

	KEEP_FOUND=0
	while IFS=$'\t' read -r _ CACHE_KEY; do
		if [ "$CACHE_KEY" = "$KEEP" ]; then
			KEEP_FOUND=1
			break
		fi
	done <<< "$KEEP_LIST"

	if [ "$KEEP_FOUND" -ne 1 ]; then
		annotate "当前代缓存 $KEEP 尚不存在，已跳过代际轮转"
		exit 0
	fi
fi

#先取列表再删除：列表失败要中止，不能静默报"删了 0 个"
if ! TARGET_LIST=$(list_caches "$PREFIX-"); then
	echo "无法查询缓存列表，已中止" >&2
	exit 1
fi

DELETED=0
KEPT=0
FAILED=0
while IFS=$'\t' read -r CACHE_ID CACHE_KEY; do
	[ -n "$CACHE_ID" ] || continue
	if [ -n "$KEEP" ] && [ "$CACHE_KEY" = "$KEEP" ]; then
		KEPT=$((KEPT + 1))
		continue
	fi
	if [ -n "${PRUNE_DRY_RUN:-}" ]; then
		DELETED=$((DELETED + 1))
		echo "将删除缓存：$CACHE_KEY"
		continue
	fi
	if gh cache delete "$CACHE_ID" --repo "$REPO" > /dev/null; then
		DELETED=$((DELETED + 1))
		echo "已删除缓存：$CACHE_KEY"
	else
		FAILED=$((FAILED + 1))
		annotate "删除缓存 ${CACHE_ID}（${CACHE_KEY}）失败"
	fi
done <<< "$TARGET_LIST"

if [ -n "${PRUNE_DRY_RUN:-}" ]; then
	echo "预演完成：前缀 $PREFIX-，将删除 $DELETED 个，保留 $KEPT 个（未删除任何内容）"
	exit 0
fi

echo "清理完成：前缀 $PREFIX-，删除 $DELETED 个，保留 $KEPT 个，失败 $FAILED 个"
