#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#测试入口：发现 tests/**/*.test.sh，逐个放进独立子进程执行，再汇总结果。
#纯 bash 3.2 实现：不依赖 bats / shellcheck / 任何外部包。
#每个测试文件即一个用例，退出码 0 记通过，非 0 记失败并回放它的输出。

set -uo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT" || exit 1

PASS=0
FAIL=0
FAILED_NAMES=""
FOUND=0

#用例清单先落盘再遍历：避免边读边写（也避免进程替换，让入口在更多 shell 下都能跑）
LIST=$(mktemp) || exit 1
trap 'rm -f "$LIST"' EXIT
find "$SCRIPT_DIR" -type f -name '*.test.sh' | LC_ALL=C sort > "$LIST"

while IFS= read -r file; do
	[ -n "$file" ] || continue
	FOUND=$((FOUND + 1))

	#用例名取相对 tests/ 的路径并去掉 .test.sh 后缀，例如 lib/fix
	name=${file#"$SCRIPT_DIR"/}
	name=${name%.test.sh}

	#每个用例独立子进程：一个崩了不影响其余的统计
	output=$(bash "$file" 2>&1)
	status=$?

	if [ "$status" -eq 0 ]; then
		printf 'ok - %s\n' "$name"
		PASS=$((PASS + 1))
	else
		printf 'not ok - %s\n' "$name"
		if [ -n "$output" ]; then
			printf '%s\n' "$output" | while IFS= read -r line; do
				printf '#   %s\n' "$line"
			done
		fi
		printf '#   退出码：%s\n' "$status"
		FAIL=$((FAIL + 1))
		FAILED_NAMES="$FAILED_NAMES $name"
	fi
done < "$LIST"

#一个用例都没发现通常意味着脚手架坏了（路径改了、文件没提交），必须显式报错
if [ "$FOUND" -eq 0 ]; then
	printf '# 未发现任何 *.test.sh 用例，请检查 tests/ 目录\n' >&2
	exit 1
fi

if [ "$FAIL" -gt 0 ]; then
	printf '# 失败：%s\n' "$FAILED_NAMES"
fi
printf '# 通过 %d / 失败 %d\n' "$PASS" "$FAIL"

if [ "$FAIL" -gt 0 ]; then
	exit 1
fi
exit 0
