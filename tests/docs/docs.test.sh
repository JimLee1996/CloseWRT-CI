#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#清理与文档的契约测试。
#
#这里测的不是"某个文件存在"，而是"删掉旧结构之后，仓库不自相矛盾"：
#  1. 根目录那两个孤儿配置快照与 Config/、Scripts/ 目录确实没了
#  2. 构建路径（workflow / lib / target 脚本与配置）不再引用它们——引用了就等于
#     下一次构建会读一个不存在的路径，而这类错误在 CI 里表现为"文件找不到"而不是
#     "你删漏了"
#  3. 要新增 target 的人，能从 targets/README.md 读到三个必须知道的坑
#  4. ADR-0002 的前向引用（0003、0004）不再悬空
#  5. README.md 不再声称一条已经被删掉的构建门禁
#
#第 2 条是"去掉注释再查"而不是"全文 grep"：旧路径出现在注释里是历史叙述（"原 Scripts/Settings.sh"），
#它解释了这段代码从哪来，不该被当成悬空引用。真正会执行的部分才必须干净。

set -euo pipefail

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$TESTS_DIR/../.." && pwd)
# shellcheck source=tests/lib/assert.sh
. "$TESTS_DIR/../lib/assert.sh" || {
	printf 'not ok - 无法加载 tests/lib/assert.sh\n' >&2
	exit 1
}

TMP=$(mktemp -d) || {
	printf 'not ok - 无法创建临时目录\n' >&2
	exit 1
}
trap 'rm -rf "$TMP"' EXIT

#code_only <文件>
#去掉整行注释与行尾注释，只留真正会执行的 shell。
#和 tests/workflow/workflow.test.sh 里的同名函数同一个理由：本仓库的注释会大段引用
#被删掉的旧路径（"原 Scripts/Handles.sh:66-110"），全文 grep 会被注释自己撞响。
code_only() {
	sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]][[:space:]]*#.*$//' -e '/^[[:space:]]*$/d' -- "$1"
}

#---------------- 1. 旧结构确实删掉了 ----------------
for path in mt7981-ax3000.config mt7986-ax6000.config Config Scripts; do
	if [ -e "$REPO_ROOT/$path" ]; then
		printf '# 断言失败：%s 应当已被删除（内容已迁入 targets/，留着会被误认为当前配置）\n' \
			"$path" >&2
		exit 1
	fi
done

