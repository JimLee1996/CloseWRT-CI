#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#配置后调用点：在 `cat` 配置之后、`make defconfig` 之前跑，cwd 是克隆下来的源码库根（./wrt/）。
#职责：源码改写（原 Scripts/Settings.sh）+ 修补内容（原 Scripts/Handles.sh:66-110）。
#本文件在 targets/mt7981、targets/mt7986、targets/rtl9617c 与 targets/an7581 各存一份——
#这是刻意的重复，spec 明确各 target 的脚本独立，不抽公共文件；改一处时记得同步其余几处。
#
#an7581 这份相对 rtl9617c 的差别：
#  - 删掉 7 条在 ponwrt selfbuild 上不成立的 FIX（见下方逐条注释）；
#  - 新增 config-generate-timezone（ponwrt 默认 GMT0 / UTC，本仓库统一 CST-8 / Asia/Shanghai）；
#  - 其余（luci-flash-ip、luci-build-mark、mac80211-ssid、IP、主机名、homeproxy、sing-box）逐字保留。
#
#WED / NPU 的兼容补丁由 selfbuild 自带（target/linux/airoha/patches-* 与 994/995 系列），
#本仓库不重复打：再打一遍会与上游冲突，也会让"这条源码线的行为"散落在两个仓库里。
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
#本 target 删掉的 7 条（相对 targets/mt7981/scripts/post-config.sh）：
#  remove-attendedsysupgrade  ponwrt 的 luci collection 已不再引用 attendedsysupgrade，
#                             sed 匹配不到任何行 —— 空转。
#  theme-argon                ponwrt 没有 luci-theme-argon 的默认配置路径 —— 守卫恒缺。
#  theme-aurora               luci-app-aurora-config 在 ponwrt 上不存在 —— 守卫恒缺。
#  mini-diskmanager           luci-app-mini-diskmanager 同上 —— 守卫恒缺。
#  luci-app-frpc              frpc.js 已把 quic 写进列表，旧模式匹配不到 —— 空转。
#  rust                       ponwrt 的 rust feed 已不是 ci-llvm=true 的写法，且本仓库
#                             用 .github/scripts/prepare-rust.sh 复用 Runner 的 Rust，
#                             这条修补没有作用点。
#  tailscale                  本 target 不选 tailscale，改了也不会被编进去；
#                             留着只是去改一个不参与构建的 Makefile，徒增噪音。
#留着空转的 FIX 只会每次构建刷一串 ::warning::，真出问题时反而淹掉有用的告警。

#修改immortalwrt.lan关联IP
FIX "luci-flash-ip" "./feeds/luci/modules/luci-mod-system" \
	find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

#添加编译日期标识
#不写行号：feeds/luci 跟的是 master，行号会漂，锚点不会。
FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
	find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改WIFI名称与加密方式（同时写入密码）
#ponwrt 没有 MTK 的 mtwifi-cfg-ucode，默认 SSID/加密由 wifi-scripts 的 mac80211.uc 生成。
#三处各锚定到自己的键名，不碰文件里其他同名片段：
#  set ${si}.ssid='${defaults?.ssid || "ImmortalWrt"}'
#  set ${si}.encryption='${defaults?.encryption || encryption}'
#  set ${si}.key='${defaults?.key || ""}'
#单引号里的整段被替换，因此 SSID 的默认值、加密的 band 推导逻辑、空 key 都会被一并覆盖。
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
#修改默认时区
#ponwrt 的默认值是 timezone='GMT0' / zonename='UTC'。两者是一组，只改 timezone
#会让 LuCI 显示一个与 zonename 不一致的值，所以拆成两条 FIX 一起改、各自锚定到键名。
FIX "config-generate-timezone" "$CFG_FILE" \
	sed -i "s/timezone='.*'/timezone='CST-8'/g" "$CFG_FILE"
FIX "config-generate-zonename" "$CFG_FILE" \
	sed -i "s/zonename='.*'/zonename='Asia\/Shanghai'/g" "$CFG_FILE"

#让 per-device rootfs 接受未签名的包索引
#本 target 按 ADR-0008 关掉了 CONFIG_SIGNED_PACKAGES，merge-index 因此产出一份没有
#签名的 packages.adb。apk 3.x 读到未签名索引时只打印 WARNING: ... UNTRUSTED signature，
#随后把整个仓库当作不可用——索引里的包全部报 "no such package"。
#package/Makefile 的 apk_install_rootfs 已经按 CONFIG_SIGNED_PACKAGES 补了
#--allow-untrusted，但 include/image.mk 的 apk_target（target-dir-% 用它给每台设备
#增删 DEVICE_PACKAGES）漏了同一个开关：rootfs 缓存里已有的 =y 包不受影响，
#只有必须从索引安装的 =m 包（kmod、wpad、fitblk 等）会失败。
#这里只补 apk_target 的那一行，不碰其他 apk 调用；写法与 package/Makefile 保持一致，
#上游把 SIGNED_PACKAGES 打开时该参数会自动消失。
FIX "apk-target-allow-untrusted" "./include/image.mk" \
	sed -i '/^[[:space:]]*--repositories-file \/dev\/null --repository file:\/\/\$(PACKAGE_DIR_ALL)\/packages\.adb[[:space:]]*$/{
		/--allow-untrusted/! s|[[:space:]]*$| $(if $(CONFIG_SIGNED_PACKAGES),,--allow-untrusted)|
	}' ./include/image.mk

#---------------- 修补内容（原 Scripts/Handles.sh:66-110） ----------------
#守卫路径逐个照搬：仍是每个修补原本瞄准的那个文件或目录。

#修复HomeProxy的google检测
HP_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
HP_PATH="$HP_DIR/root/usr/share/rpcd/ucode/luci.homeproxy"
FIX "homeproxy check" "$HP_PATH" \
	sed -i 's|www.google.com|www.google.com/generate_204|g' "$HP_PATH"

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
