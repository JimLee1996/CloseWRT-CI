# CloseWRT-CI

用 GitHub Actions 云编译 OpenWrt / ImmortalWrt 固件，编完发布到 Releases。

仓库把「一条源码线 + 一套配置 + 一组设备」打包成一个**构建目标（target）**：一个目标一个目录，
全部放在 `targets/` 下。CI 不保存任何写死的 target 名单，编哪些、怎么编都由目录里的声明决定——
**要看清一次构建做了什么，读一个目录就够了**。

## 当前构建目标

| target | 源码库 | 分支 | 平台 / 子平台 | 启用的设备 |
|---|---|---|---|---|
| [`mt7981`](targets/mt7981/target.conf) | `chasey-dev/immortalwrt-mt798x-rebase` | `25.12` | `mediatek` / `filogic` | `zhao_7981r128-mtkuboot` |
| [`mt7986`](targets/mt7986/target.conf) | 同上 | `25.12` | `mediatek` / `filogic` | `netcore_n60-pro-mtkuboot`、`netcore_n60-pro` |
| [`rtl9617c`](targets/rtl9617c/target.conf) | `crysister/rtl9617c-immortalwrt` | `master` | `rtl9617c` / `generic` | `tianyi_tyfza1_2p5g`、`tianyi_tyfza1_4ge`、`tianyi_tyfza1_2p5g_asic`、`tianyi_tyfza1_4ge_asic`、`tianyi_tyfca1_2p5g` |
| [`an7581`](targets/an7581/target.conf) | `JimLee1996/ponwrt` | `selfbuild` | `airoha` / `an7581` | `h3c_hm2004-du`、`nokia_xg-040g-md-ubi` |

拆 target 的判据是**配置互斥**，不是芯片型号是否相同：`CONFIG_MTK_FIRST_IF_MT7981` 与
`CONFIG_MTK_FIRST_IF_MT7986` 在源码库的同一个 `choice` 里互斥，一份配置只能服务一款芯片，
所以 MT7981 与 MT7986 各自成 target（[ADR-0002](docs/adr/0002-one-target-per-chip.md)）。
`rtl9617c` 是 Realtek 的 PON 网关芯片，源码线独立、配置无从共用，同样自成一个 target——它也是
仓库第一条 aarch64 / 非 MTK 源码线，前面两个都是 MTK 的 `mediatek` / `filogic`，所以 ADR-0002
在非 MTK 语境下的第一个例子就是它。同一 target 内可以有多颗芯片：只要源码库里没有让它们互斥的
`choice`，一份 `.config` 就能同时编出它们的固件。

`rtl9617c` 目前就同时覆盖两颗芯片：TYFZA1 是 RTL9617C，TYFCA1 是 RTL9607DM。两者的差异只在
各自的 DTS（CPU OPP 表不同）和源码库 `image/Makefile` 的 `DEVICE_PACKAGES`，没有互斥的配置项，
所以留在同一个 target。TYFCA1 是 1G PON 机型，1×2.5G + 1×1G LAN，无 FXS / FTTR / USB。
**首次启动必须进 LuCI 把线路协议从默认的 10G EPON（`epon-d10g`）改成 `gpon` 或 `epon`**——
TYFCA1 的光口不支持 10G EPON，不改则 SerDes 锁不住局端信号，光纤上行无法注册（LAN 正常，可进 LuCI）。
TYFCA1 不支持 ASIC / 非 ASIC 变体，`devices.txt` 里只有一行。

一个机型因硬件差异分出的可独立刷入的版本（如 TYFZA1 的 ASIC / 非 ASIC）是**变体**，
每个变体在 `devices.txt` 里各占一行，见 [GLOSSARY.md](GLOSSARY.md)。

`an7581` 是第二条非 MTK 源码线：Airoha 的 PON 网关芯片，源码库 `JimLee1996/ponwrt` 的
`selfbuild` 分支自带 WED / NPU 补丁与 `pon_drivers` / `pon_userspace` 两个闭源 feed，
所以 `feeds.conf.default` 必须原样使用。它编两台设备：H3C HM2004-DU（带无线，同时产出
`-recovery.itb` 恢复镜像）与 Nokia XG-040G-MD（UBI 布局，无无线）。同一份 DTS 派生的
`nokia_xg-040g-md-ubi-usb-sfp` 变体没有声明——用户手上没有那台机器，多编一个只会让发布页
出现分不清该刷哪个的文件。

**新增一台设备只改 `devices.txt` 一行；新增一条源码线只加一个目录。两种情况都不用动 workflow。**

