# ADR-0002：一款芯片一个 target，即使子平台相同

## 状态

已接受

## 背景

MT7981 与 MT7986 都位于 `mediatek` 平台的 `filogic` 子平台，设备清单在 `filogic.mk` 里完全混杂（123 台 MT7981、48 台 MT7986）。直觉上它们可以合并为一个 **target**，用一份配置编译出两类设备的固件。

仓库现状已经是两个 target 目录（`targets/mt7981/`、`targets/mt7986/`），芯片配置也各存一份。本 ADR 记录这个选择的理由，防止将来被"优化"成一个。

## 决定

MT7981 与 MT7986 是两个独立的 **target**。

## 理由

芯片差异无法在一份 `.config` 里同时满足。约束来自 `package/mtk/drivers/mt_wifi/config.in`：

- `CONFIG_MTK_FIRST_IF_MT7981`（`config.in:74`）与 `CONFIG_MTK_FIRST_IF_MT7986`（`config.in:62`）位于**同一个 `choice`** 块（`config.in:23-76`），互斥。
- 这两个符号是 `CONFIG_MTK_CHIP_MT7981` / `_MT7986` 的**唯一 `select` 来源**（各一处）。
- 第二、第三接口的 `choice` 不提供 7981/7986，无法绕开。

因此一份配置只能服务一款芯片。

## 一个容易搞错的地方

`CONFIG_MTK_CHIP_MT7981=y` 是**无效写法**。该符号在 `config.in:1486-1494` 是裸 `bool`、没有 prompt 字符串，kconfig 会忽略手写的 `=y`，只有 `select` 能把它拉高。

真正的开关是 `CONFIG_MTK_FIRST_IF_MT7981=y`：

| 文件 | 无效行 | 有效行 |
|---|---|---|
| `targets/mt7981/chip.config` | `:94 CONFIG_MTK_CHIP_MT7981=y` | `:109 CONFIG_MTK_FIRST_IF_MT7981=y` |
| `targets/mt7986/chip.config` | `:95 CONFIG_MTK_CHIP_MT7986=y` | `:110 CONFIG_MTK_FIRST_IF_MT7986=y` |

两行都保留（无效行不产生副作用，且能提示芯片型号），但**只有 `FIRST_IF` 那行是真正起作用的**。

## 后果

- 设备清单按芯片切分，`mt7981` 与 `mt7986` 各自维护 `devices.txt`。
- 两边的包选择目前**多重集相同**（各 68 行，`sort` 后 `diff` 无输出），但**字节不同**：
  3 行位置不同（`mtkhqos_util` 在后一份里下移一行，`luci-app-turboacc-mtk` 与
  `luci-i18n-turboacc-mtk-zh-cn` 下移两行），逐行比对时有 6 个行位置不同。
  按 ADR-0003 仍各自存放，不共享。
- `CONFIG_WARP_VERSION` / `CONFIG_WARP_CHIPSET` 必须显式写死。原因见 ADR-0004。
