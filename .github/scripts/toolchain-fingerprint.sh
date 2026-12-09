#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#计算工具链指纹：把"这份工具链是怎么编出来的"压成一个短字符串，用作缓存键。
#工具链的产物目录名里只有 ARCH/CPU_TYPE/GCC_VERSION/LIBC，光靠它分不出
#  上游改了 gcc 补丁、换了 binutils 小版本、动了 musl 的情况——那样会拿旧工具链
#  去编新源码，错误只在内核报错时才浮现。指纹把这些都算进去。
#必须位于源码库根、且在 make defconfig 之后执行（要读 .config）。

set -euo pipefail

TOPDIR="${1:-.}"

if [ ! -d "$TOPDIR" ]; then
	echo "::error::目录不存在: $TOPDIR"
	exit 1
fi

cd "$TOPDIR"
#去掉结尾斜杠，报错信息里才不会出现 ./wrt//.config 这种双斜杠
TOPDIR=$(pwd)

if [ ! -f .config ]; then
	echo "::error::$TOPDIR/.config 不存在，无法计算工具链指纹（需要先 make defconfig）"
	exit 1
fi

#缺项返回空串而不是失败：CPU_TYPE 是允许为空的（部分 target 没有它），
#  调用方自己决定空值要不要紧。|| true 是为了不被 set -e / pipefail 提前终止。
get_cfg() {
	grep -E "^CONFIG_${1}=" .config | head -1 | cut -d'"' -f2 || true
}

ARCH=$(get_cfg ARCH)
CPU_TYPE=$(get_cfg CPU_TYPE)
GCCV=$(get_cfg GCC_VERSION)
BINV=$(get_cfg BINUTILS_VERSION)
LIBC=$(get_cfg LIBC)

#这四项为空说明 .config 没生成好，或者用的是不完整的配置。
#带着空值算出来的指纹会匹配到错误的缓存，比不命中更糟，所以直接失败。
for pair in "ARCH=$ARCH" "GCC_VERSION=$GCCV" "BINUTILS_VERSION=$BINV" "LIBC=$LIBC"; do
	if [ -z "${pair#*=}" ]; then
		echo "::error::${pair%%=*} 为空（.config 可能没生成好，或用了不完整的配置）"
		exit 1
	fi
done

#上游自己维护的工具链构建版本号，缺失时按 0 处理（不是所有分支都有这个文件）
BUILDER=""
if [ -f toolchain/build_version ]; then
	BUILDER=$(head -1 toolchain/build_version | tr -d '[:space:]')
fi
BUILDER=${BUILDER:-0}

#toolchain/ 目录的补丁与脚本哈希：上游 rebase 时改的多半是这里。
#tools/ 故意不哈希——它变动频繁得多，哈希进来等于每次上游提交都让缓存失效。
if [ ! -d toolchain ]; then
	echo "::error::$TOPDIR/toolchain 不存在，无法计算工具链指纹"
	exit 1
fi
TREE_HASH=$(find toolchain -type f ! -path '*/.*' ! -name '*.orig' ! -name '*.rej' ! -name '*~' \
	-exec md5sum {} + | awk '{print $1}' | LC_ALL=C sort | md5sum | cut -c1-16)

FPRINT="${ARCH}-${CPU_TYPE:-generic}-${GCCV}-${BINV}-${LIBC}-${BUILDER}-${TREE_HASH}"

#按 rules.mk 的 TARGET_DIR_NAME/TOOLCHAIN_DIR_NAME 规则拼一遍，只为让人能对上目录名
ARCH_SUFFIX=""
if [ -n "$CPU_TYPE" ]; then
	ARCH_SUFFIX="_$CPU_TYPE"
fi
DIR_SUFFIX="_$LIBC"
if grep -qE '^CONFIG_arm=y$' .config; then
	DIR_SUFFIX="${DIR_SUFFIX}_eabi"
fi

echo "arch=$ARCH"
echo "cpu_type=${CPU_TYPE:-（无）}"
echo "gcc=$GCCV"
echo "binutils=$BINV"
echo "libc=$LIBC"
echo "build_version=$BUILDER"
echo "toolchain 目录哈希=$TREE_HASH"
echo "工具链目录名=toolchain-${ARCH}${ARCH_SUFFIX}_gcc-${GCCV}${DIR_SUFFIX}"
echo "指纹=$FPRINT"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
	echo "fingerprint=$FPRINT" >> "$GITHUB_OUTPUT"
fi
