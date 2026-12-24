# ADR-0002：一款芯片一个 target，即使子平台相同

## 状态

已接受

## 背景

MT7981 与 MT7986 都位于 `mediatek` 平台的 `filogic` 子平台，设备清单在 `filogic.mk` 里完全混杂（123 台 MT7981、48 台 MT7986）。直觉上它们可以合并为一个 **target**，用一份配置编译出两类设备的固件。

仓库现状已经是两个 target 目录（`targets/mt7981/`、`targets/mt7986/`），芯片配置也各存一份。本 ADR 记录这个选择的理由，防止将来被"优化"成一个。

## 决定

MT7981 与 MT7986 是两个独立的 **target**。

## 边界：判据是配置能否可靠服务设备，不是芯片型号

本 ADR 的标题容易被读成"一颗芯片必须一个 target"。真正的判据是**一份 `.config` 能否可靠服务
这些设备**：如果源码库里存在让它们二选一的 `choice`，或角色与包集无法在同一份配置里正向表达，
就必须拆；否则可以合。

MT7981/MT7986 属于前者，理由见下一节。`rtl9617c` 与 `rtl9617c-tyfca1` 同属
`taurus` / `generic`，源码库没有按芯片二选一的 Kconfig `choice`；但两者的角色和包集无法在
同一份配置里可靠表达：主光猫需要 FTTR 栈与扩展插件，从光猫只保留管理、硬件功能与默认依赖。
曾在同一 target 内用 per-device 负包列表裁剪，实际因 `apk del` 的依赖约束而几乎无效，
因此按 [ADR-0012](0012-tyfca1-is-a-target.md) 拆成两个 target。这仍是配置差异，不是按芯片名
机械拆分。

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
