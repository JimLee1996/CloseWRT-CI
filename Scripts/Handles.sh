#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

PKG_PATH="$GITHUB_WORKSPACE/wrt/package"
cd "$PKG_PATH" || exit 1

#内容哈希：文件取自身哈希，目录取全部文件的汇总哈希，用来判断修补是否真的生效
#sed 在"没有匹配到任何内容"时同样返回 0，光看退出码会把空转误报成修补成功
if command -v md5sum > /dev/null 2>&1; then
	CHECKSUM=(md5sum)
elif command -v sha256sum > /dev/null 2>&1; then
	CHECKSUM=(sha256sum)
else
	CHECKSUM=(shasum -a 256)
fi

hash_path() {
	if [ -d "$1" ]; then
		find "$1" -type f -exec "${CHECKSUM[@]}" {} + 2>/dev/null | sort | "${CHECKSUM[@]}" | cut -d' ' -f1
	elif [ -f "$1" ]; then
		"${CHECKSUM[@]}" "$1" | cut -d' ' -f1
	else
		echo "absent"
	fi
}

#修补命令统一入口：FIX <名称> <守卫路径> <命令...>
#守卫路径不存在时跳过；命令失败或未产生任何改动时发 ::warning:: 提示，但不中断后续流程
FIX_APPLIED=0
FIX_NOCHANGE=0
FIX_FAILED=0
FIX_SKIPPED=0

FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	if [ ! -d "$GUARD" ] && [ ! -f "$GUARD" ]; then
		FIX_SKIPPED=$((FIX_SKIPPED + 1))
		return 0
	fi

	local BEFORE AFTER
	BEFORE=$(hash_path "$GUARD")

	echo " "
	if "$@"; then
		AFTER=$(hash_path "$GUARD")
		if [ "$BEFORE" = "$AFTER" ]; then
			FIX_NOCHANGE=$((FIX_NOCHANGE + 1))
			echo "::warning::$NAME 修补命令执行成功，但 $GUARD 内容未变化，上游可能已改动"
			echo "$NAME unchanged; upstream may have changed."
		else
			FIX_APPLIED=$((FIX_APPLIED + 1))
			echo "$NAME has been fixed!"
		fi
	else
		FIX_FAILED=$((FIX_FAILED + 1))
		echo "::warning::$NAME 修补命令执行失败，已跳过"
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

#修补结果汇总：失败的项在 Actions 页面已有 ::warning:: 注解，这里再补一行便于速览
echo " "
echo "修补汇总：生效 $FIX_APPLIED 项，无变化 $FIX_NOCHANGE 项，失败 $FIX_FAILED 项，跳过 $FIX_SKIPPED 项（共 $((FIX_APPLIED + FIX_NOCHANGE + FIX_FAILED + FIX_SKIPPED)) 项）"
if [ "$FIX_FAILED" -gt 0 ] || [ "$FIX_NOCHANGE" -gt 0 ]; then
	echo "存在失败或无变化的修补项，请检查上方 ::warning:: 注解。"
fi
