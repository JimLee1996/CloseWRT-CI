# ADR-0012：TYFCA1 拆成独立 target，包集正向声明并共享工具链缓存

## 状态

已接受

## 背景

TYFZA1（主光猫）与 TYFCA1（从光猫）最初放在同一个 `rtl9617c` target 内，靠
`CONFIG_TARGET_PER_DEVICE_ROOTFS` 与 per-device 负包列表裁剪 TYFCA1 的扩展功能。
实际产物里仍保留了 `sing-box`、`frpc`、`openwrt-fttr`、HomeProxy、EasyTier、QoS/DPI 等
扩展包及对应 LuCI 语言包，体积与 TYFZA1 几乎相同。

根因是上游的 per-device rootfs 流程对负包列表执行 `apk del`，且命令前的 `-` 会忽略失败；
`apk del` 不会删除仍被其他已安装包依赖的包。负包列表既没有覆盖语言包和后端二进制，也无法
绕过依赖约束，因此“列出所有要删的包”不是可靠的包集表达方式。

## 决定

- **TYFCA1 拆成独立 target `rtl9617c-tyfca1`。** 它只包含 `tianyi_tyfca1_2p5g`；`rtl9617c`
  只保留 TYFZA1 四个变体。
- **包集正向声明。** 两个 target 保留 `CONFIG_TARGET_PER_DEVICE_ROOTFS=y`，但 TYFCA1 的
  `packages.config` / `hardware.config` 只声明需要保留的基础、管理、硬件功能与默认依赖，
  不再使用 per-device 负包列表或 `apk del`。上游 `image/Makefile` 的
  `RTL9617C_COMMON_PACKAGES` 与 `RTL9617C_WIFI_PACKAGES` 仍由 `DEVICE_PACKAGES` 提供，不在
  仓库配置中重复声明。
- **TYFCA1 保留范围。** 默认包、PON/PE 硬件控制、WiFi 驱动与 `kmod-crypto-*` 依赖、LuCI、
  `default-settings-chn`、中文语言支持、`autocore`、`curl`、`openssh-sftp-server`、
  `openssl-util`、`iw`、`wireless-regdb`、`luci-app-rtl9617c-pon`、`luci-app-rtl9617c-pe`。
  移除 FTTR 主光猫栈、FPGA 驱动、QoS/DPI、代理/组播/内网穿透等扩展插件及其语言包。
- **首启角色脚本共用。** 两个 target 的 `hooks.sh` 都安装
  `targets/rtl9617c/95-rtl9617c-fttr-role`；脚本已按 `board_name` 区分主从角色，不复制两份。
- **工具链缓存继续共享。** 两个 target 使用同一源码库、分支、平台、子平台与工具链配置。
  缓存键由源码库、分支、主机与最终 `.config` 的工具链指纹构成，不含 target 名或包清单，
  因此拆分后仍命中同一份缓存。
- **workflow 不改。** `CWRT-ALL` 的矩阵来自 `lib/target.sh list`，新 target 目录自动进入矩阵。

## 理由

包集是 target 的构建输入，不是设备运行时的可选裁剪。用负包列表做差集要求维护者穷举所有
传递依赖和语言包，失败时又会被上游的 `-` 静默吞掉；正向声明只需回答“从光猫必须有什么”，
新增扩展包不会意外进入从光猫镜像。

拆 target 的成本仅是目录与少量重复配置。共享源码库、工具链缓存和首启脚本后，构建时间与
缓存命中不会因拆分变差；反过来，同一 target 内继续维护设备名特判会让包集和配置生成器都
越来越难验证。

## 后果

- TYFCA1 的包集由 `targets/rtl9617c-tyfca1/packages.config` 与 `hardware.config` 正向决定；
  不再在 `targets/rtl9617c/hooks.sh` 中改写 `.config`。
- `rtl9617c` 的 TYFZA1 功能、FTTR 栈、FPGA 驱动与 DIY 插件保持不变。
- 两个 target 仍共享工具链缓存；上游工具链或 `tools/` 变化时一起换键，无需额外迁移。
- 角色网络配置仍由同一份首启脚本按 `board_name` 应用；本文不改变 ADR-0011 中的网络行为与
  `uci-defaults` 生命周期取舍。

## 相关

- [ADR-0002](0002-one-target-per-chip.md)：拆 target 的判据是配置能否可靠服务设备。
- [ADR-0007](0007-toolchain-cache-is-fingerprint-keyed.md)：工具链缓存按指纹共享。
- [ADR-0011](0011-rtl9617c-package-set-follows-device.md)：被本文取代的旧包裁剪方案。
