# ADR-0003：重复是刻意的

## 状态

已接受

## 背景

`targets/mt7981/scripts/pre-config.sh` 与 `targets/mt7986/scripts/pre-config.sh` **逐字节相同**，
`post-config.sh` 同理；两份 `general.config` 也完全相同，`packages.config` 目前只有少量差异。

两个 target 指向同一个源码库（`chasey-dev/immortalwrt-mt798x-rebase`，分支 `25.12`），
配置的绝大部分因此必然相同。任何一次"抽公共层"的冲动都从这里开始：既然一样，为什么不共用？

旧结构正是这么做的——`Config/GENERAL.txt` 被无条件追加到所有配置，`Scripts/*.sh` 是所有源码线共用的
一份。它的第一个后果已经出现了：`CONFIG_TARGET_ROOTFS_INITRAMFS=n` 与 airoha 源码线需要的
`-recovery.itb` 产物直接冲突，而**没有任何办法让某一条源码线单独改这一行**——因为那一行不在任何
target 的手里。

## 决定

**每个 target 的声明与配置不抽公共层。** 每个 target 独立存放自己的全部脚本与配置，即使当前内容逐字节相同。

这条决定的边界要说清楚，否则会和本仓库现有的 `lib/` 自相矛盾（见下面「边界」一节）：

**必须独立**的是「这个 target 要编成什么」——`target.conf`、`devices.txt`、`chip.config`、
`packages.config`、`general.config`、`scripts/pre-config.sh`、`scripts/post-config.sh`。
这些是声明，两个 target 的内容再像也不能合并成一个文件。

用户原话：

> 即使不同构建目标中有相同的部分，我建议也是独立存放以避免耦合。

## 边界：什么可以共享

本 ADR 的原始表述是「不抽公共 `lib/` 或公共配置」。**这句话在 Issue #7 重构时被收窄了**——
`lib/target.sh` 与 `lib/fix.sh` 就是两个 target 共用的，而且共用是对的。
与其让 ADR 和代码互相打脸，不如把判据写下来（这是一次修订，不是事后改口）：

**判据：这段代码是否可能因为「某个 target 的需求」而需要分支？**

- **会** → 它属于 target，必须独立存放。某个 target 想让 `chip.config` 多一行、想让
  `pre-config.sh` 换一个包源，这都只该影响它自己。
- **不会** → 它可以进 `lib/`。读声明的解析器、渲染配置的拼接器、打补丁的原语，
  它们的接口对每个 target 完全相同，不存在「为 airoha 加一个 if」的将来。

按这个判据：

| 可以共享 | 理由 |
|---|---|
| `lib/target.sh` | 读 `target.conf`/`devices.txt`、把三份 config 拼成 `.config`。输入不同，行为相同。 |
| `lib/fix.sh` | 打补丁的机制（执行命令 + 守卫路径哈希）。补丁**内容**由各 target 的脚本声明。 |

| 必须独立 | 理由 |
|---|---|
| `target.conf`、`devices.txt` | 每个 target 编哪个源码库、启用哪些设备，这正是 target 的定义。 |
| `chip.config` | `CONFIG_MTK_FIRST_IF_*` 在同一个 `choice` 里互斥，一份只能服务一款芯片（见 ADR-0002）。 |
| `packages.config`、`general.config` | 包选择与全局偏好是「这个 target 要编成什么」，需要偏离时不该波及别人。 |
| `scripts/*.sh` | 源码改写天然绑定具体源码库与具体需求。 |

一个反例足以说明判据的方向：旧结构的 `Config/GENERAL.txt` 被无条件追加到所有配置，于是
`CONFIG_TARGET_ROOTFS_INITRAMFS=n` 与 airoha 源码线需要的 `-recovery.itb` 产物直接冲突，
而**没有任何办法让某一条源码线单独改这一行**。那正是「会因某个 target 的需求而需要分支」的代码
被错误地共享了。`lib/target.sh` 不是这种情况：它没有一个 target 需要偏离的行为。

## 理由

耦合的代价不在"今天要不要多写几行"，在**改动时机**上。

一旦两个 target 共用一份脚本或配置，改动就不再是"改一个 target 的需求"，而是"改所有 target 的构建"：

- 改一处 → 两个 target 的产物都变了 → 两个 target 都要验证。
- 而验证一个 target 的成本是**一次完整编译**（含克隆源码、装 feeds、编工具链，小时级）。
- 于是每一次本该局部的改动，都变成一次全量回归。改得越频繁，这个成本越不可接受。

独立存放把"改一个 target"的成本固定在**一次编译**，并且让"这条源码线需要偏离"变成一件不需要设计的
事情——直接改它自己的文件即可，不必先想"怎么在不影响另一条线的前提下共享"。

