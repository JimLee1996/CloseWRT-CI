#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#配置后调用点：在 `cat` 配置之后、`make defconfig` 之前跑，cwd 是克隆下来的源码库根（./wrt/）。
#职责：源码改写（原 Scripts/Settings.sh）+ 修补内容（原 Scripts/Handles.sh:66-110）。
#本文件在 targets/mt7981、targets/mt7986 与 targets/rtl9617c 各存一份——这是刻意的重复，
#spec 明确各 target 的脚本独立，不抽公共文件；改一处时记得同步其余几处。
#rtl9617c 这份相对 MTK 两份删掉了 6 条在 rtl9617c 源码线上空转的 FIX（见下方逐条注释），
#并把 MTK 的 mtwifi-ssid 改写成 mac80211.uc 版本（改名 mac80211-ssid，因为已经不碰 mtwifi）。
#
#与 Scripts/Handles.sh 的差别只有路径基准：那边先 `cd package/` 再用 `../feeds/...`，
#这里固定以源码库根为 cwd（与 workflow 一致），所以路径统一写成 `./feeds/...`、`./package/...`。
#修补命令本身逐字搬运，未做"优化"。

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

#target 名取脚本所在目录的上两级：targets/<name>/scripts/post-config.sh
TARGET_NAME=$(basename -- "$(dirname -- "$(dirname -- "${BASH_SOURCE[0]}")")")

#---------------- 环境变量兜底 ----------------
#这些值由 workflow 的 env 注入；本地直跑时它们不存在，`set -u` 会在第一次引用处直接炸掉。
#兜成空串而不是伪造默认值：空值不会被误当成"CI 真的传了这个值"。
: "${WRT_IP:=}" "${WRT_NAME:=}" "${WRT_SSID:=}" "${WRT_WORD:=}"
: "${WRT_MARK:=}" "${WRT_DATE:=}" "${WRT_PACKAGE:=}"

#修补里反复用到的基准
CONFIG_FILE="./.config"

#---------------- 追加辅助 ----------------
#FIX 的修补命令不能带重定向（FIX 只接受命令与参数），所以把"往 .config 追加"包成函数
append_file_to_config() {
	cat "$1" >> "$CONFIG_FILE"
}

append_text_to_config() {
	echo -e "$1" >> "$CONFIG_FILE"
}

#---------------- 源码改写（原 Scripts/Settings.sh） ----------------
#原文件这里是裸命令；包进 FIX 后每条都有守卫、有变化判定、失败只告警不中断。
#
#本 target 删掉的 6 条（相对 targets/mt7981/scripts/post-config.sh）：
#  remove-attendedsysupgrade  六个 collection（luci/luci-light/luci-nginx/luci-ssl/
#                             luci-ssl-openssl/luci-layer2）全部已不再引用 attendedsysupgrade，
#                             sed 匹配不到任何行 —— 空转。
#  theme-argon                守卫路径结构性错误（真实路径是 feeds/luci/themes/luci-theme-argon/
#                             root/etc/config/argon），且 sed 模式与真实默认值对不上。
#  theme-aurora               luci-app-aurora-config 在两份源码库里都不存在 —— 守卫恒缺。
#  mini-diskmanager           luci-app-mini-diskmanager 同上 —— 守卫恒缺。
#  luci-app-frpc              frpc.js 现在写的是 ['tcp','kcp','quic','websocket','wss']，
#                             quic 已在列表中，旧模式匹配不到 —— 空转。
#  sing-box                   sed 用 /GO_PKG_TAGS:=\$(subst/! 排除动态拼装行，而 full 变体
#                             的 GO_PKG_TAGS 恰恰就是 $(subst 形式 —— 一行都改不到。
#留着空转的 FIX 只会每次构建刷一串 ::warning::，真出问题时反而淹掉有用的告警。

#修改immortalwrt.lan关联IP
FIX "luci-flash-ip" "./feeds/luci/modules/luci-mod-system" \
	find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

#添加编译日期标识
#注意：apply-luci-patches.sh（pre-config.sh 里调用）也改这个文件。两者靠不同的文本锚点
#区分——上游补丁动的是 _('Target Platform') 那一段，本 FIX 动的是 (luciversion || '') 那一行，
#不重叠；且 pre-config.sh 先跑、本文件后跑，补丁永远打在未改动的原文件上。
#不写行号：feeds/luci 跟的是 master，行号会漂，锚点不会。
FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
	find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改WIFI名称与加密方式（同时写入密码）
#本源码库没有 MTK 的 mtwifi-cfg-ucode，默认 SSID/加密由 wifi-scripts 的 mac80211.uc 生成。
#三处各锚定到自己的键名，不碰文件里其他同名片段：
#  :137 set ${si}.ssid='${defaults?.ssid || "ImmortalWrt"}'
#  :138 set ${si}.encryption='${defaults?.encryption || encryption}'
#  :139 set ${si}.key='${defaults?.key || ""}'
#单引号里的整段被替换，因此 SSID 的默认值 "ImmortalWrt"、加密的 band 推导逻辑、
#空 key 都会被一并覆盖——这正是要的效果：四台 TYFZA1 开箱即用同一个 SSID/密码。
WIFI_FILE="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
FIX "mac80211-ssid" "$WIFI_FILE" \
	sed -i "s|\(set \${si}\.ssid=\)'[^']*'|\1'$WRT_SSID'|; s|\(set \${si}\.encryption=\)'[^']*'|\1'psk2+ccmp'|; s|\(set \${si}\.key=\)'[^']*'|\1'$WRT_WORD'|" "$WIFI_FILE"

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
FIX "config-generate-ip" "$CFG_FILE" \
	sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
#修改默认主机名
FIX "config-generate-hostname" "$CFG_FILE" \
	sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"

#---------------- 修补内容（原 Scripts/Handles.sh:66-110） ----------------
#守卫路径逐个照搬：仍是每个修补原本瞄准的那个文件或目录。

#修复HomeProxy的google检测
HP_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
HP_PATH="$HP_DIR/root/usr/share/rpcd/ucode/luci.homeproxy"
FIX "homeproxy check" "$HP_PATH" \
	sed -i 's|www.google.com|www.google.com/generate_204|g' "$HP_PATH"

#修复TailScale配置文件冲突
#守卫是 feeds 里 tailscale 包的 Makefile；本 target 没有选中 tailscale，该包可能不在
#feeds 的安装路径上，此时 FIX 记"跳过"，不告警。留着是因为它零成本，且将来加 tailscale 时直接生效。
TS_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
FIX "tailscale" "$TS_FILE" \
	sed -i '/\/files/d' "$TS_FILE"

#修复Rust编译失败
RUST_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
FIX "rust" "$RUST_FILE" \
	sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"

#---------------- 私有扩展点 ----------------
#可选扩展配置：targets/<name>/private.config，有则追加，无则静默跳过。
#按 target 查找（不是全局一份），这样一个 target 的私有配置不会漏到另一个 target。
PRIVATE_CONFIG="$REPO_ROOT/targets/$TARGET_NAME/private.config"
if [ -f "$PRIVATE_CONFIG" ]; then
	echo "Applying private configurations from $PRIVATE_CONFIG..."
	FIX "private.config" "$CONFIG_FILE" append_file_to_config "$PRIVATE_CONFIG"
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	FIX "wrt-package" "$CONFIG_FILE" append_text_to_config "$WRT_PACKAGE"
fi

#修补结果汇总：失败的项在 Actions 页面已有 ::warning:: 注解，这里再补一行便于速览
FIX_SUMMARY