#根目录不得再散落 .config 快照：唯一权威的配置在 targets/<name>/ 下
#（用 glob 而不是 ls 管道：没有匹配时 glob 原样留在变量里，正是要判的情况）
ROOT_SNAPSHOTS=$(cd "$REPO_ROOT" && for f in ./*.config; do [ -e "$f" ] && printf '%s\n' "$f"; done; true)
assert_eq "" "$ROOT_SNAPSHOTS" \
	'仓库根不应再有散落的 .config 快照（配置的唯一来源是 targets/<name>/）'

#---------------- 2. 构建路径不再引用旧目录 ----------------
#构建路径 = 会被构建过程读到的文件：workflow、CI 脚本、共享实现、target 声明与脚本、target 配置。
#docs/ 与 tests/ 不在其中：它们不参与构建，里面的旧路径是历史叙述（ADR 记录"以前是 Config/MT7981.txt"）。
collect_build_files() {
	find "$REPO_ROOT/.github" "$REPO_ROOT/lib" "$REPO_ROOT/targets" \
		-type f \( -name '*.yml' -o -name '*.sh' -o -name '*.conf' -o -name '*.config' -o -name '*.txt' \) \
		2> /dev/null | LC_ALL=C sort
}

DANGLING=""
for file in $(collect_build_files); do
	rel=${file#"$REPO_ROOT"/}
	#设备清单与配置是纯数据，不做 shell 注释剥离（# 开头就是注释，同样该忽略）
	case $rel in
		*.sh | *.yml)
			body=$(code_only "$file")
			;;
		*)
			body=$(sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' -- "$file")
			;;
	esac
	#"路径形状"的两个方向都要认：`Config/x`（目录里取东西）与 `/Config`（当作路径末段）。
	#后者是容易漏的那一半——`$GITHUB_WORKSPACE/Config` 没有结尾斜杠，光匹配 `Config/` 会放过它。
	#两处必须排除的合法写法：
	#  `.github/workflows` 里的 `- name: Check Scripts`：前面是空格，不是路径分隔符；
	#  `./upload/Config-"$WRT_TARGET"-....txt`：那是产物文件名，紧跟 `-`，不是那个目录。
	#所以 `/Config` 后面跟 `-` 或字母数字时不算命中（`Configure` 也一并排除）。
	if printf '%s\n' "$body" | grep -qE '(Config|Scripts)/|/(Config|Scripts)([^-[:alnum:]]|$)'; then
		DANGLING="$DANGLING$rel"$'\n'
	fi
done
assert_eq "" "$DANGLING" \
	'构建路径上不应再引用已删除的 Config/ 或 Scripts/（会读到不存在的路径）'

#workflow 是其中最要紧的一处：它决定 CI 是否还能跑
WF_HITS=$(grep -rn -e 'Config/' -e 'Scripts/' "$REPO_ROOT/.github" 2> /dev/null | grep -v ':[[:space:]]*#' || true)
assert_eq "" "$WF_HITS" '.github/ 的代码里不应再出现 Config/ 或 Scripts/ 路径'

#---------------- 3. targets/README.md：三个坑必须写全 ----------------
TARGETS_README="$REPO_ROOT/targets/README.md"
if [ ! -f "$TARGETS_README" ]; then
	printf '# 断言失败：targets/README.md 应当存在（新增 target 的人从这里开始）\n' >&2
	exit 1
fi
README_TEXT=$(cat "$TARGETS_README")

#七个章节：读者要能按顺序找到"结构 / 加设备 / 加 target / 坑 / 为什么重复 / 验证"
SECTION_COUNT=$(grep -c '^## ' "$TARGETS_README" || true)
assert_eq "7" "$SECTION_COUNT" 'targets/README.md 应当有 7 个二级章节'

#坑一：无效的 MTK_CHIP 与真正生效的 MTK_FIRST_IF 都要点名，并说明两行都要留
assert_contains "$README_TEXT" "CONFIG_MTK_CHIP_MT7981" \
	'targets/README.md 应当点名无效写法 CONFIG_MTK_CHIP_MT7981'
assert_contains "$README_TEXT" "CONFIG_MTK_FIRST_IF_MT7981" \
	'targets/README.md 应当点名真正生效的 CONFIG_MTK_FIRST_IF_MT7981'
assert_contains "$README_TEXT" "prompt" \
	'targets/README.md 应当解释 MTK_CHIP 为什么无效（无 prompt 的裸 bool）'

#坑二：WARP 的两个符号必须显式写死，并说清不写的后果
assert_contains "$README_TEXT" "CONFIG_WARP_VERSION" \
	'targets/README.md 应当点名 CONFIG_WARP_VERSION'
assert_contains "$README_TEXT" "CONFIG_WARP_CHIPSET" \
	'targets/README.md 应当点名 CONFIG_WARP_CHIPSET'
assert_contains "$README_TEXT" "mt7988" \
	'targets/README.md 应当说明 WARP_CHIPSET 的兜底值是 mt7988（一台毫不相干的机器）'

#坑三：子平台不能省略，理由要落到 SUBTARGETS 的第一项
assert_contains "$README_TEXT" "SUBTARGETS" \
	'targets/README.md 应当用 SUBTARGETS 解释省略子平台的后果'
assert_contains "$README_TEXT" "第一个子平台" \
	'targets/README.md 应当说明省略子平台会静默落到第一个子平台'

#还要说明"重复是刻意的"和"怎么本地验证"——这两节是新增 target 时的操作依据
assert_contains "$README_TEXT" "ADR-0003" \
	'targets/README.md 应当链到 ADR-0003 解释刻意的重复'
assert_contains "$README_TEXT" "bash tests/run.sh" \
	'targets/README.md 应当给出本地验证入口 bash tests/run.sh'

#---------------- 4. ADR 链完整 ----------------
ADR_DIR="$REPO_ROOT/docs/adr"
for adr in 0001-target-as-build-unit.md 0002-one-target-per-chip.md \
	0003-repeat-is-deliberate.md 0004-warp-must-be-explicit.md; do
	if [ ! -f "$ADR_DIR/$adr" ]; then
		printf '# 断言失败：docs/adr/%s 应当存在\n' "$adr" >&2
		exit 1
	fi
done

#ADR-0002 前向引用了 0003 与 0004。这两个文件存在，引用才不悬空——
#上面那条循环已经证明文件在，这里再证明 0002 确实指向它们（否则删掉引用也没人发现）。
assert_contains "$(cat "$ADR_DIR/0002-one-target-per-chip.md")" "ADR-0003" \
	'ADR-0002 应当前向引用 ADR-0003'
assert_contains "$(cat "$ADR_DIR/0002-one-target-per-chip.md")" "ADR-0004" \
	'ADR-0002 应当前向引用 ADR-0004'

#ADR-0003 必须点出缓解手段是那条测试断言，否则"改一处要记得改两处"没有可执行的抓手
ADR3=$(cat "$ADR_DIR/0003-repeat-is-deliberate.md")
assert_contains "$ADR3" "scripts.test.sh" \
	'ADR-0003 应当指出 tests/scripts/scripts.test.sh 是重复的缓解手段'
assert_contains "$ADR3" "逐字节" 'ADR-0003 应当说明两个 target 的脚本逐字节相同'

#ADR-0004 必须落在"不写就取兜底值"这个后果上
ADR4=$(cat "$ADR_DIR/0004-warp-must-be-explicit.md")
assert_contains "$ADR4" "range 1 3" 'ADR-0004 应当引用 WARP_VERSION 的 range 1 3'
assert_contains "$ADR4" "mt7988" 'ADR-0004 应当说明 WARP_CHIPSET 的 default 是 mt7988'

#---------------- 5. README.md 不再声称已删除的门禁 ----------------
ROOT_README="$REPO_ROOT/README.md"
README=$(cat "$ROOT_README")

#defconfig 目录门禁已删（WRT-CORE.yml 里不再有 `if [ ! -d "defconfig" ]`），
#所以"本项目仅支持编译带有 defconfig 目录的 MTK SDK 闭源项目"这句话现在是错的。
#
#这里断言的是"那句假话没了"，不是"defconfig 这个词不许出现"：README 里写一句
#"然后跑 make defconfig"是完全正当的，禁词式断言会把正当写法一起拦掉。
assert_not_contains "$README" "带有defconfig" \
	'README.md 不应再声称"仅支持带有 defconfig 目录的项目"（该门禁已删除）'
assert_not_contains "$README" "带有 defconfig" \
	'README.md 不应再声称"仅支持带有 defconfig 目录的项目"（该门禁已删除）'
assert_not_contains "$README" "defconfig 目录" \
	'README.md 不应再把 defconfig 目录描述成构建前提'
assert_not_contains "$README" "defconfig目录" \
	'README.md 不应再把 defconfig 目录描述成构建前提'

#目录说明必须指向新的结构
assert_contains "$README" "targets/README.md" 'README.md 应当链到 targets/README.md'
assert_contains "$README" "一个目录一个构建目标" 'README.md 应当说明"一个目录一个构建目标"'
assert_contains "$README" "bash tests/run.sh" 'README.md 应当给出测试入口'

#保留项：这些是仓库的对外信息，重构不该顺手删掉
assert_contains "$README" "qm.qq.com" 'README.md 应当保留群链接'
assert_contains "$README" "immortalwrt-mt798x-rebase" 'README.md 应当保留源码链接'
assert_contains "$README" "UBOOT-CI" 'README.md 应当保留 U-BOOT 说明'
assert_contains "$README" "starchart" 'README.md 应当保留 starchart 徽章'
assert_contains "$README" "固件" 'README.md 应当保留固件说明'

printf 'ok - docs/cleanup\n'
exit 0
