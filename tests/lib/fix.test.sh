#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#lib/fix.sh 的行为测试：FIX 的四条分支、计数器可读性、汇总函数、hash_path。
#失败路径比成功路径重要，所以"命令失败"和"命令空转"两条都在，且都验证 ::warning:: 与返回 0。
#注意：FIX 必须在本 shell 里直接调用（不能包在 $(...) 里），否则计数器改动落在子 shell 里看不见。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

LIB_FIX="$REPO_ROOT/lib/fix.sh"
if [ ! -f "$LIB_FIX" ]; then
	printf 'not ok - lib/fix.sh 不存在：%s\n' "$LIB_FIX" >&2
	exit 1
fi
# shellcheck source=lib/fix.sh
. "$LIB_FIX" || {
	printf 'not ok - 无法加载 lib/fix.sh\n' >&2
	exit 1
}

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

OUT_FILE="$TMP/fix-output.log"
RC=0
OUT=""

#在当前 shell 里跑一次 FIX，把输出收到 OUT、退出码收到 RC，计数器自然留在本 shell
run_fix() {
	FIX "$@" > "$OUT_FILE" 2>&1
	RC=$?
	OUT=$(cat "$OUT_FILE")
}

#可移植的原地改写：BSD sed 的 -i 要求备份后缀参数、GNU 的不要求，故统一走"临时文件 + mv"，
#顺带也演示了真实补丁命令最常见的形态（改文件内容、退出码为 0）
rewrite() {
	local file=$1
	local old=$2
	local new=$3
	sed "s/$old/$new/" "$file" > "$file.tmp" && mv "$file.tmp" "$file"
}

#set -e 场景的执行体。case 必须写在函数体里：bash 3.2 的命令替换解析器会把 case 分支的 ")"
#误当成 $( 的结束符，直接写在 $( ) 内会报 syntax error（bash 4 起才修好）
set_e_body() {
	local scenario=$1
	local guard=$2
	set -e
	case $scenario in
		skipped) FIX "set-e $scenario" "$guard" true ;;
		applied) FIX "set-e $scenario" "$guard" rewrite "$guard" before after ;;
		nochange) FIX "set-e $scenario" "$guard" rewrite "$guard" no-such-text whatever ;;
		failed) FIX "set-e $scenario" "$guard" false ;;
	esac
	printf 'REACHED-AFTER-FIX\n'
}

reset_counters() {
	FIX_APPLIED=0
	FIX_NOCHANGE=0
	FIX_FAILED=0
	FIX_SKIPPED=0
}

#---------------- 1. 守卫路径不存在 → 跳过，返回 0，不报错 ----------------
reset_counters
run_fix "missing guard" "$TMP/does-not-exist" true
assert_eq "0" "$RC" "守卫不存在时 FIX 应当返回 0"
assert_eq "1" "$FIX_SKIPPED" "守卫不存在时 FIX_SKIPPED 应当 +1"
assert_eq "0" "$FIX_APPLIED" "守卫不存在时 FIX_APPLIED 不应变化"
assert_eq "0" "$FIX_FAILED" "守卫不存在时 FIX_FAILED 不应变化"
assert_eq "0" "$FIX_NOCHANGE" "守卫不存在时 FIX_NOCHANGE 不应变化"
assert_not_contains "$OUT" "::warning::" "守卫不存在时不应发出 warning（跳过是预期行为）"

#守卫是目录时同样算存在，不应被误判为跳过
reset_counters
guard_dir="$TMP/guard-dir"
mkdir -p "$guard_dir"
printf 'before\n' > "$guard_dir/f.txt"
run_fix "dir guard" "$guard_dir" rewrite "$guard_dir/f.txt" before after
assert_eq "0" "$FIX_SKIPPED" "守卫是目录时不应计入跳过"
assert_eq "1" "$FIX_APPLIED" "守卫是目录且内容变化时应计入生效"

#---------------- 2. 命令改变了文件 → 生效，返回 0，无 warning ----------------
reset_counters
guard="$TMP/applied.txt"
printf 'before\n' > "$guard"
run_fix "apply fix" "$guard" rewrite "$guard" before after
assert_eq "0" "$RC" "修补生效时 FIX 应当返回 0"
assert_eq "1" "$FIX_APPLIED" "修补生效时 FIX_APPLIED 应当 +1"
assert_eq "0" "$FIX_NOCHANGE" "修补生效时 FIX_NOCHANGE 不应变化"
assert_eq "0" "$FIX_FAILED" "修补生效时 FIX_FAILED 不应变化"
assert_eq "0" "$FIX_SKIPPED" "修补生效时 FIX_SKIPPED 不应变化"
assert_not_contains "$OUT" "::warning::" "修补生效时不应发出 warning"
assert_eq "after" "$(cat "$guard")" "修补应当真的改写了文件内容"

