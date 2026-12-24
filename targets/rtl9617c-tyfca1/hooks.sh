#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

pre_config() {
	if ! UPDATE_PACKAGE "rtl9617c-pon-control" "JimLee1996/rtl9617c-pon-control" "fix/omci-optical-power"; then
		echo "::warning::UPDATE_PACKAGE rtl9617c-pon-control 执行失败，已跳过"
	else
		# 同名 feed 包会覆盖 package/ 下的替换，必须移除链接。
		rm -rf ./package/feeds/rtl9617c/rtl9617c-pon-control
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

	local TS_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/tailscale/Makefile" | head -n 1 || true)
	FIX "tailscale" "$TS_FILE" \
		sed -i '/\/files/d' "$TS_FILE"

	local RUST_FILE=$(find ./feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile" | head -n 1 || true)
	FIX "rust" "$RUST_FILE" \
		sed -i 's/ci-llvm=true/ci-llvm=false/g' "$RUST_FILE"

	local ROLE_SCRIPT="./package/base-files/files/etc/uci-defaults/95-rtl9617c-fttr-role"
	FIX "rtl9617c-fttr-role" "./package/base-files/files/etc/uci-defaults" \
		cp "$REPO_ROOT/targets/rtl9617c/95-rtl9617c-fttr-role" "$ROLE_SCRIPT"
	if [ ! -f "$ROLE_SCRIPT" ]; then
		echo "::warning::首启脚本未安装到 $ROLE_SCRIPT"
	fi
}
