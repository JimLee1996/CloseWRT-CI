#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#用 Runner 自带的 Rust 工具链替代 OpenWrt 的源码引导，
#跳过 rustc 源码下载与完整自举（本仓库中耗时最长的一步）。
#必须位于 ./wrt/ 下执行，且在 make defconfig 之后、make download 之前。

set -euo pipefail

RUST_FEED="$PWD/feeds/packages/lang/rust"
RUST_MAKEFILE="$RUST_FEED/Makefile"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

if [ ! -f "$RUST_MAKEFILE" ]; then
	echo "rust feed is missing; keeping the default source bootstrap"
	exit 0
fi

#向 feed 询问目标三元组，保证 CI 与 OpenWrt 使用同一套映射
RUST_TARGET=$(make --no-print-directory -s -f - TOPDIR="$PWD" ci-rust-target <<'MAKE'
include $(TOPDIR)/rules.mk
include $(TOPDIR)/feeds/packages/lang/rust/rust-values.mk
.PHONY: ci-rust-target
ci-rust-target:
	@printf '%s\n' '$(RUSTC_TARGET_ARCH)'
MAKE
)
if [ -z "$RUST_TARGET" ]; then
	echo "failed to resolve the Rust target triple from the feed" >&2
	exit 1
fi

RUSTUP_BIN=$(command -v rustup || true)
if [ -z "$RUSTUP_BIN" ]; then
	for candidate in "$HOME/.cargo/bin/rustup" /usr/bin/rustup; do
		if [ -x "$candidate" ]; then RUSTUP_BIN=$candidate; break; fi
	done
fi
if [ -z "$RUSTUP_BIN" ]; then
	echo "rustup is missing from the GitHub runner" >&2
	exit 1
fi
PATH="$(dirname "$RUSTUP_BIN"):$PATH"
export PATH

#可用环境变量 RUST_TOOLCHAIN 固定版本，默认取 Runner 当前的默认工具链
RUST_TOOLCHAIN=${RUST_TOOLCHAIN:-$(rustup show active-toolchain | awk '{print $1}')}
echo "Rust toolchain: $RUST_TOOLCHAIN"
echo "Rust target: $RUST_TARGET"

rustup target add --toolchain "$RUST_TOOLCHAIN" "$RUST_TARGET"
RUST_ROOT=$(rustup run "$RUST_TOOLCHAIN" rustc --print sysroot)
test -d "$RUST_ROOT/lib/rustlib/$RUST_TARGET/lib"
for tool in cargo rustc rustdoc; do
	test -x "$RUST_ROOT/bin/$tool"
done

#在 OpenWrt 展开 host 构建规则之前替换掉源码引导
{
	printf 'CI_RUST_ROOT:=%s\n' "$RUST_ROOT"
	cat "$SCRIPT_DIR/rust-prebuilt.mk"
} > "$RUST_FEED/ci-prebuilt.mk"
# shellcheck disable=SC2016 # Match the literal Make expression.
sed -i '/^include \.\/ci-prebuilt.mk$/d; /^$(eval $(call HostBuild))$/i include ./ci-prebuilt.mk' "$RUST_MAKEFILE"
grep -Fxq 'include ./ci-prebuilt.mk' "$RUST_MAKEFILE"

"$RUST_ROOT/bin/rustc" --version
echo "Using runner Rust $RUST_TOOLCHAIN for $RUST_TARGET"

#缓存命中时 host 戳会被 touch，Host/Install 不再执行；
#此处无条件重建软链，避免 Runner 镜像升级 Rust 后缓存里的旧路径失效
mkdir -p staging_dir/host/bin
for tool in cargo rustc rustdoc; do
	ln -sfn "$RUST_ROOT/bin/$tool" "staging_dir/host/bin/$tool"
done
