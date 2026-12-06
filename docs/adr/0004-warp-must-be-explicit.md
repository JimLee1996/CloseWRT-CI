# ADR-0004：WARP 必须显式声明

## 状态

已接受

## 背景

MTK 的无线加速驱动 WARP 有两个配置符号，它们的 `default` 条件**永远不成立**：

`package/mtk/drivers/warp/config.in:3-8`：

```
config WARP_VERSION
	int
	range 1 3
	default 2 if TARGET_mediatek_mt7986
	default 3 if TARGET_mediatek_mt7988
	default 1 if TARGET_mediatek_mt7622
```

`WARP_VERSION` 是 `int`，`range 1 3`；三个 `default` 分别挂在 `mediatek_mt7622`、
`mediatek_mt7986`、`mediatek_mt7988` 上。

`package/mtk/drivers/warp/config.in:27-29`：

```
config WARP_CHIPSET
	string
	default "mt7988"
```

`WARP_CHIPSET` 是 `string`，`default "mt7988"`。

问题在 `default ... if TARGET_<平台>_<子平台>` 的条件上：这些条件引用的是**不存在的子平台名**。
本仓库使用的源码库在 `mediatek` 下的子平台是 `filogic`（见 `mediatek/Makefile` 的 `SUBTARGETS`），
没有 `mt7622`、`mt7986`、`mt7988` 这三个子平台。因此三个 `default` 的条件在**任何** target 下
都不成立，`WARP_VERSION` 只会落到 `range 1 3` 的下界 1。

`WARP_CHIPSET` 没有条件，`default "mt7988"` 会无条件生效。

## 决定

在每个 target 的 `chip.config` 里**显式硬编码**这两个符号：

```
CONFIG_WARP_VERSION=2
CONFIG_WARP_CHIPSET="mt7981"
```

（`mt7986` 的 target 对应写 `CONFIG_WARP_CHIPSET="mt7986"`。）

## 理由

不写就会取 kconfig 的兜底值，而兜底值是错的：

- `WARP_CHIPSET` 变成 `"mt7988"`——一台**完全无关的芯片**。
- `WARP_VERSION` 变成 `1`——不是本芯片该用的版本。

这两个值不会因为"源码库以后可能修好 default"而变得可以依赖：修好了会表现为本仓库写的值被覆盖，
届时 `make defconfig` 之后的值与 `chip.config` 里写的不一致，可以在核对产物时发现；
而在修好之前不写就是错的。**显式声明在两种情况下都是正确的**，所以没有理由依赖默认值。

## 后果

- 新增 target 时**必须查清楚**本芯片对应的 WARP 版本与芯片名，不能靠默认值。查法：在源码库的
  `package/mtk/drivers/warp/` 下确认该芯片被支持的版本，以及驱动认的芯片字符串。
- `chip.config` 里这两个符号**看起来像冗余**（尤其 `WARP_VERSION=2` 可能恰好等于某个默认值），
  但它们不是冗余——它们是唯一让取值确定的来源。`targets/mt7981/chip.config` 与
  `targets/mt7986/chip.config` 在这两行上方都有 `# @ 陷阱二` 注释说明这一点。
- 这两个符号的取值错误**不会被任何检查发现**：`lib/target.sh check` 只验证声明的自洽性，
  不验证取值是否匹配芯片。核对手段只有 `render` 之后人眼确认，以及编译后看 wifi 是否正常。
  这是已知的、被接受的盲区。
- 同样的推理适用于任何 `default` 条件引用了不存在子平台的符号。新增配置时若看到
  `default ... if TARGET_<平台>_<看起来不是子平台的名字>`，先确认那个子平台是否存在。

## 相关

- [ADR-0002](0002-one-target-per-chip.md)：一款芯片一个 target，其中记录了另一个
  "看起来冗余、实则必要"的写法（`CONFIG_MTK_CHIP_*` 与 `CONFIG_MTK_FIRST_IF_*` 并存）。
- `targets/README.md` 第 5 节第二个坑。