## 仓库结构

```
targets/<name>/   一个构建目标的全套输入：源码库、平台/子平台、设备清单、三份配置、配置前后的脚本
lib/              target 声明的读取与配置渲染（target.sh）、修补机制（fix.sh）
.github/          workflow（CWRT-ALL / WRT-CORE / Clean）与构建主机准备脚本
docs/adr/         架构决策记录
docs/agents/      协作约定（issue 跟踪、triage 标签、领域文档）
GLOSSARY.md       术语表：target / 设备 / 变体 / 源码库 / 平台 / 子平台
AGENTS.md         给自动化 agent 的仓库约定
```

- **`targets/`** —— 配置的唯一来源。每个子目录是一个 target，目录名即 target 名（小写）。
  目录内自述五件事：源码库与分支、平台与子平台（`target.conf`）、启用的设备（`devices.txt`）、
  三份配置（`chip.config` / `packages.config` / `general.config`）、配置前后的脚本（`scripts/`）。
  改配置就是改目录。详见 [targets/README.md](targets/README.md)。
- **`lib/target.sh`** —— 把 target 目录读成「变量集合 + 校验结果」，提供 `list` / `load` /
  `devices` / `render` / `check` 五个子命令。workflow 只通过它取用配置，不自己解析任何一份文件。
- **`lib/fix.sh`** —— 修补机制：执行一条修补命令，按「守卫路径」的内容哈希判断是否真的生效。
  它只提供机制，不含任何补丁内容；补丁由各 target 的脚本声明。
- **`.github/workflows/`** —— `CWRT-ALL.yml` 是入口（手动触发 + 动态矩阵），`WRT-CORE.yml`
  是可复用的编译核心，`Clean.yml` 清理缓存与固件发布（手动触发，以及编译后由 `CWRT-ALL` 调用）。
- **`.github/scripts/`** —— 选择串解析、构建主机准备（复用 runner 的 Go / Rust 工具链）、
  工具链指纹（`toolchain-fingerprint.sh`）、缓存清理（`prune-cache.sh`）与固件发布清理（`prune-release.sh`）。

## 一次构建做了什么

`CWRT-ALL` 自己有四个 job（`clean-workflows` / `prepare` / `config` / `clean`），`config` 按矩阵为每个
target 调用一次 `WRT-CORE`，后者内部只有一个 `core` job。串起来看：

1. **`clean-workflows`** —— 删掉旧的 workflow 运行记录（保留最近 3 天）。发布的保留归 `Clean`，
   这里不再碰 Release 与 tag。
2. **`prepare`** —— `.github/scripts/resolve-targets.sh` 把 `TARGETS` 输入解析成 JSON 矩阵。
   名单来自 `lib/target.sh list`，即 `targets/` 下的目录本身，**不写死**。
3. **`config`** —— 按矩阵每个 target 调一次 `WRT-CORE.yml`（`fail-fast: false`，一个失败不影响其他）。
4. **`core`** —— 真正编译的那个 job，每个 target 一个，见下表。
5. **`clean`** —— 全部 target 编译成功后调用 `Clean.yml`，把每个 target 的固件发布裁到最近 3 条。
   编译失败时它不跑（没产出新固件就不该裁旧的），清理失败则把整个 run 标红。

`WRT-CORE` 内部按顺序做这些事，每一步的输入都能在 target 目录里找到对应文件：

| 步骤 | 做什么 |
|---|---|
| 读声明 | `lib/target.sh load` 取平台、子平台、源码库；`WRT_REPO` / `WRT_BRANCH` 没传参就回落 `target.conf` |
| 克隆源码 | `git clone --depth=1 --single-branch --branch <分支> <源码库>` 到 `./wrt/` |
| feeds | `feeds update -a` / `install -a`，**不重写 `feeds.conf.default`** |
| 配置前 | 跑 `targets/<name>/scripts/pre-config.sh`（可缺失）：改 feeds、换包源码 |
| 渲染配置 | `lib/target.sh render` 拼出 `.config`：设备行 → `chip.config` → `packages.config` → `general.config` |
| 配置后 | 跑 `targets/<name>/scripts/post-config.sh`（可缺失）：改写源码默认值（IP、主机名、SSID）、打补丁 |
| 准备主机 | `prepare-build-host.sh` 复用 runner 的 Go；`make defconfig`；`make clean` |
| 工具链缓存 | `toolchain-fingerprint.sh` 按最终 `.config` 算指纹；命中就恢复 `staging_dir/host`、`staging_dir/toolchain-*`、`build_dir/host`、`build_dir/toolchain-*` 并修正时间戳 |
| 准备 Rust | `prepare-rust.sh` 复用 runner 的 Rust |
| 编译 | `make download` 后 `make -j`（失败回落 `make -j1 V=s`）；成功后按同一指纹存工具链缓存 |
| 发布 | 上传产物、发 Release（含源码、分支、提交、配置、平台、登录地址、内核版本、插件列表） |

