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
	FIX "luci-flash-ip" "./feeds/luci/modules/luci-mod-system" \
		find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +

	FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
		find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

	local WIFI_FILE="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
	FIX "mac80211-ssid" "$WIFI_FILE" \
		sed -i "s|\(set \${si}\.ssid=\)'[^']*'|\1'$WRT_SSID'|; s|\(set \${si}\.encryption=\)'[^']*'|\1'psk2+ccmp'|; s|\(set \${si}\.key=\)'[^']*'|\1'$WRT_WORD'|" "$WIFI_FILE"

	local CFG_FILE="./package/base-files/files/bin/config_generate"
	FIX "config-generate-ip" "$CFG_FILE" \
		sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG_FILE"
	FIX "config-generate-hostname" "$CFG_FILE" \
		sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" "$CFG_FILE"
	# timezone 与 zonename 必须成对改，否则 LuCI 显示不一致。
	FIX "config-generate-timezone" "$CFG_FILE" \
		sed -i "s/timezone='.*'/timezone='CST-8'/g" "$CFG_FILE"
	FIX "config-generate-zonename" "$CFG_FILE" \
		sed -i "s/zonename='.*'/zonename='Asia\/Shanghai'/g" "$CFG_FILE"

	local HP_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
	local HP_PATH="$HP_DIR/root/usr/share/rpcd/ucode/luci.homeproxy"
	FIX "homeproxy check" "$HP_PATH" \
		sed -i 's|www.google.com|www.google.com/generate_204|g' "$HP_PATH"

	local SING_BOX_TAGS=${SING_BOX_TAGS:-with_clash_api,with_gvisor,with_quic,with_utls,with_wireguard}
	local SB_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/sing-box/Makefile" | head -n 1 || true)
	FIX_SING_BOX() {
		sed -i "/GO_PKG_TAGS:=\$(subst/! s|^[[:space:]]*GO_PKG_TAGS:=.*|  GO_PKG_TAGS:=$SING_BOX_TAGS|" "$SB_FILE"
	}
	FIX "sing-box" "$SB_FILE" FIX_SING_BOX
}
