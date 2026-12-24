#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 由 lib/hooks.sh source，cwd 是源码库根。

pre_config() {
	if ! UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"; then
		echo "::warning::UPDATE_PACKAGE easytier 执行失败，已跳过"
	fi

	# -O2 下 PE 固件约 7.3 KiB，超出 mailbox 前的 7168 字节窗口；-Os 约 5.8 KiB（CWRT-ALL #175）。
	FIX "rtl9617c-wfo-firmware-size" "./feeds/rtl9617c/rtl9617c-wfo/firmware/Makefile" \
		sed -i 's/-fomit-frame-pointer -O2 -DPE_UPLINK/-fomit-frame-pointer -Os -DPE_UPLINK/' \
		./feeds/rtl9617c/rtl9617c-wfo/firmware/Makefile

	# 该脚本正常工作时必然改写守卫文件，包进 FIX 会被误判成"无变化"。
	if ! ./feeds/rtl9617c/apply-luci-patches.sh; then
		echo "::warning::apply-luci-patches.sh 执行失败，已跳过"
	fi

	local PON_CONTROL_DIR="./feeds/rtl9617c/rtl9617c-pon-control"
	local HOOK_DIR
	HOOK_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
	if [ -d "$PON_CONTROL_DIR" ]; then
		FIX "rtl9617c-pon-optical-power" "$PON_CONTROL_DIR" \
			patch -d "$PON_CONTROL_DIR" -p1 -N < "$HOOK_DIR/patches/rtl9617c-pon-optical-power.patch"
	else
		echo "::warning::rtl9617c-pon-control 源码目录不存在，跳过光功率补丁"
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

	local HP_DIR=$(find ./feeds/luci/ -maxdepth 3 -type d -wholename "*/applications/luci-app-homeproxy" | head -n 1 || true)
	local HP_PATH="$HP_DIR/root/usr/share/rpcd/ucode/luci.homeproxy"
	FIX "homeproxy check" "$HP_PATH" \
		sed -i 's|www.google.com|www.google.com/generate_204|g' "$HP_PATH"

	local TS_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
	FIX "tailscale" "$TS_FILE" \
		sed -i '/\/files/d' "$TS_FILE"

	local RUST_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
	FIX "rust" "$RUST_FILE" \
		sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"
}