勾上 **`TEST`** 时跳过工具链缓存、Rust 工具链、下载与编译，只跑「读声明 → 克隆 → feeds → 配置前 →
渲染 → 配置后 → defconfig」这一段，然后照样把 `.config` 作为 `Config-*.txt` 发出去。它验的正是
`render` 拼出来的那份配置能不能被真实构建流程接受。

### 工具链缓存

只缓存工具链，不缓存 `.ccache`，也不缓存 `target/` 与 `package/` 的产物。

键是 `toolchain-<源码库>-<分支>-<主机>-<指纹>`，指纹由 `.config` 里的 `ARCH` / `CPU_TYPE` /
`GCC_VERSION` / `BINUTILS_VERSION` / `LIBC`、上游的 `toolchain/build_version`、以及 `toolchain/`
目录的内容哈希算出。所以 mt7981 与 mt7986 这类同源同架构的 target 天然共用一份，而上游换了
gcc 补丁或 binutils 小版本时会自动分到新键，不会拿旧工具链去编新源码。`tools/` 不参与指纹：
它变动频繁得多，哈希进去等于每次上游提交都让缓存失效。

主机段取自构建机的 `/etc/os-release`（如 `ubuntu-24.04`）与 `RUNNER_ARCH`，因为缓存的是
`staging_dir/host` 这类为构建主机编译的产物，跨发行版复用属于静默错配
（[ADR-0009](docs/adr/0009-ubuntu-2404-and-host-in-cache-key.md)）。`WRT-CORE` 统一跑在
`ubuntu-24.04` 上，`CWRT-ALL` 与 `Clean` 不编固件，保持 `ubuntu-latest`。

缓存放在 `make defconfig` 之后恢复，因为指纹要读最终的 `.config`；而 `make clean` 只删
`build_dir/target-*` 与 `staging_dir/target-*`，碰不到上面那四个目录，所以顺序是安全的。

两条运维须知：

- **7 天不用就过期。** GitHub 的缓存会驱逐 7 天内没被访问过的条目，仓库总量上限 10 GB（LRU）。
  所以隔久不编，第一次必然未命中，那是过期不是坏了。
- **时间戳要往前推，不能停在"现在"。** 缓存恢复出来的 mtime 是打包那一刻的，早于刚克隆的源码，
  直接编会判定"源码更新了"而整段重编。修正步骤把普通文件 touch 到现在、把戳记推到 `now + 6 小时`
  （实测最长构建 3h12m 的一倍余量），且所有戳记用同一个绝对时间——分多次 `touch -d now+X` 会差出
  微秒，而 `timestamp.pl` 是严格比较，微秒级的落后同样会触发重编。

> 目前 `CWRT-ALL` 只保留手动触发。定时触发（每周一）在 workflow 里被注释掉了，需要恢复时取消
> `on.schedule` 的注释即可。

## 怎么只编一个 target

在 Actions 里手动运行 `CWRT-ALL`，`TARGETS` 输入决定这次编哪些：

| `TARGETS` 填什么 | 效果 |
|---|---|
| 留空 | 编**全部** target（`targets/` 下有几个目录就编几个） |
| `mt7981` | 只编 `mt7981` 这一个 |
| `mt7981 mt7986` 或 `mt7981,mt7986` | 编这两个，逗号或空格分隔都认 |

名字就是 `targets/<name>/` 的目录名，小写。写错名字会在解析阶段直接报错并点出哪个名字不认识，
不会静默少编一个；只有空白或只有逗号不算留空，会报错而不是退化成全编。

`PACKAGE` 输入可以临时调整插件包（多个用 `\n` 隔开），它会在配置后追加进 `.config`。

## 产物

每个 target 一次编译产出一个 Release，标签形如 `mt7986-chasey-dev-25.12-26.12.06-10.11.14`
（`<target>-<源码 owner>-<分支>-<编译开始时间>`）。Release 里主要是这几类文件：

- `Config-<target>-<owner>-<分支>-<时间>.txt` —— 这次实际生效的完整 `.config`。
- 固件包，文件名在源码库原名后追加来源、分支与时间，例如
  `mediatek-filogic-netcore_n60-pro-squashfs-sysupgrade-chasey-dev-25.12-wifi-yes-26.12.06-10.11.14.itb`。
