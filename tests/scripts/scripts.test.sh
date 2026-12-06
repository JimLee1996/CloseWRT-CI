#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#targets/*/scripts 两个调用点的结构与契约测试。
#只测"调用点是否成立"，不测脚本业务内容（spec 明确各 target 的脚本内容不测）：
#  1. 两个 target 都有 pre-config.sh 与 post-config.sh，且可执行
#  2. 四个脚本都能过 bash -n
#  3. 四个脚本都能在 stub 源码树里跑完并返回 0（不联网、不碰真实源码树）
#  4. 缺 private.sh / private.config 时静默跳过；有则生效（可选扩展点）
#  5. 两个 target 的脚本逐字节相同（刻意的重复）
#  6. workflow 不再引用 Scripts/*.sh，且改调两个新调用点
#
#关于 macOS：修补命令里的 sed -i 是 GNU 形式，在 BSD sed 下必然失败并发出 ::warning::。
#这正是要验证的契约之一——FIX 永不中断脚本——所以这里**不**断言输出里没有 warning。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/../lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

TARGETS="mt7981 mt7986"
STEPS="pre-config post-config"

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
#桩 git 会把"自己新建的目录"记在这里。清理时只删这些，绝不碰 /tmp 里预先存在的同名内容。
GIT_CREATED="$TMP/git-created.txt"
: > "$GIT_CREATED"

