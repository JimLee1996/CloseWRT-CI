#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

# 由 lib/hooks.sh source，cwd 是源码库根。

pre_config() {
	if ! UPDATE_PACKAGE "easytier" "EasyTier/luci-app-easytier" "main"; then
		echo "::warning::UPDATE_PACKAGE easytier 执行失败，已跳过"
	fi

	# 该脚本正常工作时必然改写守卫文件，包进 FIX 会被误判成"无变化"。
	if ! ./feeds/rtl9617c/apply-luci-patches.sh; then
		echo "::warning::apply-luci-patches.sh 执行失败，已跳过"
	fi
}

post_config() {
	FIX "luci-build-mark" "./feeds/luci/modules/luci-mod-status" \
		find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

	local CFG_FILE="./package/base-files/files/bin/config_generate"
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

	local TYFCA1_PACKAGES="-luci-app-rtl9617c-qos-v2 -openwrt-fttr -luci-app-fttr -kmod-tyfza1-cane-fpga -luci-app-homeproxy -luci-app-easytier -luci-app-frpc -luci-app-frps -luci-app-ddns-go -luci-app-rtp2httpd -ethtool -htop -tc-tiny -kmod-nft-tproxy -kmod-tun -kmod-inet-diag -kmod-sched-core -kmod-crypto-ccm -kmod-crypto-cmac -kmod-crypto-ctr -kmod-crypto-gcm -kmod-crypto-gf128 -kmod-crypto-ghash -kmod-crypto-hmac -kmod-crypto-rng -kmod-crypto-seqiv -kmod-crypto-sha512"
	FIX "tyfca1-device-packages" "./.config" \
		sed -i "s|^CONFIG_TARGET_DEVICE_PACKAGES_taurus_generic_DEVICE_tianyi_tyfca1_2p5g=\"\"$|CONFIG_TARGET_DEVICE_PACKAGES_taurus_generic_DEVICE_tianyi_tyfca1_2p5g=\"$TYFCA1_PACKAGES\"|" ./.config
	if ! grep -q '^CONFIG_TARGET_DEVICE_PACKAGES_taurus_generic_DEVICE_tianyi_tyfca1_2p5g="[^"]' ./.config; then
		echo "::warning::TYFCA1 负包列表未写入 .config，构建产物会保留全部扩展包"
	fi

	local ROLE_SCRIPT="./package/base-files/files/etc/uci-defaults/95-rtl9617c-fttr-role"
	FIX "rtl9617c-fttr-role" "./package/base-files/files/etc/uci-defaults" \
		cp "$REPO_ROOT/targets/rtl9617c/95-rtl9617c-fttr-role" "$ROLE_SCRIPT"
	if [ ! -f "$ROLE_SCRIPT" ]; then
		echo "::warning::首启脚本未安装到 $ROLE_SCRIPT"
	fi
}
