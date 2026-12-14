# CloseWRT-CI

用 GitHub Actions 云编译 OpenWrt / ImmortalWrt 固件，编完发布到 Releases。

仓库把「一条源码线 + 一套配置 + 一组设备」打包成一个**构建目标（target）**，一个目标一个目录，
全部放在 `targets/` 下。CI 不保存写死的 target 名单，编哪些、怎么编都由目录里的声明决定：
要看清一次构建做了什么，读一个目录就够了。

## 当前构建目标

| target | 源码库 | 分支 | 平台 / 子平台 | 启用的设备 |
|---|---|---|---|---|
| [`mt7981`](targets/mt7981/target.conf) | `chasey-dev/immortalwrt-mt798x-rebase` | `25.12` | `mediatek` / `filogic` | `zhao_7981r128-mtkuboot` |
| [`mt7986`](targets/mt7986/target.conf) | 同上 | `25.12` | `mediatek` / `filogic` | `netcore_n60-pro-mtkuboot`、`netcore_n60-pro` |
| [`rtl9617c`](targets/rtl9617c/target.conf) | `crysister/rtl9617c-immortalwrt` | `master` | `rtl9617c` / `generic` | TYFZA1 四变体、`tianyi_tyfca1_2p5g` |
| [`rtl9617c-tyfca1-wifi`](targets/rtl9617c-tyfca1-wifi/target.conf) | `JimLee1996/rtl9617c-immortalwrt` | `feat/tyfca1-wifi` | `rtl9617c` / `generic` | `tianyi_tyfca1_2p5g` |
| [`an7581`](targets/an7581/target.conf) | `JimLee1996/ponwrt` | `selfbuild` | `airoha` / `an7581` | `h3c_hm2004-du`、`nokia_xg-040g-md-ubi` |

拆 target 的判据是**配置互斥**：一份配置只能服务一款芯片时各自成 target，没有互斥 `choice` 的
机型可以共用一个 target（[ADR-0002](docs/adr/0002-one-target-per-chip.md)）。

`rtl9617c` 的 TYFCA1 是 1G PON 机型，**首次启动必须进 LuCI 把线路协议从默认的 `epon-d10g`
改成 `gpon` 或 `epon`**，否则光纤上行无法注册（LAN 仍可用）。机型与变体的区别见
[GLOSSARY.md](GLOSSARY.md)。

`rtl9617c-tyfca1-wifi` 编的是 TYFCA1 WiFi 修复分支，只含 `tianyi_tyfca1_2p5g`，不编 TYFZA1；
它没有 FTTR 下行光口与 FXS，因此不选 `openwrt-fttr` / `kmod-tyfza1-cane-fpga`。该分支从更早的
`master` 分出，比 `crysister` 的 `master` 落后若干提交，TYFZA1 的驱动修复不在其中——这也是它
不能与 `rtl9617c` 共用一个 target 的原因。

**新增一台设备只改 `devices.txt` 一行；新增一条源码线只加一个目录。两种情况都不用动 workflow。**

## 仓库结构

```
targets/<name>/   一个 target 的角色文件：源码线、设备、芯片/驱动/包/DIY/构建策略、hooks.sh
lib/              target.sh（声明读取与 render）、hooks.sh（调用点）、packages.sh、fix.sh（修补机制）
.github/          workflow 与构建主机准备脚本
docs/adr/         架构决策记录
GLOSSARY.md       术语表：target / 设备 / 变体 / 源码库 / 平台 / 子平台
AGENTS.md         给自动化 agent 的上下文地图与注释契约
```

`targets/` 是配置的唯一来源。每个文件只回答一个问题，改什么就读哪个文件，见
[targets/README.md](targets/README.md)。

## 一次构建做了什么

`CWRT-ALL` 有四个 job（`clean-workflows` / `prepare` / `config` / `clean`），`config` 按矩阵为每个
target 调用一次 `WRT-CORE`。`WRT-CORE` 内部按顺序：

| 步骤 | 做什么 |
|---|---|
| 读声明 | `lib/target.sh load` 取源码库、分支、平台、子平台，拼出仓库地址与缓存键 |
| 克隆源码 | `git clone --depth=1 --single-branch --branch <分支> <源码库>` 到 `./wrt/` |
| feeds | `feeds update -a` / `install -a`，**不重写 `feeds.conf.default`** |
| 配置前 | `lib/hooks.sh pre <target>`：改 feeds、换包源码 |
| 渲染配置 | `lib/target.sh render` 拼出 `.config`：平台行 → 子平台行 → 设备行 → 各角色文件 |
| 配置后 | `lib/hooks.sh post <target>`：改写源码默认值（IP、主机名、SSID）、打补丁、追加私有配置 |
| 准备主机 | 复用 runner 的 Go；`make defconfig`；`make clean` |
| 工具链缓存 | 按最终 `.config` 算指纹；命中就恢复并修正时间戳 |
| 编译 | `make download` 后 `make -j`（失败回落 `make -j1 V=s`） |
| 发布 | 上传产物、发 Release（含源码、分支、提交、配置、平台、登录地址、内核版本、插件列表） |