重复的成本是"改一处要记得改两处"。这是一个**可被工具兜住**的成本，但本仓库现在没有工具兜它
（见下「后果」），只能靠改完自己 diff 一遍。耦合的成本则是兜不住的。

## 后果

- 改一处要记得改两处，且**没有自动化兜底**。同步靠改完之后自己 diff 一遍两个 target：

  ```sh
  diff targets/mt7981/scripts/pre-config.sh targets/mt7986/scripts/pre-config.sh
  diff targets/mt7981/scripts/post-config.sh  targets/mt7986/scripts/post-config.sh
  ```

  这是本 ADR 的一处**已知退化**：原先用一条逐字节断言的测试来兜，测试层取消后（见
  [ADR-0005](0005-no-test-suite.md)）这个成本回到了人工纪律上。之所以接受，是因为两个 target
  共用一份源码库，`pre-config.sh` 的改动通常本就该两边同时发生；而真漏了一边时，症状是**其中一个
  target 的产物与另一个不一致**，在比对产物时可见，不是静默错误。

- 若将来某个 target 确实需要不同的行为，让它不同，并在本 ADR 里记录偏离（哪个 target、
  为什么、偏离了什么）。这不是违反本 ADR，而是本 ADR 预期内的演进路径——重复是默认动作，
  不是一致性的教条。

- `general.config` 的差异本来就是合法的（例如 airoha 需要
  `CONFIG_TARGET_ROOTFS_INITRAMFS=y`），它的同步同样靠"两份都改"的人工纪律，以及 `render` 之后
  逐行核对。

- 新增 target 时从复制现有目录开始（见 `targets/README.md` 第 4 节），复制本身就是本 ADR 的
  落地方式：重复是默认动作，不需要额外决策。

### 已记录的偏离

**`targets/rtl9617c/`（2026-12 新增，Realtek RTL9617C 源码线）** —— 演化路径即上一条：先整目录
复制，再把复制过来但在这条源码线上不成立的部分逐条改掉，并在此记录。

| 文件 | 偏离内容 | 原因 |
|---|---|---|
| `scripts/post-config.sh` | 删掉 6 条 FIX：`remove-attendedsysupgrade`、`theme-argon`、`theme-aurora`、`mini-diskmanager`、`luci-app-frpc`、`sing-box` | 在新源码库上全是空转：守卫路径恒缺、或 sed 模式匹配不到任何行。留着只会每次构建刷一串 `::warning::`，把真正有用的告警淹掉。逐条理由写在脚本注释里。 |
| `scripts/post-config.sh` | `mtwifi-ssid` → `mac80211-ssid`，改在 `package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc` | 新源码库没有 MTK 的 `mtwifi-cfg-ucode`，默认 SSID/加密由 wifi-scripts 生成。 |
| `scripts/pre-config.sh` | 增加一次 `./feeds/rtl9617c/apply-luci-patches.sh` 调用（裸 `if ! … fi`，不包 `FIX`） | 该源码线的特色步骤：给 `feeds/luci` 打补丁，让 LuCI 首页展示 SoC 温度与 TRNG 熵源。不能包 `FIX`——它正常工作时必然改写守卫路径下的文件，会被判成"无变化"。 |
| `scripts/pre-config.sh` | `UPDATE_PACKAGE "easytier"` 保留不动 | 与 MTK 两份相同：`luci-app-easytier` 不在任何 feed 里，靠这一步取源码。 |
| `scripts/pre-config.sh` | 增加 `rtl9617c-wfo-firmware-size`：把 `feeds/rtl9617c/rtl9617c-wfo/firmware/Makefile` 里的 `-O2` 改成 `-Os` | 上游 PE 固件的 mailbox 钉在 IMEM 偏移 `0x2000`，代码窗口只有 7168 字节；`-O2` 在 clang 19/22 下约 7.3 KiB，链接期触发 `PE code overlaps mailbox`（CWRT-ALL #175 的失败原因）。`-Os` 约 5.8 KiB，ISA 不变。属构建期修补上游 feed，不改本仓库的构建契约。 |
| `general.config` | 首行出处说明改写 | 原注释写"抄自 `Config/GENERAL.txt`（原文逐字保留，勿改）"，而 `Config/` 已在 `d0fab0a` 删除，该说明已成假话。改为指向 `targets/mt7981/general.config`。 |

除上表那行出处说明外，`general.config` 还有两处内容偏离，原因都写在该文件内的注释里：

- `CONFIG_PACKAGE_luci=y`、`CONFIG_LUCI_LANG_zh_Hans=y` 显式写出——新源码库的 `include/target.mk`
  把 `DEFAULT_PACKAGES.tweak` 那一组注释掉了，`luci` / `default-settings-chn` / `cpufreq` 都没有
  隐式来源；且 `default-settings-chn` 的 `@LUCI_LANG_zh_Hans` 渲染成硬 `depends on`，不显式开就会
  把整条 LuCI 链静默降为 n。