#---------------- 3. 命令成功但没改变文件 → 无变化，返回 0，有 warning ----------------
reset_counters
guard="$TMP/nochange.txt"
printf 'stable\n' > "$guard"
run_fix "noop fix" "$guard" rewrite "$guard" no-such-text whatever
assert_eq "0" "$RC" "空转时 FIX 应当返回 0"
assert_eq "1" "$FIX_NOCHANGE" "空转时 FIX_NOCHANGE 应当 +1"
assert_eq "0" "$FIX_APPLIED" "空转时 FIX_APPLIED 不应变化"
assert_eq "0" "$FIX_FAILED" "空转时 FIX_FAILED 不应变化"
assert_contains "$OUT" "::warning::" "空转时必须发出 ::warning::"
assert_contains "$OUT" "noop fix" "warning 里应当带上修补名称"

#---------------- 4. 命令失败 → 失败，返回 0，有 warning ----------------
reset_counters
guard="$TMP/failed.txt"
printf 'x\n' > "$guard"
run_fix "failing fix" "$guard" false
assert_eq "0" "$RC" "命令失败时 FIX 仍应返回 0"
assert_eq "1" "$FIX_FAILED" "命令失败时 FIX_FAILED 应当 +1"
assert_eq "0" "$FIX_APPLIED" "命令失败时 FIX_APPLIED 不应变化"
assert_eq "0" "$FIX_NOCHANGE" "命令失败时 FIX_NOCHANGE 不应变化"
assert_contains "$OUT" "::warning::" "命令失败时必须发出 ::warning::"
assert_contains "$OUT" "failing fix" "warning 里应当带上修补名称"

#命令以非 0 非 1 的退出码失败，同样只记失败、不中断
reset_counters
guard="$TMP/failed42.txt"
printf 'x\n' > "$guard"
run_fix "exit42 fix" "$guard" bash -c 'exit 42'
assert_eq "0" "$RC" "命令以 42 退出时 FIX 仍应返回 0"
assert_eq "1" "$FIX_FAILED" "命令以 42 退出时 FIX_FAILED 应当 +1"

#---------------- 5. set -e 调用方不被任何分支打断 ----------------
for scenario in skipped applied nochange failed; do
	case $scenario in
		skipped) guard="$TMP/set-e-missing.txt" ;;
		applied) guard="$TMP/set-e-applied.txt"; printf 'before\n' > "$guard" ;;
		nochange) guard="$TMP/set-e-nochange.txt"; printf 'stable\n' > "$guard" ;;
		failed) guard="$TMP/set-e-failed.txt"; printf 'x\n' > "$guard" ;;
	esac

	set_e_out=$(set_e_body "$scenario" "$guard" 2>&1)
	status=$?
	assert_eq "0" "$status" "set -e 下 '$scenario' 分支不应打断调用方"
	assert_contains "$set_e_out" "REACHED-AFTER-FIX" "set -e 下 '$scenario' 分支之后应当继续执行"
done

#---------------- 计数器对调用方可见（全局，不是函数内局部变量） ----------------
reset_counters
guard="$TMP/global.txt"
printf 'before\n' > "$guard"
run_fix "global counter" "$guard" rewrite "$guard" before after
assert_eq "1" "$FIX_APPLIED" "计数器应当对调用方可见（不能是子 shell 或局部变量）"
run_fix "global counter 2" "$guard" rewrite "$guard" after after2
assert_eq "2" "$FIX_APPLIED" "计数器应当在多次调用间累加（中间不重置）"

#---------------- 汇总函数 ----------------
reset_counters
FIX_APPLIED=2
FIX_NOCHANGE=1
FIX_FAILED=3
FIX_SKIPPED=4
summary=$(FIX_SUMMARY 2>&1)
assert_contains "$summary" "2" "汇总应当包含生效数"
assert_contains "$summary" "1" "汇总应当包含无变化数"
assert_contains "$summary" "3" "汇总应当包含失败数"
assert_contains "$summary" "4" "汇总应当包含跳过数"
assert_contains "$summary" "10" "汇总应当包含总项数（2+1+3+4）"
#必须是行首的注解，否则 Actions 不会渲染（原文件那句把 ::warning:: 放在句中，不算注解）
annotation=$(printf '%s\n' "$summary" | sed -n 's/^\(::warning::\).*/\1/p' | head -n 1)
assert_eq "::warning::" "$annotation" "有失败/无变化时汇总必须在行首发出一条 ::warning:: 注解"