勾上 **`TEST`** 时跳过缓存、Rust、下载与编译，只跑「读声明 → 克隆 → feeds → pre hooks → render →
post hooks → defconfig」，然后把 `.config` 作为 `Config-*.txt` 发出去。它验的正是 `render` 拼出来的
配置能不能被真实构建流程接受。

## 工具链缓存

只缓存 `staging_dir/host`、`staging_dir/toolchain-*`、`build_dir/host`、`build_dir/toolchain-*`。
键是 `toolchain-<源码库>-<分支>-<主机>-<指纹>`，指纹取最终 `.config` 里的工具链版本、上游
`toolchain/build_version` 与 `toolchain/` 目录内容，主机段取 `/etc/os-release` 与 `RUNNER_ARCH`。
同源同架构的 target 共用一份，上游换工具链版本时自动分到新键
（[ADR-0007](docs/adr/0007-toolchain-cache-is-fingerprint-keyed.md)、
[ADR-0009](docs/adr/0009-ubuntu-2404-and-host-in-cache-key.md)）。

缓存 7 天不用就过期；恢复后必须把 mtime 推到源码之后（普通文件到现在，戳记到 `now + 6 小时`），
否则会整段重编。

> 目前 `CWRT-ALL` 只保留手动触发。定时触发在 workflow 里被注释掉了。

## 怎么只编一个 target

在 Actions 里手动运行 `CWRT-ALL`，`TARGETS` 留空编全部，填 `mt7981` 只编一个，填
`mt7981 mt7986` 或 `mt7981,mt7986` 编两个。名字就是 `targets/<name>/` 的目录名，写错会在解析
阶段直接报错。`PACKAGE` 输入可以临时追加插件包（多个用 `\n` 隔开）。

## 产物

每个 target 一次编译产出一个 Release，标签形如 `mt7986-chasey-dev-25.12-26.12.06-10.11.14`。
里面是 `Config-<target>-<owner>-<分支>-<时间>.txt`（实际生效的完整 `.config`）、固件包，以及
`<平台>-<子平台>-...-<时间>.manifest`（包清单与内核版本）。文件名带的是**平台名**
（`mediatek`）而不是 target 名（`mt7986`）；同一个 Release 里可能有多台设备，刷之前认准设备名。

## 本地核对

本仓库不维护测试套件（[ADR-0005](docs/adr/0005-no-test-suite.md)），验证只有两条路径：

```sh
bash lib/target.sh check <target>   # 声明自洽性
```

以及手动跑一次 `CWRT-ALL`（勾上 `TEST`）看日志。`check` 覆盖声明层，`TEST` 覆盖“配置能不能被真实
构建流程接受”。`check` 不检查 `lib/` 与 workflow，那部分只能靠 `TEST`。

## 改动前必须知道的几条

写错大多**不会报错**：编译照常成功、CI 全绿，产物却是错的。子平台、芯片开关、`WARP_*`、feeds
与设备声明的坑各有唯一一份说明，见 [targets/README.md](targets/README.md)；注释约定见
[AGENTS.md](AGENTS.md)。

## 文档索引

| 想知道什么 | 去哪 |
|---|---|
| 术语的准确含义 | [GLOSSARY.md](GLOSSARY.md) |
| target 目录怎么组织、怎么加设备、怎么加 target、有哪些坑 | [targets/README.md](targets/README.md) |
| 为什么是现在这个结构 | [docs/adr/](docs/adr/) |
| 自动化协作约定与上下文地图 | [AGENTS.md](AGENTS.md)、[docs/agents/](docs/agents/) |

## U-BOOT

刷机用的 U-BOOT（开源与闭源固件均支持）：https://github.com/VIKINGYFY/UBOOT-CI/releases

## 交流

- IPQ 技术讨论群（免费）：https://qm.qq.com/q/v7nMhzB4oU
- LiBwrt-Ai 学习群（AI 中转站）：https://qm.qq.com/q/HTa7OiWNCU

[![Stargazers over time](https://starchart.cc/VIKINGYFY/CloseWRT-CI.svg?variant=adaptive)](https://starchart.cc/VIKINGYFY/CloseWRT-CI)