cleanup() {
	if [ -s "$GIT_CREATED" ]; then
		while IFS= read -r created; do
			case $created in
				/tmp/*) rm -rf "$created" ;;
			esac
		done < "$GIT_CREATED"
	fi
	rm -rf "$TMP"
}
trap cleanup EXIT

#---------------- 桩环境 ----------------
#桩 git：只应答 clone，把目标目录建出来就返回 0。测试因此不联网，也不会动到真实仓库。
#目标已存在时像真 git 一样失败：否则 UPDATE_PACKAGE 的 mv 会把 /tmp 里预存的同名目录搬进 stub 树，
#清理逻辑认不出它不是测试建的，可能误删用户的东西。
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/git" <<'STUB_GIT'
#!/bin/bash
if [ "${1:-}" = "clone" ]; then
	for last in "$@"; do :; done
	if [ -e "$last" ]; then
		printf 'stub git: %s already exists\n' "$last" >&2
		exit 1
	fi
	mkdir -p "$last"
	printf '%s\n' "$last" >> "$STUB_GIT_CREATED"
fi
exit 0
STUB_GIT
chmod +x "$STUB_BIN/git"

#stub 源码树：形状对齐克隆下来的源码库根（cwd），守卫路径一律造出来，
#这样修补命令走的是"执行并判定变化"的分支，而不是"守卫缺失、整项跳过"。
make_stub_wrt() {
	local root=$1
	mkdir -p \
		"$root/feeds/luci/collections" \
		"$root/feeds/luci/modules/luci-mod-system" \
		"$root/feeds/luci/modules/luci-mod-status" \
		"$root/feeds/packages" \
		"$root/package/base-files/files/bin" \
		"$root/package/mtk/applications/mtwifi-cfg-ucode/files/lib/wifi"
	: > "$root/.config"
	printf 'luci-app-attendedsysupgrade\n' > "$root/feeds/luci/collections/Makefile"
	printf 'var ip = 192.168.1.1;\n' > "$root/feeds/luci/modules/luci-mod-system/flash.js"
	cat > "$root/feeds/luci/modules/luci-mod-status/10_system.js" <<'JS'
var v = (luciversion || '');
JS
	cat > "$root/package/mtk/applications/mtwifi-cfg-ucode/files/lib/wifi/mtwifi.uc" <<'UC'
ssid = 'ImmortalWrt';
encryption = "none";
UC
	cat > "$root/package/base-files/files/bin/config_generate" <<'SH'
hostname='OpenWrt'
ipad="192.168.1.1"
SH
}

RUN_ID=0
LAST_RC=0
LAST_OUT=""

#run_script <脚本绝对路径> <workspace|no-workspace> [stub 仓库根]
#在独立的 stub 源码树里跑一次脚本，结果留在 LAST_RC / LAST_OUT。
#workspace 模式模拟 workflow（有 $GITHUB_WORKSPACE）；no-workspace 模式验证脚本自身相对路径回退。
run_script() {
	local script=$1
	local mode=$2
	local workspace=${3:-$REPO_ROOT}
	local root

	RUN_ID=$((RUN_ID + 1))
	root="$TMP/wrt-$RUN_ID"
	make_stub_wrt "$root"
	LAST_WRT=$root

	LAST_RC=0
	if [ "$mode" = "workspace" ]; then
		LAST_OUT=$(cd "$root" && GITHUB_WORKSPACE="$workspace" PATH="$STUB_BIN:$PATH" \
			STUB_GIT_CREATED="$GIT_CREATED" bash "$script" 2>&1) || LAST_RC=$?
	else
		LAST_OUT=$(cd "$root" && PATH="$STUB_BIN:$PATH" \
			STUB_GIT_CREATED="$GIT_CREATED" bash "$script" 2>&1) || LAST_RC=$?
	fi
}

#---------------- 1. 文件存在、可执行 ----------------
for target in $TARGETS; do
	for step in $STEPS; do
		script="$REPO_ROOT/targets/$target/scripts/$step.sh"
		if [ ! -f "$script" ]; then
			printf '# 断言失败：targets/%s/scripts/%s.sh 应当存在\n' "$target" "$step" >&2
			exit 1
		fi
		if [ ! -x "$script" ]; then
			printf '# 断言失败：targets/%s/scripts/%s.sh 应当可执行（chmod +x）\n' "$target" "$step" >&2
			exit 1
		fi
	done
done

#---------------- 2. 语法检查 ----------------
for target in $TARGETS; do
	for step in $STEPS; do
		script="$REPO_ROOT/targets/$target/scripts/$step.sh"
		if ! syntax=$(bash -n "$script" 2>&1); then
			printf '# 断言失败：targets/%s/scripts/%s.sh 未通过 bash -n\n#   %s\n' \
				"$target" "$step" "$syntax" >&2
			exit 1
		fi
	done
done

#---------------- 3. 两个 target 的脚本逐字节相同 ----------------
#这是刻意的重复（spec：每个 target 一份，不抽公共文件），所以必须真的相同而不是"差不多"。
for step in $STEPS; do
	if ! cmp -s "$REPO_ROOT/targets/mt7981/scripts/$step.sh" "$REPO_ROOT/targets/mt7986/scripts/$step.sh"; then
		printf '# 断言失败：两个 target 的 %s.sh 应当逐字节相同（刻意的重复）\n' "$step" >&2
		exit 1
	fi
done

#---------------- 4. 在 stub 源码树里跑通，且缺 private 时静默跳过 ----------------
for target in $TARGETS; do
	for step in $STEPS; do
		script="$REPO_ROOT/targets/$target/scripts/$step.sh"

		run_script "$script" workspace
		assert_eq "0" "$LAST_RC" "有 GITHUB_WORKSPACE 时 $target/$step.sh 应当返回 0"$'\n'"$LAST_OUT"
		assert_contains "$LAST_OUT" "修补汇总" "$target/$step.sh 末尾应当调用 FIX_SUMMARY"
		assert_not_contains "$LAST_OUT" "private.sh" "$target/$step.sh 缺 private.sh 时应当静默跳过"
		assert_not_contains "$LAST_OUT" "private.config" "$target/$step.sh 缺 private.config 时应当静默跳过"

		#本地直跑没有 $GITHUB_WORKSPACE：必须回退到脚本自身相对路径找到 lib/fix.sh
		run_script "$script" no-workspace
		assert_eq "0" "$LAST_RC" "无 GITHUB_WORKSPACE 时 $target/$step.sh 应当返回 0（回退到脚本相对路径）"$'\n'"$LAST_OUT"
		assert_contains "$LAST_OUT" "修补汇总" "无 GITHUB_WORKSPACE 时 $target/$step.sh 仍应执行到 FIX_SUMMARY"
	done
done

#---------------- 5. PRIVATE 扩展点：有则生效 ----------------
#在临时目录里造一个"仓库根"：lib/fix.sh 与 private 扩展点都从这里解析，
#因此真实仓库树不会被写入一个字节。
STUB_REPO="$TMP/stub-repo"
mkdir -p "$STUB_REPO/lib" "$STUB_REPO/targets/mt7981/scripts"
cp "$REPO_ROOT/lib/fix.sh" "$STUB_REPO/lib/fix.sh"

printf 'echo PRIVATE-SH-RAN\n' > "$STUB_REPO/targets/mt7981/scripts/private.sh"
printf 'CONFIG_PRIVATE_MARKER=y\n' > "$STUB_REPO/targets/mt7981/private.config"

run_script "$REPO_ROOT/targets/mt7981/scripts/pre-config.sh" workspace "$STUB_REPO"
assert_eq "0" "$LAST_RC" "有 private.sh 时 pre-config.sh 应当返回 0"$'\n'"$LAST_OUT"
assert_contains "$LAST_OUT" "PRIVATE-SH-RAN" "存在 targets/mt7981/scripts/private.sh 时应当 source 它"

run_script "$REPO_ROOT/targets/mt7981/scripts/post-config.sh" workspace "$STUB_REPO"
assert_eq "0" "$LAST_RC" "有 private.config 时 post-config.sh 应当返回 0"$'\n'"$LAST_OUT"
assert_contains "$(cat "$LAST_WRT/.config")" "CONFIG_PRIVATE_MARKER=y" \
	"存在 targets/mt7981/private.config 时应当追加到 .config"

#private 扩展点按 target 隔离：mt7986 没有 private.config，就不该被追加
run_script "$REPO_ROOT/targets/mt7986/scripts/post-config.sh" workspace "$STUB_REPO"
assert_eq "0" "$LAST_RC" "mt7986 无 private.config 时 post-config.sh 应当返回 0"$'\n'"$LAST_OUT"
assert_not_contains "$(cat "$LAST_WRT/.config")" "CONFIG_PRIVATE_MARKER=y" \
	"private.config 必须按 target 隔离，不得串到 mt7986"

#---------------- 6. workflow 调用点 ----------------
WORKFLOW="$REPO_ROOT/.github/workflows/WRT-CORE.yml"
if [ ! -f "$WORKFLOW" ]; then
	printf '# 断言失败：WRT-CORE.yml 应当存在\n' >&2
	exit 1
fi

#所有 workflow 都不得再引用旧脚本（清理是另一个工单，但引用必须先断掉）
for workflow in "$REPO_ROOT"/.github/workflows/*.yml; do
	[ -f "$workflow" ] || continue
	if grep -q 'Scripts/' "$workflow"; then
		printf '# 断言失败：%s 仍在引用 Scripts/*.sh\n' "${workflow#"$REPO_ROOT"/}" >&2
		exit 1
	fi
done

grep -q 'scripts/pre-config.sh' "$WORKFLOW" || {
	printf '# 断言失败：WRT-CORE.yml 应当调用 pre-config.sh\n' >&2
	exit 1
}
grep -q 'scripts/post-config.sh' "$WORKFLOW" || {
	printf '# 断言失败：WRT-CORE.yml 应当调用 post-config.sh\n' >&2
	exit 1
}

printf 'ok - targets/*/scripts\n'
exit 0
