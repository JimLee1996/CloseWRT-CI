# ADR-0002：一款芯片一个 target，即使子平台相同

## 状态

已接受

## 背景

MT7981 与 MT7986 都位于 `mediatek` 平台的 `filogic` 子平台，设备清单在 `filogic.mk` 里完全混杂（123 台 MT7981、48 台 MT7986）。直觉上它们可以合并为一个 **target**，用一份配置编译出两类设备的固件。

仓库现状已经是两个 target 目录（`targets/mt7981/`、`targets/mt7986/`），芯片配置也各存一份。本 ADR 记录这个选择的理由，防止将来被"优化"成一个。

## 决定

MT7981 与 MT7986 是两个独立的 **target**。

## 边界：判据是配置互斥，不是芯片型号

本 ADR 的标题容易被读成"一颗芯片必须一个 target"。真正的判据是**一份 `.config` 能否同时满足
两颗芯片**：如果源码库里存在让它们二选一的 `choice`，就必须拆；如果不存在，就可以合。

MT7981/MT7986 属于前者，理由见下一节。反例是 `targets/rtl9617c/`：它同时编 RTL9617C（TYFZA1
四变体）与 RTL9607DM（TYFCA1）。这条源码库里没有按芯片二选一的 Kconfig `choice`——
`RTL9617C_NI` / `_FE` / `_PON` 等符号只按平台开关；芯片差异落在各自的 DTS（TYFCA1 删掉
1100/1150/1200 MHz OPP、补 625/900 MHz）与源码库 `image/Makefile` 的 `DEVICE_PACKAGES`；
feed 里的包依赖全是 `@TARGET_rtl9617c`，没有按设备名判断。因此一份配置能同时编出两台设备的固件，
不需要拆 target。

**判据是配置是否互斥，不是设备是否同芯片；但**源码库**也是 target 的声明。** TYFCA1 另有一个
`rtl9617c-tyfca1-wifi` target，理由不是芯片互斥，而是它编译另一条**源码库**分支
（`JimLee1996/rtl9617c-immortalwrt@feat/tyfca1-wifi`）。那份配置与 `rtl9617c` 的差异只有
设备清单、FTTR/FXS 包与源码分支，仍然不是芯片 `choice` 的结果。

## 理由

芯片差异无法在一份 `.config` 里同时满足。约束来自 `package/mtk/drivers/mt_wifi/config.in`：

- `CONFIG_MTK_FIRST_IF_MT7981`（`config.in:74`）与 `CONFIG_MTK_FIRST_IF_MT7986`（`config.in:62`）位于**同一个 `choice`** 块（`config.in:23-76`），互斥。
- 这两个符号是 `CONFIG_MTK_CHIP_MT7981` / `_MT7986` 的**唯一 `select` 来源**（各一处）。
- 第二、第三接口的 `choice` 不提供 7981/7986，无法绕开。

因此一份配置只能服务一款芯片。

## 一个容易搞错的地方

`CONFIG_MTK_CHIP_MT7981=y` 是**无效写法**。该符号在 `config.in:1486-1494` 是裸 `bool`、没有 prompt 字符串，kconfig 会忽略手写的 `=y`，只有 `select` 能把它拉高。

真正的开关是 `CONFIG_MTK_FIRST_IF_MT7981=y`：

| 文件 | 无效符号 | 有效符号 |
|---|---|---|
| `targets/mt7981/chip.config` | `CONFIG_MTK_CHIP_MT7981` | `CONFIG_MTK_FIRST_IF_MT7981` |
| `targets/mt7986/chip.config` | `CONFIG_MTK_CHIP_MT7986` | `CONFIG_MTK_FIRST_IF_MT7986` |

两行都保留（无效行不产生副作用，且能提示芯片型号），但**只有 `FIRST_IF` 那行是真正起作用的**。

## 后果

- 设备清单按芯片切分，`mt7981` 与 `mt7986` 各自维护 `devices.txt`。
- 两边的 `packages.config`、`build.config`、`diy.config` 与 `hooks.sh` 目前逐字节相同，
  按 ADR-0003 仍各自存放，不共享。
- `CONFIG_WARP_VERSION` / `CONFIG_WARP_CHIPSET` 必须显式写死。原因见 ADR-0004。
