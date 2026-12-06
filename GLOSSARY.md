# CloseWRT-CI

OpenWrt / ImmortalWrt 固件的自动化构建系统。为每个可编译的对象维护独立的源码、配置与脚本，产出可刷入的固件包。

## Language

**target（构建目标）**:
一次构建的单位，持有自己的**源码库**、配置与脚本。同一 **target** 下的所有 **device** 共用同一份配置，产出一组固件。
_Avoid_: 平台, config, 分支

**device（设备）**:
**target** 下的一个具体机型，是产物中可被单独刷入的最小单位。一个 **target** 启用哪些 **device**，由该 **target** 自己声明。
_Avoid_: target（OpenWrt 意义上的 target，不要用此词）, profile, 机型

**源码库（source）**:
**target** 所编译的那份源码仓库，由仓库地址与分支确定。它不是独立实体，只是 **target** 的一项声明。多个 **target** 可以指向同一个**源码库**，且各自独立声明——重复是刻意的，不是待消除的冗余。
_Avoid_: repo, upstream, 上游

**平台（platform）**:
OpenWrt 自身的 target 概念，如 `mediatek`、`airoha`。它是**源码库**的内部属性，不是 **target**。
_Avoid_: 用 target 指代平台

**子平台（subtarget）**:
**平台** 的下一级划分，如 `mediatek` 下的 `filogic`、`airoha` 下的 `an7581`。一个**子平台**通常对应一款芯片，但也可以横跨多款芯片。
_Avoid_: 用 target 指代子平台

**feeds 清单**:
**源码库** 自带的第三方包来源列表。**target** 默认沿用**源码库**的清单，不复制、不改写；确需增删时通过该 **target** 的脚本来做。
_Avoid_: 源, 仓库列表
