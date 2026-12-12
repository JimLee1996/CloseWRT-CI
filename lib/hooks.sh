#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 用法：bash lib/hooks.sh pre|post <target>，cwd 是源码库根。
# target 的 hooks.sh 只定义 pre_config() / post_config()，缺失时打印一行并返回 0。

set -euo pipefail

PHASE=${1:-}
TARGET_NAME=${2:-}

case $PHASE in
	pre | post) ;;
	*)
		echo "用法：$0 pre|post <target>" >&2
		exit 2
		;;
esac

if [ -z "$TARGET_NAME" ]; then
	echo "缺少 <target> 参数" >&2
	exit 2
fi

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

if [ ! -f "$REPO_ROOT/lib/fix.sh" ]; then
	echo "::error::找不到 $REPO_ROOT/lib/fix.sh，无法加载修补机制"
	exit 1
fi

# shellcheck source=lib/fix.sh
. "$REPO_ROOT/lib/fix.sh"
# shellcheck source=lib/packages.sh
. "$REPO_ROOT/lib/packages.sh"

HOOKS="$REPO_ROOT/targets/$TARGET_NAME/hooks.sh"
if [ ! -f "$HOOKS" ]; then
	echo "跳过 $HOOKS（该 target 未提供 hooks.sh）"
	exit 0
fi

: "${WRT_IP:=}" "${WRT_NAME:=}" "${WRT_SSID:=}" "${WRT_WORD:=}"
: "${WRT_MARK:=}" "${WRT_DATE:=}" "${WRT_PACKAGE:=}"

# shellcheck disable=SC1090
. "$HOOKS"

if [ "$PHASE" = pre ]; then
	if declare -F pre_config > /dev/null; then
		pre_config
	fi

	PRIVATE_SCRIPT="$REPO_ROOT/targets/$TARGET_NAME/private.sh"
	if [ -f "$PRIVATE_SCRIPT" ]; then
		echo "加载私有扩展脚本：$PRIVATE_SCRIPT"
		# shellcheck disable=SC1090
		. "$PRIVATE_SCRIPT"
	fi
else
	if declare -F post_config > /dev/null; then
		post_config
	fi

	PRIVATE_CONFIG="$REPO_ROOT/targets/$TARGET_NAME/private.config"
	if [ -f "$PRIVATE_CONFIG" ]; then
		echo "Applying private configurations from $PRIVATE_CONFIG..."
		FIX "private.config" "./.config" sh -c 'cat "$1" >> ./.config' _ "$PRIVATE_CONFIG"
	fi

	if [ -n "$WRT_PACKAGE" ]; then
		FIX "wrt-package" "./.config" sh -c 'printf "%b\n" "$1" >> ./.config' _ "$WRT_PACKAGE"
	fi
fi

FIX_SUMMARY
