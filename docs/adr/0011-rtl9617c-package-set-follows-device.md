# ADR-0011：rtl9617c 的包集以设备实测为准

## 状态

已接受

## 背景

`rtl9617c` 的 `packages.config` 与 `hardware.config` 是整目录复制其他 **target** 得来的，
之后只做了少量适配。它的产物因此同时出现两种偏差：

- **缺功能**：设备上有 FTTR 栈与 `kmod-tyfza1-cane-fpga`，镜像里没有。
- **多包袱**：镜像比设备多出近百个包，大半是设备上不存在的通用工具与无人依赖的 `kmod-*`。

偏差的根源不是漏配，而是**基线选错了**：这份配置默认“和别的 target 一样”，而 `rtl9617c`
的**设备**才是它唯一要服务的对象。

## 决定

**`rtl9617c` 的用户态包与内核模块以该 **target** 的**设备**实测结果为基线，不再对齐其他
**target** 的共享包集。**

这条决定只约束包集，不改变 [ADR-0003](0003-repeat-is-deliberate.md) 的其余部分：
**源码库**、**工具链**、`lib/` 机制仍然共享；`target.conf`、`devices.txt`、`hooks.sh`、
`build.config` 仍按 target 独立维护。

## 理由

包集不是“越多越保险”。每一个多余的包都占 rootfs、拉依赖、增加启动与攻击面；而每一个缺失的
包都直接对应一项不可用的硬件功能。判断某个包该不该在，只有一个可靠依据：**这台设备上有没有
人用它**。

跨 **target** 对齐恰好破坏这个依据——它把“另一个 target 需要”当成“这个 target 也需要”，
于是既带进没人用的包，又让真正的缺口（FTTR）看起来像“与基线一致所以不用管”。

按设备实测还有一个好处：删除是可解释的。每个被删的包都能回答“设备上没有，且当前没有任何
已安装包依赖它”，而不是“看起来像调试工具”。

## 后果

- 新增或删除包时，先对照设备实测清单，再决定；不要为了“和其他 target 一致”而加回。
- 删除一个包前要确认两件事：设备上没有它，且没有已安装包通过 `DEPENDS` 拉它。只满足第一条
  会导致删了又被依赖拉回，配置与产物对不上。
- 以下例外是刻意保留的，不适用“设备上没有就删”：
  - `default-settings-chn`：首次启动的中文默认设置。
  - `openssh-sftp-server`：SFTP 传文件；它零依赖，不会拉回 `openssh-keygen`。
  - `curl`：排障与脚本用的 HTTP 客户端；HTTPS 走 `ca-bundle`，与 `ca-certificates` 无关。
  - 上游 `DEVICE_PACKAGES` 给 TYFZA1 强制加入的 5 个 FXS 包：由源码库决定，不在这里重复声明。
- 包集与设备的偏差仍然会出现，但每一处都应有归因：DIY 插件连带、`LUCI_LANG_zh_Hans` 带出的
  语言包、上游 `DEVICE_PACKAGES`。目标是去掉“没人用”的包，不是让集合相等。
- 这条决定不覆盖版本对齐：kernel、厂商 `kmod` 与 LuCI 应用的版本差随源码线演进，不在包集
  决策范围内。

## 相关

- [ADR-0003](0003-repeat-is-deliberate.md)：重复是刻意的；本文收窄其“共享包集”的默认动作。
- [ADR-0010](0010-role-based-target-config.md)：包集写在 `packages.config` / `hardware.config`。
- [ADR-0005](0005-no-test-suite.md)：验证入口只有 `check` 与 `CWRT-ALL` 的 `TEST`。
