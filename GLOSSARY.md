# CloseWRT-CI

OpenWrt / ImmortalWrt 固件的自动化构建系统。为每个可编译的对象维护独立的源码、配置与脚本，产出可刷入的固件包。

## Language

**target（构建目标）**:
一次构建的单位，持有自己的**源码库**、配置与脚本。同一 **target** 下的所有 **device** 共用同一份配置，产出一组固件。
_Avoid_: 平台, config, 分支

**device（设备）**:
**target** 下的一个具体机型，是产物中可被单独刷入的最小单位。一个 **target** 启用哪些 **device**，由该 **target** 自己声明。
_Avoid_: target（OpenWrt 意义上的 target，不要用此词）, profile, 机型

**变体（variant）**:
同一机型因硬件差异分出的可独立刷入的版本，如 `tianyi_tyfza1_2p5g` 与 `tianyi_tyfza1_2p5g_asic`。一个机型有几个**变体**，就在 `devices.txt` 里占几行——每行一个，各自是一条独立的**设备**声明。变体之间固件不通用，所以**变体**不是**设备**的属性，而是**设备**本身。
_Avoid_: 版本, 型号, 子型号

**源码库（source）**:
**target** 所编译的那份源码仓库，由仓库地址与分支确定。它不是独立实体，只是 **target** 的一项声明。多个 **target** 可以指向同一个**源码库**，且各自独立声明——重复是刻意的，不是待消除的冗余。
_Avoid_: repo, upstream, 上游

**平台（platform）**:
OpenWrt 自身的 target 概念，如 `mediatek`、`airoha`。它是**源码库**的内部属性，不是 **target**。
_Avoid_: 用 target 指代平台

**子平台（subtarget）**:
**平台** 的下一级划分，如 `mediatek` 下的 `filogic`、`airoha` 下的 `an7581`。一个**子平台**通常对应一款芯片，但也可以横跨多款芯片。
_Avoid_: 用 target 指代子平台

**工具链（toolchain）**:
编译器、binutils、C 库及头文件构成的交叉编译环境，按**源码库**与目标架构生成。它不随包清单变动，所以可以跨 **target** 复用：同源同架构的两个 **target** 共用同一份**工具链**。
_Avoid_: 编译器（那只是其中一件）, SDK

**feeds 清单**:
**源码库** 自带的第三方包来源列表。**target** 默认沿用**源码库**的清单，不复制、不改写；确需增删时通过该 **target** 的脚本来做。
_Avoid_: 源, 仓库列表

**FTTR（光纤到房间）**:
从主网关向下行光口接子网关的控制栈，由 `openwrt-fttr` 守护进程与 `luci-app-fttr` 界面组成，负责子机发现、OMCI/ACS 与桥接转发。它管的是**下行**光口；10G PON 上行注册是另一套栈（PON 控制与 `pon` 配置），两者不要混称。
_Avoid_: 用 FTTR 指代 PON 上行, 光猫

**主光猫**:
FTTR 链路的上行网关，TYFZA1 承担此角色，由 `rtl9617c` target 构建：LAN 默认 `192.168.1.1/24`，保留 DHCPv4 server，负责下行 FTTR 与主网关功能。
_Avoid_: 主路由, 主机

**从光猫**:
接在主光猫下行光口或 LAN 侧的桥接设备，TYFCA1 承担此角色，由 `rtl9617c-tyfca1` target 构建：`br-lan` 汇总 PON、LAN 与 WiFi，`lan` 作为 DHCP client 从主光猫获取管理地址，`lan_static` 提供 `192.168.2.1/24` 本地静态管理地址且不分配 DHCP。
_Avoid_: 子路由, 从路由

**FPGA 光口前端**:
TYFZA1 下行 FTTR 光口的硬件前端，由 `kmod-tyfza1-cane-fpga` 驱动。非 ASIC 变体是 Cane/Pango FPGA（SPI + bitstream），ASIC 变体是 UMM1001M（仅 MDIO）；同一个驱动覆盖两种连接方式，所以它不按**变体**拆分。它不是 PON 上行，也不等于 FTTR 控制栈本身。
_Avoid_: 用 FPGA 指代整个 FTTR 功能

**DIY 插件基线**:
维护者明确要保留的个人插件集合，记在 **target** 的 `diy.config` 里。它不参与“与其他 target 对齐”的裁剪——按设备实测删包时，这一组是例外。
_Avoid_: 自定义包, 额外插件

**包集分道**:
各 **target** 的用户态包与内核模块按自身**设备**的实测结果独立演进，不追求跨 **target** 一致；角色或包集无法在一份配置里正向表达时拆 target。共享的是**源码库**与**工具链**，不是包清单。
_Avoid_: 包集统一, 基线同步

**固件发布（release）**:
一次成功编译产出的固件包，挂在某个**标签**上，是仓库里可回退的历史版本。**target** 每次编译产出一条，因此发布天然属于某个 **target**。
_Avoid_: 版本, 固件包, tag

**标签（tag）**:
一个 Git 引用，指向某次编译的 commit。**标签** 不等于**固件发布**：标签可以没有对应的发布（历史遗留的孤儿），发布被删也可以留下标签——只有连标签一起删时才两者同去。
_Avoid_: 用 tag 指代 release

**保留数（retention）**:
每个 **target** 保留的**固件发布**条数。留空或 `0` 表示全部删除。它按 **target** 分别计算，不是全仓库一起算——全局保留会让编得勤的 **target** 把别人的历史挤空。
_Avoid_: 数量, 份数
