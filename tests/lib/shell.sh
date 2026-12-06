#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#tests/docs 与 tests/workflow 共用的 shell 文本提取工具。
#
#为什么抽出来：这两个测试各自维护过一份 code_only()，写法已经分叉：
#  docs 版：  s/[[:space:]][[:space:]]*#.*$//
#  workflow 版：s/[[:space:]]#.*$//
#两份**不等价**，这一点是实测的，不是推理的（POSIX 里 `[[:space:]][[:space:]]*`
#与 `[[:space:]]` 语义确实相同——都匹配一个或多个空白——但 sed 的**替换**行为不同，
#因为前者的匹配串吃掉了 `#` 前的全部空白，后者的匹配串只吃一个）：
#
#  输入 `a  #c`（a 与 # 之间两个空格）
#    docs 版   → `a`      （行尾空白被一并去掉）
#    workflow 版 → `a `    （留下一个空格，od -c 可见）
#  输入 `a #c`
#    两版都是 `a`
#  输入 `a  #`（注释到行尾）
#    docs 版   → `a`
#    workflow 版 → `a `
#
#这里取**更严的那份**（docs 版）：留下的尾随空白会让 `assert_not_contains`
#这类子串断言多一个可能被忽略的差异，而去掉它是无害的——本函数只用于"看代码里
#有没有某个字符串"，尾随空白不携带任何语义。
#
#接口：从 **stdin** 读，不接文件名参数。
#原两份一个是 `code_only <文件>`（sed -- "$1"），一个是 `code_only <文本>`（<<< "$1"）。
#统一成 stdin 是为了让两个调用点各自保留自己的自然写法，而不是让其中一方去迁就另一方：
#  文件  → code_only < "$file"
#  变量  → code_only <<< "$text"

#code_only：去掉整行注释与行尾注释，只留真正会执行的 shell。
#为什么需要：本仓库的注释会大段引用被禁掉的写法（"绝不重写 feeds.conf"、
#"原 Scripts/Handles.sh:66-110"），全文 grep 会被注释自己撞响。
code_only() {
	sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]][[:space:]]*#.*$//' -e '/^[[:space:]]*$/d'
}
