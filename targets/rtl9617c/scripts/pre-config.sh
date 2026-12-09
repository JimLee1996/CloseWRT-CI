#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#配置前调用点：在 `cat` 配置之前跑，cwd 是克隆下来的源码库根（./wrt/）。
#职责：改 feeds、改包源码（原 Scripts/Packages.sh 的 UPDATE_PACKAGE / UPDATE_VERSION）。
#本文件在 targets/mt7981、targets/mt7986 与 targets/rtl9617c 各存一份——这是刻意的重复，
#spec 明确各 target 的脚本独立，不抽公共文件；改一处时记得同步其余几处。
#rtl9617c 这份与 MTK 两份的差别见文件末尾的 apply-luci-patches.sh 调用点。
#
#与 Scripts/Packages.sh 的差别只有两处，都是路径基准：
#  原脚本由 workflow 先 `cd ./wrt/package/` 再执行，函数体里因此用 `../feeds/...` 和 `./`；
#  本调用点固定以源码库根为 cwd，所以函数体里的基准路径改写为 `./feeds/...` 与 `./package/`。
#函数逻辑本身逐字搬运，未做"优化"。

set -euo pipefail

#---------------- 路径推导 ----------------
#workflow 调用时 cwd 是 ./wrt/，仓库根在 $GITHUB_WORKSPACE；
#本地直跑没有 $GITHUB_WORKSPACE，回退到脚本自身相对路径：targets/<name>/scripts/../../../.. = 仓库根。
#两种方式都取不到（lib/fix.sh 不存在）时直接失败——静默跳过修补比报错更危险。
if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -f "$GITHUB_WORKSPACE/lib/fix.sh" ]; then
	REPO_ROOT=$GITHUB_WORKSPACE
else
	REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)
fi

if [ ! -f "$REPO_ROOT/lib/fix.sh" ]; then
	echo "::error::找不到 $REPO_ROOT/lib/fix.sh，无法加载修补机制"
	exit 1
fi

# shellcheck source=lib/fix.sh
. "$REPO_ROOT/lib/fix.sh"

#target 名取脚本所在目录的上两级：targets/<name>/scripts/pre-config.sh
TARGET_NAME=$(basename -- "$(dirname -- "$(dirname -- "${BASH_SOURCE[0]}")")")

