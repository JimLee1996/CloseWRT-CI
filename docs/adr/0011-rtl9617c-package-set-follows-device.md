# ADR-0011：rtl9617c 的包集与首启角色以设备为准

## 状态

已被 [ADR-0012](0012-tyfca1-is-a-target.md) 取代（2026-12-24）

> 本文保留同一 target 内按设备区分角色与负包列表的决策记录。TYFCA1 现已拆为独立 target，
> 包集改为正向声明；角色网络默认值与首启脚本生命周期仍以本文为准。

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

同一 target 内的 TYFZA1 与 TYFCA1 还承担不同的 FTTR 角色，因此包集与首启网络默认值也按
**设备**（`/tmp/sysinfo/board_name`）区分，而不是再加构建参数或拆 target：

- **主光猫 TYFZA1**：`lan` 固定为静态 `192.168.1.1/24`，保留 DHCPv4 server 与默认地址池；
  WAN/PON、FTTR 包与 FTTR UCI 语义不变。
- **从光猫 TYFCA1**：`br-lan` 同时包含 `pon0`、`lan1`、`lan2` 与 WiFi（WiFi 仍绑定 `lan`）；
  `lan` 是 DHCP client（`defaultroute=0`、`peerdns=1`、仅 IPv4、无 `lan6`）；`lan_static`
  是静态 `192.168.2.1/24` 且不提供 DHCP。防火墙 `lan` zone 同时包含 `lan` 与 `lan_static`，
  `wan` zone、`lan -> wan` forwarding 和所有 `src wan` rule 删除；DHCPv4 server、DHCPv6/RA
  与 dnsmasq 关闭；既有 FTTR 管理网 `192.168.46.0/24` 保持不变。
- **首启脚本**：`targets/rtl9617c/95-rtl9617c-fttr-role` 由 target hook 安装到
  `/etc/uci-defaults/95-rtl9617c-fttr-role`，按 `board_name` 直接应用上述角色默认值。它排在
  feed 的 `89-rtl9617c-lan-ports` 与 `90-rtl9617c-pon-mode` 之后，不检查 `network` 是否
  存在或为空，不检测备份，不写自定义标记，也不迁移旧 IP；只依赖 `uci-defaults` 成功执行后
  自动删除脚本的一次性生命周期。
- **TYFCA1 包裁剪**：通过 `TARGET_PER_DEVICE_ROOTFS` 与 per-device 负包列表实现。移除扩展
  UI、FTTR 主光猫栈、TYFZA1 专用 FPGA 驱动、DIY 插件和可选诊断/扩展包；保留上游默认包、
  `rtl9617c` 默认包、LuCI、设备管理、硬件功能与默认依赖。被默认依赖重新拉回的包保留，不为了
  “删干净”破坏基础系统。hook 必须显式检查 TYFCA1 负包行已写入 `.config`，否则发出告警，
  避免修补失败后静默保留全量扩展包。
- **全局 IP 替换移除**：`config_generate` 与 `flash.js` 里的 `192.168.*.*` 全局改写删除，
  否则主光猫会被统一改到 `192.168.2.1`。主机名、homeproxy、tailscale、rust 等既有修补保留。

这条决定只约束 `rtl9617c` 的包集与首启角色默认值，不改变
[ADR-0003](0003-repeat-is-deliberate.md) 的其余部分：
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
- 首启脚本只适合“新刷入镜像的首次启动”：`uci-defaults` 在成功返回 0 后删除脚本。sysupgrade
  保留配置时，新镜像的脚本仍会执行一次并覆盖网络配置；这是选择简单生命周期后的已知取舍，
  不做备份检测或旧配置迁移。
- 首启脚本最终 `exit 0`，因此个别 `uci` 操作异常失败可能不会被 `uci-defaults` 识别，脚本仍会
  被删除。需要保证脚本本身可重复执行且关键配置写入顺序稳定；这类失败靠真机首启与 `CWRT-ALL`
  的 `TEST` 路径发现，不在 target 内增加额外状态或标记。
- workflow 不改：发布说明仍显示 `192.168.2.1`，但 TYFZA1 实际使用 `192.168.1.1`；手动
  `PACKAGE` 输入仍是全局覆盖，可能给 TYFCA1 追加包。两者都是本次明确接受的偏差。

## 相关

- [ADR-0003](0003-repeat-is-deliberate.md)：重复是刻意的；本文收窄其“共享包集”的默认动作。
- [ADR-0010](0010-role-based-target-config.md)：包集写在 `packages.config` / `hardware.config`。
- [ADR-0005](0005-no-test-suite.md)：验证入口只有 `check` 与 `CWRT-ALL` 的 `TEST`。
