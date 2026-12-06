# ADR-0001：target 是构建单位，不是 OpenWrt 的 target

## 状态

已接受

## 背景

仓库同时要服务三条源码线：MT7981 与 MT7986 走 `chasey-dev/immortalwrt-mt798x-rebase`，未来的 airoha 设备走 `ponwrt`。这三者的平台、子平台、配置范式、产物结构都不同。

旧结构把差异编码在 `.github/workflows/WRT-CORE.yml` 里：一个 `WRT_CONFIG` 输入选配置文件名，源码地址与分支靠 `CWRT-ALL.yml` 的矩阵行传入。新增一条源码线要同时改矩阵、改 `Config/`、改脚本，三处都改对才能跑通，改错了不报错。

## 决定

引入 **target（构建目标）** 作为唯一的构建单位。一个 **target** 持有自己的**源码库**、配置、设备清单与脚本，是自包含的目录。

**target** 与 OpenWrt 的 target（本文档称**平台**）是两个不同层级的概念：

| 概念 | 例子 | 归属 |
|---|---|---|
| **target**（构建目标） | `mt7981`、`mt7986`、`an7581` | 本仓库的目录 |
| **平台**（platform） | `mediatek`、`airoha` | **源码库**的内部属性 |
| **子平台**（subtarget） | `filogic`、`an7581` | **平台**的下一级 |

三个 **target** 可以共享同一个**源码库**，也各自独立声明它——重复是刻意的。

## 后果

- 新增一条源码线 = 新增一个 `targets/<name>/` 目录，不需要改 workflow。
- 同一**平台**下芯片不同（MT7981 与 MT7986 都在 `mediatek`/`filogic`）仍是两个 **target**，因为它们的芯片配置互斥。见 ADR-0002。
- 术语表必须把 **target**、**平台**、**子平台**分开定义，否则代码里会继续混用。见 `GLOSSARY.md`。
- 现有代码里的 `WRT_TARGET`（实际含义是平台）与 `WRT_SUBTARGET`（子平台）语义错误，需要改名。