- `CONFIG_TARGET_ROOTFS_INITRAMFS=n` 补了说明注释——新源码库把 `ramdisk` 列进了 `FEATURES`，
  不覆盖则默认 `y`。

**`targets/an7581/`（2026-12 新增，Airoha AN7581 源码线 `JimLee1996/ponwrt@selfbuild`）** ——
同样是整目录复制再逐条改。这条源码线是仓库第一条非 MTK 的 `airoha` 平台，且它的默认配置
来自一份完整的 `.config`，不能照抄。

| 文件 | 偏离内容 | 原因 |
|---|---|---|
| `chip.config` | 不带任何 `CONFIG_MTK_*` / `CONFIG_WARP_*` / mtwifi 段 | 这些符号在 airoha 源码库里不存在，留着只会让配置漂移时说不清哪行有效。 |
| `chip.config` | 内核 / 工具链段沿用仓库标准集，不跟 ponwrt 的默认值 | ponwrt 默认开 `GDB`、`KERNEL_KEYS`、`KERNEL_BLK_DEV_THROTTLING`、`PKG_CHECK_FORMAT_SECURITY`、`OPENSSL_PREFER_CHACHA_OVER_GCM`；本仓库其它 target 一律不开。这些是全局构建偏好而非 AN7581 的硬件需求，跟随仓库标准才能让四个 target 的产物可比。 |
| `packages.config` | 全局不选 WiFi / NPU 包，只选 PON 栈与基础工具 | HM2004-DU 的 `kmod-mt7915e` / `kmod-mt7916-firmware` / `wpad-openssl` 由源码库 `image.mk` 的 `DEVICE_PACKAGES` 提供；全局选会让不带无线的 XG-040G-MD 也背上这些包。 |
| `scripts/pre-config.sh` | 删掉 `apply-luci-patches.sh` 调用与 `rtl9617c-wfo-firmware-size` 修补 | 两者都是 rtl9617c 源码线专属，ponwrt 上没有对应文件。 |
| `scripts/pre-config.sh` | 保留 `UPDATE_PACKAGE "easytier"` | 与其它 target 相同：`luci-app-easytier` 不在任何 feed 里，靠这一步取源码；整仓移入 `package/` 后，包扫描深度能同时索引 `easytier/` 与 `luci-app-easytier/`。 |
| `scripts/post-config.sh` | 删掉 7 条 FIX：`remove-attendedsysupgrade`、`theme-argon`、`theme-aurora`、`mini-diskmanager`、`luci-app-frpc`、`rust`、`tailscale` | 在 ponwrt 上全是空转：守卫路径恒缺、或 sed 模式匹配不到任何行。逐条理由写在脚本注释里。 |
| `scripts/post-config.sh` | `mtwifi-ssid` → `mac80211-ssid`，改在 `package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc` | ponwrt 没有 MTK 的 `mtwifi-cfg-ucode`，默认 SSID/加密由 wifi-scripts 生成。 |
| `scripts/post-config.sh` | 新增 `config-generate-timezone` / `config-generate-zonename` | ponwrt 默认 `GMT0` / `UTC`，本仓库统一为 `CST-8` / `Asia/Shanghai`；两条一起改，避免 LuCI 显示不一致的值。 |
| `scripts/post-config.sh` | 不带上游的 WED / NPU 兼容补丁 | `selfbuild` 自带这些补丁（`target/linux/airoha/patches-*` 与 994/995 系列），本仓库再打一遍会与上游冲突，也让这条源码线的行为散落在两个仓库里。 |
| `general.config` | 显式写 `luci` 与 `LUCI_LANG_zh_Hans`，并开 `CONFIG_TARGET_ROOTFS_INITRAMFS=y` | ponwrt 把 `DEFAULT_PACKAGES.tweak` 注释掉了，LuCI 没有隐式来源；`default-settings-chn` 依赖 `@LUCI_LANG_zh_Hans`。`INITRAMFS=y` 是因为 `image.mk` 用 `-recovery.itb` 作 initramfs 后缀，不打开就没有恢复镜像。 |
| `general.config` | 四个 `CONFIG_SIGN_*` 全关，保留 `CONFIG_USE_APK=y` | 理由见 [ADR-0008](0008-disable-image-signing.md)。 |

## 相关

- [ADR-0001](0001-target-as-build-unit.md)：target 是构建单位。
- [ADR-0002](0002-one-target-per-chip.md)：一款芯片一个 target。
- [ADR-0008](0008-disable-image-signing.md)：an7581 关闭签名的理由。
- [ADR-0009](0009-ubuntu-2404-and-host-in-cache-key.md)：构建主机与缓存键的调整。
