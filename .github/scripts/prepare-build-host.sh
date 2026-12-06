#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#复用 Runner 已装好的 Go 与 Python 工具链，跳过 OpenWrt 的引导式自举。
#必须位于 ./wrt/ 下、make defconfig 之前执行（直接改写 .config）。

set -euo pipefail

GO_ROOT=$(go env GOROOT)
if [ ! -x "$GO_ROOT/bin/go" ]; then
	echo "the runner Go toolchain is incomplete: $GO_ROOT" >&2
	exit 1
fi

#跳过 golang-bootstrap 的 1.17/1.20/1.22 三级自举，直接用 Runner 的 Go 树
sed -i '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d; /^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d; /^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' .config
{
	printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\n'
	printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$GO_ROOT"
} >> .config

#关闭 host Python 的 PGO，只影响 host 侧，目标 Python 保持不变
PYTHON_MAKEFILE=feeds/packages/lang/python/python3/Makefile
HOST_PYTHON_ARGS=""
if [ -f "$PYTHON_MAKEFILE" ]; then
	sed -i '/^HOST_CONFIGURE_ARGS[[:space:]]*+=/,/^$/s/--enable-optimizations/--disable-optimizations/' "$PYTHON_MAKEFILE"

	HOST_PYTHON_ARGS=$(make --no-print-directory -s -C feeds/packages/lang/python/python3 -f Makefile -f - TOPDIR="$PWD" ci-host-python-args <<'MAKE'
.PHONY: ci-host-python-args
ci-host-python-args:
	@printf '%s\n' '$(HOST_CONFIGURE_ARGS)'
MAKE
	)

	case " $HOST_PYTHON_ARGS " in
		*" --enable-optimizations "*)
			echo "failed to disable host Python PGO" >&2
			exit 1
			;;
		*" --disable-optimizations "*)
			;;
		*)
			echo "host Python configure arguments do not expose an optimization setting" >&2
			exit 1
			;;
	esac
fi

"$GO_ROOT/bin/go" version
printf 'Go bootstrap root: %s\n' "$GO_ROOT"
if [ -n "$HOST_PYTHON_ARGS" ]; then
	echo "Host Python PGO: disabled"
else
	echo "Host Python PGO: not applicable"
fi