- `<平台>-<子平台>-<owner>-<分支>-wifi-yes-<时间>.manifest` —— 这次编进去的包清单与内核版本。

文件名里带的是**平台名**（`mediatek`）而不是 target 名（`mt7986`）；同一个 Release 里可能有多台
设备的固件，刷之前请认准设备名。固件信息里的时间是**编译开始**的时间，方便核对源码库的提交。

## 本地核对

本仓库不维护测试套件（[ADR-0005](docs/adr/0005-no-test-suite.md)），验证只有两条路径。

```sh
bash lib/target.sh list                       # 有哪些 target，一行一个
bash lib/target.sh load    mt7981             # 四个声明键，key=value
bash lib/target.sh devices mt7986             # 启用的裸设备名
bash lib/target.sh render  mt7981             # 会写进 .config 的完整片段
bash lib/target.sh check   mt7981             # 声明是否自洽
bash lib/target.sh check   mt7981 symbols.txt # 再核对设备名是否存在于源码库
```

`check` 查的是：目录存在、`target.conf` 四个键齐全、三份配置文件齐全、配置文件里没有偷偷声明设备。
退出码 `0` 表示通过（可能带 `::warning::`），`1` 表示前置条件不成立（会指出文件与行号），
`2` 表示用法错误。

改 `lib/` 或 workflow 时 `check` 不覆盖那部分——那部分靠跑一次 `CWRT-ALL`，勾上 `TEST` 看日志。

## 改动前必须知道的几条

大部分写错**不会报错**：编译照常成功、CI 全绿，产物却是错的。少数会被 `check` 挡住，但 `check`
只在本地跑，CI 不调用它。完整解释见 [targets/README.md](targets/README.md) 第 5 节与对应 ADR。

- **子平台必填。** 省略 `TARGET_SUBTARGET` 时源码库内部的 kconfig 会静默落到 `SUBTARGETS` 的第一项，
  编出一台毫不相干的机器。
- **真正的芯片开关是 `CONFIG_MTK_FIRST_IF_MT798x`。** `CONFIG_MTK_CHIP_MT798x` 是没有 prompt 的裸
  `bool`，手写 `=y` 会被 kconfig 忽略；两行都保留，是为了给读文件的人留路标。
- **`CONFIG_WARP_VERSION` / `CONFIG_WARP_CHIPSET` 必须写死。** 它们的 `default` 条件引用的是不存在的
  子平台名，永远不命中，不写就落到兜底值（`mt7988`）——固件能刷、能启动，无线加速是坏的
  （[ADR-0004](docs/adr/0004-warp-must-be-explicit.md)）。
- **不要重写 `feeds.conf.default`。** 它带着闭源驱动 feeds（`pon_drivers` / `pon_userspace`），
  覆盖后这些包会直接从编译里消失。真要改 feeds，唯一入口是 target 自己的 `pre-config.sh`。
- **设备只在 `devices.txt` 里声明。** 配置文件里出现 `CONFIG_TARGET_DEVICE_` 会被 `check` 判为失败。
- **两个 target 的脚本逐字节相同是刻意的。** 不抽公共层是为了让「改一个 target」的成本固定在一次编译
  （[ADR-0003](docs/adr/0003-repeat-is-deliberate.md)）；改完记得 `diff` 另一份——这一条没有工具兜底。

## 文档索引

| 想知道什么 | 去哪 |
|---|---|
| 术语的准确含义（target / 设备 / 源码库 / 平台 / 子平台） | [GLOSSARY.md](GLOSSARY.md) |
| target 目录怎么组织、怎么加设备、怎么加 target、有哪些坑 | [targets/README.md](targets/README.md) |
| 为什么是现在这个结构 | [docs/adr/](docs/adr/)（9 篇决策记录） |
| 自动化协作约定 | [AGENTS.md](AGENTS.md)、[docs/agents/](docs/agents/) |

## U-BOOT

刷机用的 U-BOOT（开源与闭源固件均支持）：

https://github.com/VIKINGYFY/UBOOT-CI/releases

## 交流

- IPQ 技术讨论群（免费）：https://qm.qq.com/q/v7nMhzB4oU
- LiBwrt-Ai 学习群（AI 中转站）：https://qm.qq.com/q/HTa7OiWNCU

[![Stargazers over time](https://starchart.cc/VIKINGYFY/CloseWRT-CI.svg?variant=adaptive)](https://starchart.cc/VIKINGYFY/CloseWRT-CI)