#全部干净时汇总不应发出 warning，但仍要打印计数
reset_counters
FIX_APPLIED=5
summary=$(FIX_SUMMARY 2>&1)
assert_not_contains "$summary" "::warning::" "无失败且无变化时汇总不应发出 warning"
assert_contains "$summary" "5" "汇总应当包含生效数"
assert_contains "$summary" "0" "汇总应当包含失败数 0"

#汇总函数自己也要返回 0，不能因为存在失败就把调用方拖下水
reset_counters
FIX_FAILED=1
FIX_SUMMARY > /dev/null 2>&1
assert_eq "0" "$?" "汇总函数应当返回 0"

#---------------- hash_path 的基本性质 ----------------
dir="$TMP/hashdir"
mkdir -p "$dir"
printf 'one\n' > "$dir/a.txt"
h1=$(hash_path "$dir")
printf 'two\n' > "$dir/a.txt"
h2=$(hash_path "$dir")
[ "$h1" != "$h2" ] || {
	printf 'not ok - 目录内容变化后哈希应当变化\n' >&2
	exit 1
}
touch "$dir/a.txt"
h3=$(hash_path "$dir")
assert_eq "$h2" "$h3" "只改 mtime 不应改变哈希"
printf 'new\n' > "$dir/b.txt"
h4=$(hash_path "$dir")
[ "$h3" != "$h4" ] || {
	printf 'not ok - 目录新增文件后哈希应当变化\n' >&2
	exit 1
}
rm -f "$dir/b.txt"
assert_eq "$h3" "$(hash_path "$dir")" "删掉新增文件后哈希应当回到原值"
assert_eq "absent" "$(hash_path "$TMP/definitely-absent")" "不存在的路径哈希应当是 absent"

#单文件哈希：改内容变、改 mtime 不变
single="$TMP/single.txt"
printf 'v1\n' > "$single"
s1=$(hash_path "$single")
touch "$single"
assert_eq "$s1" "$(hash_path "$single")" "单文件只改 mtime 不应改变哈希"
printf 'v2\n' > "$single"
[ "$s1" != "$(hash_path "$single")" ] || {
	printf 'not ok - 单文件内容变化后哈希应当变化\n' >&2
	exit 1
}

#---------------- 不污染调用方环境 ----------------
reset_counters
before_pwd=$PWD
guard="$TMP/cwd.txt"
printf 'before\n' > "$guard"
run_fix "cwd check" "$guard" rewrite "$guard" before after
assert_eq "$before_pwd" "$PWD" "FIX 不得改变调用方工作目录"

#空的命令列表（只有名称和守卫）不能让 FIX 崩掉，应当记失败并返回 0
reset_counters
guard="$TMP/empty-cmd.txt"
printf 'x\n' > "$guard"
run_fix "empty command" "$guard"
assert_eq "0" "$RC" "命令列表为空时 FIX 仍应返回 0"
assert_eq "1" "$FIX_FAILED" "命令列表为空时应计入失败"
assert_contains "$OUT" "::warning::" "命令列表为空时必须发出 ::warning::"

#参数不足（只有名称、没有守卫路径）属于调用方写错：记失败、告警，但仍返回 0
reset_counters
run_fix "only name"
assert_eq "0" "$RC" "参数不足时 FIX 仍应返回 0"
assert_eq "1" "$FIX_FAILED" "参数不足时应计入失败"
assert_eq "0" "$FIX_SKIPPED" "参数不足时不应被误记成跳过"
assert_contains "$OUT" "::warning::" "参数不足时必须发出 ::warning::"
assert_contains "$OUT" "only name" "参数不足的 warning 里应当带上名称"

#完全无参数也不能崩，且返回值必须仍是 0
reset_counters
run_fix
assert_eq "0" "$RC" "无参数调用 FIX 仍应返回 0"
assert_eq "1" "$FIX_FAILED" "无参数调用应计入失败"

#汇总函数在 set -e 下也不得打断调用方
reset_counters
FIX_FAILED=1
if ! ( set -e; FIX_SUMMARY > /dev/null 2>&1; printf 'reached\n' > "$TMP/summary-e.txt" ); then
	printf 'not ok - set -e 下汇总函数不应打断调用方\n' >&2
	exit 1
fi
assert_eq "reached" "$(cat "$TMP/summary-e.txt")" "set -e 下汇总函数之后应当继续执行"

printf 'ok - lib/fix.sh\n'
exit 0
