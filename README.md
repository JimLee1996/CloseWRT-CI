# 高质量<免费>交流群

点击链接加入群聊【IPQ技术讨论群】：https://qm.qq.com/q/v7nMhzB4oU
该群为普通交流群。

# 高质量<付费>中转站

点击链接加入群聊【LiBwrt-Ai学习】：https://qm.qq.com/q/HTa7OiWNCU
该群为AI中转站群。

# CloseWRT-CI

本项目把「一条源码线 + 一套配置」打包成一个**构建目标（target）**，一个目标一个目录，
全部放在 `targets/` 下。要看清一次构建做了什么，读一个目录就够了。

源码：

https://github.com/chasey-dev/immortalwrt-mt798x-rebase.git

https://github.com/Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly.git

# U-BOOT

全新UBOOT支持开源和闭源固件：

https://github.com/VIKINGYFY/UBOOT-CI/releases

# 注意

本项目支持由 `targets/<name>/target.conf` 声明了**平台**（`TARGET_PLATFORM`）与
**子平台**（`TARGET_SUBTARGET`）的源码线。子平台必须显式写出：省略时源码库内部的 kconfig
会静默落到 `SUBTARGETS` 的第一项，编出一台毫不相干的机器，而编译全程零报错。

配置的唯一来源是 `targets/<name>/` 下的文件。改配置就是改目录，不需要动 workflow；
新增设备只改 `devices.txt` 一行。细节见 [targets/README.md](targets/README.md)。

# 固件简要说明

固件每周一早上5点自动编译。

固件信息里的时间为编译开始的时间，方便核对源码库的提交时间。

# 如何只编一个 target

在 Actions 里手动运行 `CWRT-ALL` workflow，`TARGETS` 输入决定这次编哪些 target：

| `TARGETS` 填什么 | 效果 |
|---|---|
| 留空 | 编**全部** target（`targets/` 下有几个目录就编几个） |
| `mt7981` | 只编 `mt7981` 这一个 target |
| `mt7981 mt7986` 或 `mt7981,mt7986` | 编这两个，逗号或空格分隔都认 |

名字就是 `targets/<name>/` 的目录名，小写；写错名字会在解析阶段直接报错并点出哪个名字不认识，
不会静默少编一个。名单不是写死的：`targets/` 新增目录后留空就编到它，不需要改 workflow 任何一行。
详见 [targets/README.md](targets/README.md) 第 4 节。

# 目录简要说明

**一个目录一个构建目标。**

`targets/`——构建目标。每个子目录是一个 target，目录名就是它的名字，目录内自述源码库、
平台与子平台、启用的设备、配置和配置前后的脚本。**新增设备或新增 target 请从这里开始**：
[targets/README.md](targets/README.md)

`lib/`——target 声明的读取与配置渲染（`lib/target.sh`）。workflow 只通过它取用配置，
不自己解析任何一份配置文件。

`.github/`——CI 配置（workflow 与构建主机准备脚本）。

`docs/adr/`——架构决策记录；`GLOSSARY.md`——术语表（target、设备、平台、子平台等）。

# 本地核对

本仓库不维护测试套件。改动之后要确认声明还站得住，跑这一条：

```sh
bash lib/target.sh check <target>
```

它检查一个 target 是否自洽：目录存在、`target.conf` 四个键齐全、三份配置文件齐全、
配置文件里没有偷偷声明设备。声明不成立时退出 1 并指出文件与行号。

改动 `lib/` 或 workflow 时，`check` 不会替你验证它们——那部分靠改完之后跑一次 `CWRT-ALL`，
把 `TEST` 勾上（只输出配置不编固件）看日志。

[![Stargazers over time](https://starchart.cc/VIKINGYFY/CloseWRT-CI.svg?variant=adaptive)](https://starchart.cc/VIKINGYFY/CloseWRT-CI)
