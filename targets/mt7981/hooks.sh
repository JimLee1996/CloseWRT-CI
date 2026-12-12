#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 由 lib/hooks.sh source，cwd 是源码库根。

pre_config() {
	if ! UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"; then
		echo "::warning::UPDATE_PACKAGE easytier 执行失败，已跳过"
	fi
}

post_config() {
	local PKG_PATH="./package"

	FIX "remove-attendedsysupgrade" "./feeds/luci/collections" \
		find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +

	FIX "luci-flash-ip" "./feeds/luci/modules/luci-mod-system" \
		find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

	FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
		find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

	local WIFI_FILE="./package/mtk/applications/mtwifi-cfg-ucode/files/lib/wifi/mtwifi.uc"
	FIX "mtwifi-ssid" "$WIFI_FILE" \
		sed -i "s/ImmortalWrt/$WRT_SSID/g; s/\"none\"/\"psk2+ccmp\", \"key\": \"$WRT_WORD\"/" "$WIFI_FILE"

	local CFG_FILE="./package/base-files/files/bin/config_generate"
	FIX "config-generate-ip" "$CFG_FILE" \
		sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
	FIX "config-generate-hostname" "$CFG_FILE" \
		sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"

	local HP_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
	local HP_PATH="$HP_DIR/root/usr/share/rpcd/ucode/luci.homeproxy"
	FIX "homeproxy check" "$HP_PATH" \
		sed -i 's|www.google.com|www.google.com/generate_204|g' "$HP_PATH"

	local ARGON_FILE="$PKG_PATH/luci-theme-argon/luci-app-argon-config/root/etc/config/argon"
	FIX "theme-argon" "$ARGON_FILE" \
		sed -i "s/primary '.*'/primary '#31a1a1'/; s/'0.2'/'0.5'/; s/'none'/'bing'/; s/'600'/'normal'/" "$ARGON_FILE"

	local AURORA_PATH="$PKG_PATH/luci-app-aurora-config/root/usr/share/aurora"
	FIX "theme-aurora" "$AURORA_PATH" \
		find "$AURORA_PATH" -type f -name "*.template" -exec sed -i "s/nav_type '.*'/nav_type 'dropdown'/g" {} +

	local MDM_FILE="$PKG_PATH/luci-app-mini-diskmanager/root/usr/share/luci/menu.d/luci-app-mini-diskmanager.json"
	FIX "mini-diskmanager" "$MDM_FILE" \
		sed -i "s/services/system/g" "$MDM_FILE"

	local TS_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
	FIX "tailscale" "$TS_FILE" \
		sed -i '/\/files/d' "$TS_FILE"

	local RUST_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
	FIX "rust" "$RUST_FILE" \
		sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"

	local FRPC_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-frpc" | head -n 1 || true)
	local FRPC_PATH="$FRPC_DIR/htdocs/luci-static/resources/view/frpc.js"
	FIX "luci-app-frpc" "$FRPC_PATH" \
		sed -i "s|'tcp', 'kcp', 'websocket'|'tcp', 'kcp', 'websocket', 'quic'|g" "$FRPC_PATH"

	local SING_BOX_TAGS=${SING_BOX_TAGS:-with_clash_api,with_gvisor,with_quic,with_utls,with_wireguard}
	local SB_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/sing-box/Makefile" | head -n 1 || true)
	FIX_SING_BOX() {
		sed -i "/GO_PKG_TAGS:=\$(subst/! s|^[[:space:]]*GO_PKG_TAGS:=.*|  GO_PKG_TAGS:=$SING_BOX_TAGS|" "$SB_FILE"
	}
	FIX "sing-box" "$SB_FILE" FIX_SING_BOX
}
