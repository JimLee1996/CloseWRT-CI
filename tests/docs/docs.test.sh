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
#  4. ADR-0002 的前向引用（0003、0004）不再悬空，且不再依赖矩阵的具体形态
#  5. README.md 不再声称一条已经被删掉的构建门禁
#  6. 新增 target 的动作被写成"什么都不用加"，而不是"矩阵加一行"（矩阵已改为运行时算出）
#  7. README.md 给出了"只编一个 target"的用法（TARGETS 留空=全部，填名字=只编那个）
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

#code_only 现在在 tests/lib/shell.sh 里（与 tests/workflow 共用一份，取更严的写法）。
# shellcheck source=tests/lib/shell.sh
. "$TESTS_DIR/../lib/shell.sh" || {
	printf 'not ok - 无法加载 tests/lib/shell.sh\n' >&2
	exit 1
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
BUILD_FILES=$(collect_build_files)

#扫描集自检：一个文件都没扫到时，上面的 DANGLING 恒为空、断言恒真——
#这个测试会变成一句永远成立的空话（把 .github/ lib/ targets/ 下的构建文件全删光，
#它照样 exit 0）。tests/run.sh 对"一个用例都没发现"有显式保护，这里补上对称的一条。
BUILD_FILE_COUNT=$(printf '%s\n' "$BUILD_FILES" | grep -c . || true)
if [ "$BUILD_FILE_COUNT" -eq 0 ]; then
	printf '# 断言失败：构建路径扫描集为空——collect_build_files 一个文件都没扫到\n' >&2
	printf '#   .github/、lib/、targets/ 下应当有 *.yml/*.sh/*.conf/*.config/*.txt\n' >&2
	printf '#   扫描集为空时"不再引用旧目录"这条断言恒真，测不出任何东西\n' >&2
	exit 1
fi

#非空还不够：find 的 -name 写错时只会扫到寥寥几个文件，同样让断言大面积失效。
#所以要求三类扩展名都至少有一个——构建路径同时由 workflow(yml)、脚本(sh)、配置(config) 组成。
for ext in yml sh config; do
	if ! printf '%s\n' "$BUILD_FILES" | grep -q "\.$ext\$"; then
		printf '# 断言失败：构建路径扫描集里没有任何 *.%s 文件\n' "$ext" >&2
		printf '#   扫描到 %s 个文件，说明 collect_build_files 的 find 条件写漏了\n' "$BUILD_FILE_COUNT" >&2
		exit 1
	fi
done

for file in $BUILD_FILES; do
	rel=${file#"$REPO_ROOT"/}
	#设备清单与配置是纯数据，不做 shell 注释剥离（# 开头就是注释，同样该忽略）
	case $rel in
		*.sh | *.yml)
			body=$(code_only < "$file")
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
assert_eq "9" "$SECTION_COUNT" 'targets/README.md 应当有 9 个二级章节'

#readme_section <标题前缀> [文件]：抽出 `## <前缀>...` 到下一个同级标题之间的正文。
#只按标题深度切分（`### ` 与 `#### ` 都属于同一节的正文），标题行本身也收进来。
#文件省略时取 targets/README.md；根 README.md 的用法检查会显式传第二个参数。
readme_section() {
	local want=$1
	local file=${2:-$TARGETS_README}
	local depth=0
	while [ "${want:$depth:1}" = "#" ]; do
		depth=$((depth + 1))
	done
	#BSD awk（macOS 自带）不认 `--` 选项终止符，路径前不能加
	awk -v want="$want" -v depth="$depth" '
		#起始行：整行以 want 开头。标题行本身也收进来——它属于这一节，
		#而且"坑二：CONFIG_WARP_VERSION 与 CONFIG_WARP_CHIPSET 必须硬编码"这种标题
		#正是把符号名写清楚的地方。
		!found && index($0, want) == 1 { found = 1; print; next }
		found {
			#遇到同级或更高级的标题就结束；更深的子标题跳过但不计入正文
			if (match($0, /^#+/)) {
				if (RLENGTH <= depth) exit
				next
			}
			print
		}
	' "$file"
}

#substantive_lines：非空非标题行数。掏空一节只留几个关键词时，这个数会掉下来。
substantive_lines() {
	printf '%s\n' "$1" | grep -c '[^[:space:]]' || true
}

#---------------- 3b. 三个坑必须是"有解释的段落"，不是关键词 ----------------
#关键词断言挡不住"掏空"：把坑一整节删掉只留一行「这一节待补充（prompt）。」，
#三个关键词仍然各命中一次，测试照样绿。所以每条坑要求三件事同时成立：
#  1. 两个符号**同时**出现在同一节里（不是散落在文件各处）
#  2. 该节出现解释性词句（为什么/后果），而不只是符号名
#  3. 该节有足够多的实质内容行
#阈值取 5 是保守的：现有坑一/坑二/坑三的实质行数都在 10 行以上，
#将来正常改写的余量很大；而"只剩一行占位符"必然掉到 1。

#坑一：无效的 MTK_CHIP 与真正生效的 MTK_FIRST_IF 都要点名，并说明两行都要留
PIT1=$(readme_section "### 坑一")
assert_contains "$PIT1" "CONFIG_MTK_CHIP_MT7981" \
	'targets/README.md 坑一应当点名无效写法 CONFIG_MTK_CHIP_MT7981'
assert_contains "$PIT1" "CONFIG_MTK_FIRST_IF_MT7981" \
	'targets/README.md 坑一应当点名真正生效的 CONFIG_MTK_FIRST_IF_MT7981'
assert_contains "$PIT1" "prompt" \
	'targets/README.md 坑一应当解释 MTK_CHIP 为什么无效（无 prompt 的裸 bool）'
assert_contains "$PIT1" "两行都必须保留" \
	'targets/README.md 坑一应当说明两行都要留（删掉无效那行会误导后来的人）'
PIT1_LINES=$(substantive_lines "$PIT1")
if [ "$PIT1_LINES" -lt 5 ]; then
	printf '# 断言失败：坑一只有 %s 行实质内容，应当至少 5 行（关键词堆砌不算解释）\n' \
		"$PIT1_LINES" >&2
	exit 1
fi

#坑二：WARP 的两个符号必须显式写死，并说清不写的后果
PIT2=$(readme_section "### 坑二")
assert_contains "$PIT2" "CONFIG_WARP_VERSION" \
	'targets/README.md 坑二应当点名 CONFIG_WARP_VERSION'
assert_contains "$PIT2" "CONFIG_WARP_CHIPSET" \
	'targets/README.md 坑二应当点名 CONFIG_WARP_CHIPSET'
assert_contains "$PIT2" "mt7988" \
	'targets/README.md 坑二应当说明 WARP_CHIPSET 的兜底值是 mt7988（一台毫不相干的机器）'
assert_contains "$PIT2" "range 1 3" \
	'targets/README.md 坑二应当引用 WARP_VERSION 的 range 1 3（说明兜底值落到下界）'
PIT2_LINES=$(substantive_lines "$PIT2")
if [ "$PIT2_LINES" -lt 5 ]; then
	printf '# 断言失败：坑二只有 %s 行实质内容，应当至少 5 行（关键词堆砌不算解释）\n' \
		"$PIT2_LINES" >&2
	exit 1
fi

#坑三：子平台不能省略，理由要落到 SUBTARGETS 的第一项
PIT3=$(readme_section "### 坑三")
assert_contains "$PIT3" "SUBTARGETS" \
	'targets/README.md 坑三应当用 SUBTARGETS 解释省略子平台的后果'
assert_contains "$PIT3" "第一个子平台" \
	'targets/README.md 坑三应当说明省略子平台会静默落到第一个子平台'
#具体的子平台名让"落到第一项"这句话有据可查，而不是一句抽象警告
if ! printf '%s\n' "$PIT3" | grep -q -e 'en7523' -e 'an7581'; then
	printf '# 断言失败：坑三应当点名具体子平台（en7523 或 an7581），否则"落到第一项"无从核对\n' >&2
	exit 1
fi
PIT3_LINES=$(substantive_lines "$PIT3")
if [ "$PIT3_LINES" -lt 5 ]; then
	printf '# 断言失败：坑三只有 %s 行实质内容，应当至少 5 行（关键词堆砌不算解释）\n' \
		"$PIT3_LINES" >&2
	exit 1
fi

#每一节都要有实质内容：只留标题的"空壳章节"同样会骗过 `## ` 计数。
#单独查"三个坑"之外的节——加 target、为什么重复、本地验证这几节是操作依据，
#掏空它们比掏空坑更隐蔽（坑有上面那些符号断言兜着）。
for heading in "## 1." "## 2." "## 3." "## 4." "## 5." "## 6." "## 7." "## 8." "## 9."; do
	section=$(readme_section "$heading")
	lines=$(substantive_lines "$section")
	if [ "$lines" -lt 3 ]; then
		printf '# 断言失败：targets/README.md 的 %s 节只有 %s 行实质内容，应当至少 3 行\n' \
			"$heading" "$lines" >&2
		exit 1
	fi
done

#---------------- 3d. 新增 target 的动作是"什么都不用加" ----------------
#矩阵已改为运行时算出（prepare → resolve-targets.sh → lib/target.sh list），
#所以第 4 节第 ⑦ 条不能再写"矩阵加一行"：那句话会让读者以为新增目录后还得回来改
#workflow。方向写错的文档比不写更糟——照着做的人会去改一份本来不该动的文件，
#而改错了不报错（矩阵是算出来的，手改的那行根本不参与）。
SEC4=$(readme_section "## 4.")
assert_contains "$SEC4" "不需要改任何 workflow" \
	'targets/README.md 第 4 节应当明确写出"不需要改任何 workflow"'
assert_contains "$SEC4" "TARGETS" \
	'targets/README.md 第 4 节应当说明新增 target 靠 TARGETS 输入被编到'
assert_contains "$SEC4" "留空" \
	'targets/README.md 第 4 节应当说明 TARGETS 留空=全部（新目录因此被编到）'
assert_contains "$SEC4" "resolve-targets.sh" \
	'targets/README.md 第 4 节应当点出矩阵来自 resolve-targets.sh（名单不是写死的）'
assert_contains "$SEC4" "lib/target.sh list" \
	'targets/README.md 第 4 节应当给出确认"它已经在名单里"的入口 bash lib/target.sh list'
assert_not_contains "$SEC4" "各加一行" \
	'targets/README.md 第 4 节不应再说"矩阵与手动触发各加一行"（矩阵已由目录算出）'

#还要说明"重复是刻意的"和"怎么本地验证"——这两节是新增 target 时的操作依据
assert_contains "$README_TEXT" "ADR-0003" \
	'targets/README.md 应当链到 ADR-0003 解释刻意的重复'
assert_contains "$README_TEXT" "bash tests/run.sh" \
	'targets/README.md 应当给出本地验证入口 bash tests/run.sh'

#---------------- 3c. 失败处理分层必须是诚实的 ----------------
#规格里的三层只有两层实现了，check 也只在本地跑。README 若含糊其辞，读者会以为
#"CI 绿了 = 产物齐了"。这两条断言锁住那两句实话，防止后续编辑把它们顺手删掉。
FAIL_SECTION=$(readme_section "## 6. 失败处理分层")
assert_contains "$FAIL_SECTION" "尚未实现" \
	'失败处理分层一节必须写明第三层（产物缺必需的包）尚未实现'
assert_contains "$FAIL_SECTION" "WRT_LIST" \
	'失败处理分层一节必须点出 WRT_LIST 只写进发版说明（第三层无防线的具体依据）'
assert_contains "$FAIL_SECTION" "CI 不调用" \
	'失败处理分层一节必须写明 check 只在本地使用、CI 不调用它'

#而"check 不在 CI 里"这句话必须与事实一致：.github/ 下真的不该出现 check 调用。
#反过来说，将来若有人把 check 接进 CI，这条会红——那时改 README 的措辞才是对的。
CHECK_IN_CI=$(grep -rn 'target.sh check\|target\.sh" check' "$REPO_ROOT/.github" 2> /dev/null || true)
assert_eq "" "$CHECK_IN_CI" \
	'.github/ 里不应调用 lib/target.sh check（README 声称它只在本地使用，两处必须一致）'

#feeds 一节必须写清"覆盖会让包静默消失"这个后果，而不只是"不要碰"
FEEDS_SECTION=$(readme_section "## 7. feeds")
assert_contains "$FEEDS_SECTION" "feeds.conf.default" \
	'feeds 一节应当点名 feeds.conf.default'
assert_contains "$FEEDS_SECTION" "pon_drivers" \
	'feeds 一节应当点名会被静默丢掉的闭源驱动 feeds（pon_drivers）'
assert_contains "$FEEDS_SECTION" "pre-config.sh" \
	'feeds 一节应当指出改 feeds 的唯一入口是 target 自己的 pre-config.sh'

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

#背景那句"CWRT-ALL.yml 也是两行矩阵"描述的是一个已经不存在的东西：矩阵改为运行时
#从 targets/ 目录算出，行数取决于有几个 target 目录。断言它不依赖矩阵的具体形态，
#而不是断言某个替代措辞——否则下一次矩阵实现变化又要改一遍 ADR。
ADR2=$(cat "$ADR_DIR/0002-one-target-per-chip.md")
assert_not_contains "$ADR2" "两行矩阵" \
	'ADR-0002 不应再声称 CWRT-ALL.yml 是"两行矩阵"（矩阵行数由 targets/ 目录决定）'
assert_contains "$ADR2" "两个 target" \
	'ADR-0002 的背景应当用"仓库现状是两个 target"这类不依赖矩阵形态的说法'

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

#---------------- 6. README.md 给出"只编一个 target"的用法 ----------------
#CWRT-ALL 的 workflow_dispatch 有 TARGETS 输入，留空=全部、填名字=只编那个。
#不写进 README，读者就只能去翻 workflow 文件才知道这个入口存在——而"怎么只编一个"
#是新增 target 之后第二个会问的问题（第一个是"它怎么才会被编到"）。
assert_contains "$README" "TARGETS" \
	'README.md 应当说明 TARGETS 输入（只编一个 target 的入口）'
assert_contains "$README" "留空" \
	'README.md 应当说明 TARGETS 留空=全部 target'
assert_contains "$README" "逗号" \
	'README.md 应当说明多个 target 用逗号或空格分隔'

#这一段必须落在"只编一个"这个动作上，不能只提 TARGETS 三个字就完事。
#取"如何只编一个 target"标题到下一个同级标题之间的正文来判，避免全文任意位置的
#TARGETS 字样（例如目录说明里顺带一提）骗过断言。
#根 README.md 的标题是一级（`# `），不是 targets/README.md 那种二级。
HOWTO_SECTION=$(readme_section "# 如何只编一个 target" "$ROOT_README")
assert_contains "$HOWTO_SECTION" "TARGETS" \
	'README.md 的"如何只编一个 target"一节应当点名 TARGETS 输入'
assert_contains "$HOWTO_SECTION" "留空" \
	'README.md 的"如何只编一个 target"一节应当说明留空=全部'

printf 'ok - docs/cleanup\n'
exit 0
