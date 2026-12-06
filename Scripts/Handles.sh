#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

PKG_PATH="$GITHUB_WORKSPACE/wrt/package"
cd "$PKG_PATH" || exit 1

#修补命令统一入口：FIX <名称> <守卫路径> <命令...>
#守卫路径不存在时跳过；命令失败时提示但不中断后续流程
FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	if [ ! -d "$GUARD" ] && [ ! -f "$GUARD" ]; then
		return 0
	fi

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

#修复HomeProxy的google检测
HP_DIR=$(find ../feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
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
TS_FILE=$(find ../feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
FIX "tailscale" "$TS_FILE" \
	sed -i '/\/files/d' "$TS_FILE"

#修复Rust编译失败
RUST_FILE=$(find ../feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
FIX "rust" "$RUST_FILE" \
	sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"

#修复Frpc配置文件
FRPC_DIR=$(find ../feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-frpc" | head -n 1 || true)
FRPC_PATH="$FRPC_DIR/htdocs/luci-static/resources/view/frpc.js"
FIX "luci-app-frpc" "$FRPC_PATH" \
	sed -i "s|'tcp', 'kcp', 'websocket'|'tcp', 'kcp', 'websocket', 'quic'|g" "$FRPC_PATH"

#修改sing-box(full变体)的GO_PKG_TAGS，避免完整编译生成过大二进制
SING_BOX_TAGS=${SING_BOX_TAGS:-with_clash_api,with_gvisor,with_quic,with_utls,with_wireguard}
SB_FILE=$(find ../feeds/packages/ -maxdepth 3 -type f -wholename "*/sing-box/Makefile" | head -n 1 || true)
FIX_SING_BOX() {
	#只替换"非 $(subst"的硬编码 GO_PKG_TAGS 行(full变体)，tiny 变体的动态拼装行原样保留
	sed -i "/GO_PKG_TAGS:=\$(subst/! s|^[[:space:]]*GO_PKG_TAGS:=.*|  GO_PKG_TAGS:=$SING_BOX_TAGS|" "$SB_FILE"
}
FIX "sing-box" "$SB_FILE" FIX_SING_BOX