#---------------- 安装和更新软件包 ----------------
UPDATE_PACKAGE() {
	local PKG_NAME=$1
	local PKG_REPO=$2
	local PKG_BRANCH=$3
	#原脚本写 $4 / $5，缺参数时在本调用点的 set -u 下会直接炸掉整个脚本；
	#兜成空串后行为与原来完全一致（原来缺参数也只是得到空值），只是不再中断。
	local PKG_SPECIAL=${4:-}
	local PKG_LIST=("$PKG_NAME" ${5:-})  # 第5个参数为自定义名称列表
	local REPO_NAME=${PKG_REPO#*/}

	echo " "

	# 删除本地可能存在的不同名称的软件包
	for NAME in "${PKG_LIST[@]}"; do
		# 查找匹配的目录
		echo "Search directory: $NAME"
		local FOUND_DIRS=$(find ./feeds/luci/ ./feeds/packages/ -maxdepth 3 -type d -iname "*$NAME*" 2>/dev/null)

		# 删除找到的目录
		if [ -n "$FOUND_DIRS" ]; then
			while read -r DIR; do
				rm -rf "$DIR"
				echo "Delete directory: $DIR"
			done <<< "$FOUND_DIRS"
		else
			echo "Not fonud directory: $NAME"
		fi
	done

	# 克隆 GitHub 仓库
	git clone --depth=1 --single-branch --branch "$PKG_BRANCH" "https://github.com/$PKG_REPO.git" "/tmp/$REPO_NAME"

	# 处理克隆的仓库
	if [[ "$PKG_SPECIAL" == "pkg" ]]; then
		find /tmp/$REPO_NAME/*/ -maxdepth 3 -type d -iname "*$PKG_NAME*" -prune -exec cp -rf {} ./package/ \;
		rm -rf /tmp/$REPO_NAME/
	elif [[ "$PKG_SPECIAL" == "name" ]]; then
		mv -f /tmp/$REPO_NAME ./package/$PKG_NAME
	else
		mv /tmp/$REPO_NAME ./package/$REPO_NAME
	fi
}

# 调用示例
# UPDATE_PACKAGE "OpenAppFilter" "destan19/OpenAppFilter" "master" "" "custom_name1 custom_name2"
# UPDATE_PACKAGE "open-app-filter" "destan19/OpenAppFilter" "master" "" "luci-app-appfilter oaf" 这样会把原有的open-app-filter，luci-app-appfilter，oaf相关组件删除，不会出现coremark错误。

# UPDATE_PACKAGE "包名" "项目地址" "项目分支" "pkg/name，可选，pkg为从大杂烩中单独提取包名插件；name为重命名为包名"
# UPDATE_PACKAGE "argon" "sbwml/luci-theme-argon" "openwrt-25.12"
# UPDATE_PACKAGE "shadcn" "eamonxg/luci-theme-shadcn" "main"
# UPDATE_PACKAGE "aurora" "eamonxg/luci-theme-aurora" "master"
# UPDATE_PACKAGE "aurora-config" "eamonxg/luci-app-aurora-config" "master"
# UPDATE_PACKAGE "kucat" "sirpdboy/luci-theme-kucat" "master"
# UPDATE_PACKAGE "kucat-config" "sirpdboy/luci-app-kucat-config" "master"

# UPDATE_PACKAGE "homeproxy" "VIKINGYFY/homeproxy" "main"
# UPDATE_PACKAGE "momo" "nikkinikki-org/OpenWrt-momo" "main"
# UPDATE_PACKAGE "nikki" "nikkinikki-org/OpenWrt-nikki" "main"
# UPDATE_PACKAGE "openclash" "vernesong/OpenClash" "dev" "pkg"
# UPDATE_PACKAGE "passwall" "Openwrt-Passwall/openwrt-passwall" "main" "pkg"
# UPDATE_PACKAGE "passwall2" "Openwrt-Passwall/openwrt-passwall2" "main" "pkg"

# UPDATE_PACKAGE "luci-app-tailscale" "asvow/luci-app-tailscale" "main"

#UPDATE_PACKAGE "athena-led" "unraveloop/JDC-AX6600-Athena-LED-Controller" "main"
# UPDATE_PACKAGE "ddns-go" "sirpdboy/luci-app-ddns-go" "main"
# UPDATE_PACKAGE "diskman" "sbwml/luci-app-diskman" "main"
# UPDATE_PACKAGE "diskmanager" "4IceG/luci-app-mini-diskmanager" "main"
# UPDATE_PACKAGE "mosdns" "sbwml/luci-app-mosdns" "v5" "" "v2dat"
# UPDATE_PACKAGE "netspeedtest" "sirpdboy/netspeedtest" "main" "" "homebox ookla-speedtest"
# UPDATE_PACKAGE "netwizard" "sirpdboy/luci-app-netwizard" "main"
# UPDATE_PACKAGE "openlist2" "sbwml/luci-app-openlist2" "main"
# UPDATE_PACKAGE "partexp" "sirpdboy/luci-app-partexp" "main"
# UPDATE_PACKAGE "qbittorrent" "sbwml/luci-app-qbittorrent" "master" "" "qt6base qt6tools rblibtorrent"
# UPDATE_PACKAGE "qmodem" "FUjr/QModem" "main"
# UPDATE_PACKAGE "quickfile" "sbwml/luci-app-quickfile" "main"
# UPDATE_PACKAGE "timecontrol" "sirpdboy/luci-app-timecontrol" "main"
# UPDATE_PACKAGE "viking" "VIKINGYFY/packages" "main" "" "gecoosac luci-app-timewol luci-app-wolplus"
# UPDATE_PACKAGE "vnt" "lmq8267/luci-app-vnt" "main"

#更新软件包版本
UPDATE_VERSION() {
	local PKG_NAME=$1
	local PKG_MARK=${2:-false}
	local PKG_FILES=$(find ./package/ ./feeds/packages/ -maxdepth 3 -type f -wholename "*/$PKG_NAME/Makefile")

	if [ -z "$PKG_FILES" ]; then
		echo "$PKG_NAME not found!"
		return
	fi

	echo -e "\n$PKG_NAME version update has started!"

	for PKG_FILE in $PKG_FILES; do
		local PKG_REPO=$(grep -Po "PKG_SOURCE_URL:=https://.*github.com/\K[^/]+/[^/]+(?=.*)" $PKG_FILE)
		local PKG_TAG=$(curl -sL "https://api.github.com/repos/$PKG_REPO/releases" | jq -r "map(select(.prerelease == $PKG_MARK)) | first | .tag_name")

		local OLD_VER=$(grep -Po "PKG_VERSION:=\K.*" "$PKG_FILE")
		local OLD_URL=$(grep -Po "PKG_SOURCE_URL:=\K.*" "$PKG_FILE")
		local OLD_FILE=$(grep -Po "PKG_SOURCE:=\K.*" "$PKG_FILE")
		local OLD_HASH=$(grep -Po "PKG_HASH:=\K.*" "$PKG_FILE")

		local PKG_URL=$([[ "$OLD_URL" == *"releases"* ]] && echo "${OLD_URL%/}/$OLD_FILE" || echo "${OLD_URL%/}")

		local NEW_VER=$(echo $PKG_TAG | sed -E 's/[^0-9]+/\./g; s/^\.|\.$//g')
		local NEW_URL=$(echo $PKG_URL | sed "s/\$(PKG_VERSION)/$NEW_VER/g; s/\$(PKG_NAME)/$PKG_NAME/g")
		local NEW_HASH=$(curl -sL "$NEW_URL" | sha256sum | cut -d ' ' -f 1)

		echo "old version: $OLD_VER $OLD_HASH"
		echo "new version: $NEW_VER $NEW_HASH"

		if [[ "$NEW_VER" =~ ^[0-9].* ]] && dpkg --compare-versions "$OLD_VER" lt "$NEW_VER"; then
			sed -i "s/PKG_VERSION:=.*/PKG_VERSION:=$NEW_VER/g" "$PKG_FILE"
			sed -i "s/PKG_HASH:=.*/PKG_HASH:=$NEW_HASH/g" "$PKG_FILE"
			echo "$PKG_FILE version has been updated!"
		else
			echo "$PKG_FILE version is already the latest!"
		fi
	done
}

#UPDATE_VERSION "软件包名" "测试版，true，可选，默认为否"
#UPDATE_VERSION "sing-box"

#---------------- 调用 ----------------
#用 `if ! ...` 包住：函数被当作条件执行时 bash 会关掉 errexit，
#于是克隆失败、mv 失败等都只让这一条调用失效，不会拖垮整个调用点——
#这正是原脚本没有 `set -e` 时的行为，加上 set -e 后必须显式保住。
if ! UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"; then
	echo "::warning::UPDATE_PACKAGE easytier 执行失败，已跳过"
fi

#---------------- 上游 PE 固件体积修补 ----------------
#rtl9617c-wfo 的 PE 固件把 mailbox 钉在 IMEM 偏移 0x2000（kmod 侧 PE_PROBE_MAILBOX 同值），
#链接脚本因此要求代码段收在 0xbfc02000 之前：从 0xbfc00400 起算只有 7168 字节可用。
#上游 firmware/Makefile 用 -O2，clang 19/22 下代码段约 7.3 KiB，链接期直接触发
#「PE code overlaps mailbox」断言，整个 rtl9617c-wfo 包编译失败（2026-12-08 的 CWRT-ALL #175）。
#-Os 在同样源码上约 5.8 KiB，留出约 1.3 KiB 余量，ISA 也不变（check_pe_isa.py 仍通过）。
#改的是 feeds 里的构建期副本，不动上游仓库；上游若自行改用 -Os，本修补会退化为「无变化」告警。
#锚点带上 -fomit-frame-pointer，避免误伤文件里其他 -O2（比如将来新增的 host 工具）。
FIX "rtl9617c-wfo-firmware-size" "./feeds/rtl9617c/rtl9617c-wfo/firmware/Makefile" \
	sed -i 's/-fomit-frame-pointer -O2 -DPE_UPLINK/-fomit-frame-pointer -Os -DPE_UPLINK/' \
	./feeds/rtl9617c/rtl9617c-wfo/firmware/Makefile

#---------------- 上游 LuCI 补丁 ----------------
#rtl9617c feed 自带 apply-luci-patches.sh：给 feeds/luci 打补丁，让 LuCI 首页展示
#SoC 温度与 TRNG 熵源（改 modules/luci-mod-status 下的 10_system.js 与 ACL 文件）。
#上游 README 把它列为可选步骤，本 target 启用它——这正是该源码线的特色之一。
#
#为什么用裸 if ! 而不是包成 FIX：
#  FIX 的成功判据是「守卫路径哈希未变」+「命令返回 0」。这个脚本的正常行为恰恰是
#  改写 feeds/luci 里的文件，哈希必变，会被 FIX 判成 FIX_NOCHANGE 并刷 ::warning::，
#  而它的真实结果（applied / already applied / does not apply）只能从脚本自己的输出读。
#  所以按 UPDATE_PACKAGE 的既有做法，用 if ! ... fi 包住：失败只告警，不拖垮调用点。
#
#时机：必须在 `./scripts/feeds update -a` 之后（脚本要求 feeds/luci 已存在），
#  且必须在 post-config.sh 的 luci-build-mark 之前（两者都改 10_system.js）。
#  workflow 里 Update Feeds 步骤先于本调用点，两个条件都满足。
if ! ./feeds/rtl9617c/apply-luci-patches.sh; then
	echo "::warning::apply-luci-patches.sh 执行失败，已跳过"
fi

#---------------- 私有扩展点 ----------------
#可选扩展脚本：targets/<name>/scripts/private.sh，有则 source，无则静默跳过。
#按 target 查找（不是全局一份），这样一个 target 的私有动作不会漏到另一个 target。
PRIVATE_SCRIPT="$REPO_ROOT/targets/$TARGET_NAME/scripts/private.sh"
if [ -f "$PRIVATE_SCRIPT" ]; then
	echo "加载私有扩展脚本：$PRIVATE_SCRIPT"
	# shellcheck disable=SC1090
	. "$PRIVATE_SCRIPT"
fi

#调用点契约要求两个脚本都以汇总收尾。UPDATE_PACKAGE / UPDATE_VERSION 不是"守卫路径 + 修补命令"
#形式的补丁，不经过 FIX 记账，所以这里正常读数是 0 项；保留调用是为了让两个调用点的收尾一致。
FIX_SUMMARY
