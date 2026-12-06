#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#配置后调用点：在 `cat` 配置之后、`make defconfig` 之前跑，cwd 是克隆下来的源码库根（./wrt/）。
#职责：源码改写（原 Scripts/Settings.sh）+ 修补内容（原 Scripts/Handles.sh:66-110）。
#本文件在 targets/mt7981 与 targets/mt7986 各存一份且内容完全相同——这是刻意的重复，
#spec 明确各 target 的脚本独立，不抽公共文件；改一处时记得同步另一处。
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

#修补里反复用到的两个基准
PKG_PATH="./package"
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

#移除luci-app-attendedsysupgrade
FIX "remove-attendedsysupgrade" "./feeds/luci/collections" \
	find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +

# #修改默认主题
# find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +

#修改immortalwrt.lan关联IP
FIX "luci-flash-ip" "./feeds/luci/modules/luci-mod-system" \
	find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

#添加编译日期标识
FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
	find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改WIFI名称与加密方式（同时写入密码）
#原文件的 `if [ -f "$WIFI_FILE" ]` 由 FIX 的守卫取代：守卫不存在即跳过，语义等价且更省事
WIFI_FILE="./package/mtk/applications/mtwifi-cfg-ucode/files/lib/wifi/mtwifi.uc"
FIX "mtwifi-ssid" "$WIFI_FILE" \
	sed -i "s/ImmortalWrt/$WRT_SSID/g; s/\"none\"/\"psk2+ccmp\", \"key\": \"$WRT_WORD\"/" "$WIFI_FILE"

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

#修改argon主题字体和颜色
ARGON_FILE="$PKG_PATH/luci-theme-argon/luci-app-argon-config/root/etc/config/argon"
FIX "theme-argon" "$ARGON_FILE" \
	sed -i "s/primary '.*'/primary '#31a1a1'/; s/'0.2'/'0.5'/; s/'none'/'bing'/; s/'600'/'normal'/" "$ARGON_FILE"

#修改aurora菜单式样
AURORA_PATH="$PKG_PATH/luci-app-aurora-config/root/usr/share/aurora"
FIX "theme-aurora" "$AURORA_PATH" \
	find "$AURORA_PATH" -type f -name "*.template" -exec sed -i "s/nav_type '.*'/nav_type 'dropdown'/g" {} +

#修改mini-diskmanager菜单位置
MDM_FILE="$PKG_PATH/luci-app-mini-diskmanager/root/usr/share/luci/menu.d/luci-app-mini-diskmanager.json"
FIX "mini-diskmanager" "$MDM_FILE" \
	sed -i "s/services/system/g" "$MDM_FILE"

#修复TailScale配置文件冲突
TS_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
FIX "tailscale" "$TS_FILE" \
	sed -i '/\/files/d' "$TS_FILE"

#修复Rust编译失败
RUST_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
FIX "rust" "$RUST_FILE" \
	sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"

#修复Frpc配置文件
FRPC_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-frpc" | head -n 1 || true)
FRPC_PATH="$FRPC_DIR/htdocs/luci-static/resources/view/frpc.js"
FIX "luci-app-frpc" "$FRPC_PATH" \
	sed -i "s|'tcp', 'kcp', 'websocket'|'tcp', 'kcp', 'websocket', 'quic'|g" "$FRPC_PATH"

#修改sing-box(full变体)的GO_PKG_TAGS，避免完整编译生成过大二进制
SING_BOX_TAGS=${SING_BOX_TAGS:-with_clash_api,with_gvisor,with_quic,with_utls,with_wireguard}
SB_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/sing-box/Makefile" | head -n 1 || true)
FIX_SING_BOX() {
	#只替换"非 $(subst"的硬编码 GO_PKG_TAGS 行(full变体)，tiny 变体的动态拼装行原样保留
	sed -i "/GO_PKG_TAGS:=\$(subst/! s|^[[:space:]]*GO_PKG_TAGS:=.*|  GO_PKG_TAGS:=$SING_BOX_TAGS|" "$SB_FILE"
}
FIX "sing-box" "$SB_FILE" FIX_SING_BOX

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
