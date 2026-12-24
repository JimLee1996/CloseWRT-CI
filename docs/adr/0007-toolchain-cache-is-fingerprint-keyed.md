# ADR-0007：工具链缓存按指纹分键，且只缓存工具链

## 状态

已接受（2026-12-24 修订：`tools/` 纳入指纹）

## 背景

仓库原本缓存三样东西，键是 `<前缀>-<源码提交哈希>`：

```
./wrt/.ccache
./wrt/staging_dir/host*
./wrt/staging_dir/tool*
```

前缀里带着 target 名，键里带着每次克隆的 HEAD。这套设计有三个问题，都在实测里露了出来。

**其一，`.ccache` 买不到任何东西。** 同一个 target、同样 125 条 `make[3] -C package/`：

| | `.ccache` | `package/compile` 耗时 |
|---|---|---|
| 命中 | 497 MB 已恢复 | 15.3 分钟 |
| 冷编 | 无 | 14.6 分钟 |

冷编反而更快。`.ccache` 在磁盘上占 946 MB，压缩后约 497 MB，换来的收益是零。它还要
`CONFIG_CCACHE=y` 才能启用，而这个开关同时把 `ccache` 与 `xxhash` 塞进 `tools-y`，
让每个工具的 `/compile` 都依赖 `ccache/compile`——为一个没收益的机制多编两个 host 工具。

**其二，键里的提交哈希让缓存几乎不可能命中。** 实测 5 次 `CWRT-ALL` 只有 1 次命中，而那是
因为上游分支恰好没动（`chasey-dev/immortalwrt-mt798x-rebase` 的 `25.12` 停在
`573c5cd2`）。上游每推一个提交，键就变，整份缓存作废——**而工具链与源码提交根本没有关系**：
gcc 版本、binutils 版本、C 库、`toolchain/` 下的补丁才是它的输入。

**其三，代际轮转 job 在解决一个不该存在的问题。** 因为键随提交变，缓存会无限积累，
于是有了 `cache-rollover`：每次编译成功后删掉除当前代以外的所有同前缀缓存。它带来的复杂度是
一个额外的 job、两个 job 输出（`cache_prefix` / `cache_key`）、一次 `gh cache list` 全量查询，
以及一个"当前代缓存尚不存在"的竞态分支。而如果键本身是有界的，这套东西就不需要存在。

## 决定

**只缓存工具链，键由指纹算出，删掉代际轮转。**

缓存的路径收窄为四组，正好是工具链及其 host 依赖的产物：

```
./wrt/staging_dir/host
./wrt/staging_dir/toolchain-*
./wrt/build_dir/host
./wrt/build_dir/toolchain-*
```

键是 `toolchain-<源码库>-<分支>-<指纹>`，指纹由 `.github/scripts/toolchain-fingerprint.sh` 计算
（[ADR-0009](0009-ubuntu-2404-and-host-in-cache-key.md) 之后，键里还带一段构建主机标识：
`toolchain-<源码库>-<分支>-<主机>-<指纹>`）：

```
<ARCH>-<CPU_TYPE>-<GCC_VERSION>-<BINUTILS_VERSION>-<LIBC>-<build_version>-<toolchain/ 内容哈希>-<tools/ 内容哈希>
```

前五项读最终的 `.config`，`build_version` 读上游的 `toolchain/build_version`，末项是
`toolchain/` 与 `tools/` 目录下所有文件内容的 md5 汇总。任何一个变了就换新键，旧键自然老化。

**`tools/` 必须参与指纹。** 缓存包含 `staging_dir/host` 与 `build_dir/host`，它们的产物由
`tools/` 编出。只哈希 `toolchain/` 时，上游新增或更新 host 工具依赖会命中缺少产物的旧缓存；
2026-12 的 `libtool.m4` 缺失就是该盲区实际触发的故障。旧缓存会因新键自然失效，代价是一次冷编。

**不给 `restore-keys`，只认精确命中。** 写成前缀（`toolchain-<源码库>-<分支>-`）会匹配到任意一代，
而上游只改一个 musl 补丁时目录名（`ARCH`/`GCCV`/`LIBC`）根本不变，旧工具链就会被悄悄装回来——
编得过，产物却和配置说的不是一回事。未命中就是一次冷编，代价明确、看得见，比这好。

**缓存恢复挪到 `make defconfig` 之后。** 指纹要读最终的 `.config`，早于它就等于按未定型的配置
算键。这个顺序安全，因为 `make clean` 只删 `build_dir/target-*` 与 `staging_dir/target-*`
（见 OpenWrt 顶层 `Makefile` 的 `_clean`），碰不到上面那四个目录。

**时间戳修正改成两批、且用同一个绝对时间。** 缓存里的 mtime 是打包那一刻的，全部早于刚克隆的
源码，`timestamp.pl -n` 会判定"源码更新了"而让 `tools/compile` 与 `toolchain/compile` 整段重编。
修正把普通文件 touch 到**现在**、把戳记（含 `staging_dir/host/.prepared`）推到 **`now + 6 小时`**。
6 小时取自实测最长构建 3h12m，留一倍余量。
所有戳记必须用同一个绝对时间：分多次 `touch -d now+X` 会差出微秒，而 `timestamp.pl` 是严格比较，
微秒级的落后同样会触发重编。

**保存前量体积。** 低于 200 MB 视为"没编完"，跳过保存并 `::warning::`。参考实现踩过这个坑：
一份 12880 字节的空缓存被存下来，之后每次命中都用它，症状是"命中了却照样重编"，极难查。

**保存步骤 `continue-on-error: true`。** mt7981 与 mt7986 同源同架构、指纹相同，两个 matrix job
会抢同一个键；后到的报"键已存在"是正常竞争，不该把编译判红。

**删掉 `cache-rollover` job**，连同 `core` 的 `cache_prefix` / `cache_key` 两个输出、`CWRT-ALL`
里的解释注释、以及 ADR-0006 的相关段落。跨分支积累的旧工具链交给 `Clean.yml` 的手动全清——
那是唯一能覆盖全部分支的入口。

## 理由

**为什么指纹而不是源码提交。** 工具链的输入是 gcc/binutils/libc 的版本以及 `toolchain/`、
`tools/` 下的源码和补丁，不是业务代码。用提交哈希做键，等于每次上游推包清单都丢掉一份完全
有效的工具链。指纹直接描述"这份工具链是怎么编出来的"，这才是缓存的正确性依据。

**为什么删 `cache-rollover` 而不是留着。** 它存在的唯一理由是"键随提交变导致无限积累"。
键改成指纹后，同一份源码分支只会有少数几代（每次 gcc/binutils/libc/补丁变动一代），
GitHub 自己的 10 GB LRU 与 7 天未访问驱逐就够了。留着一个解决已不存在问题的 job，
是纯粹的维护负担。

**为什么把指纹做成独立脚本而不是塞进 yml。** 本仓库没有测试套件（见
[ADR-0005](0005-no-test-suite.md)），一个能单独跑、把 `gcc= binutils= libc= 哈希=` 打出来的脚本，
是缓存未命中时唯一的诊断手段。塞进 yml 就只能靠读日志猜。

**为什么放弃 `.ccache` 而不是修它。** 实测收益为零（上表）。保留它要付的代价是：
946 MB 缓存预算、`CONFIG_CCACHE=y` 带来的两个多余 host 工具、以及每次 `make clean` 后
`.ccache` 与源码树不一致时的隐蔽失效。零收益换三项负担，不划算。

## 后果

- **`targets/*/build.config` 里的 `CONFIG_CCACHE=y` 全部删除。** 顺带的自愈效应：
  `CONFIG_CCACHE` 会改变 `tools/compile` 的戳记文件名（戳记编码了启用的工具集合），
  所以删掉它会让 `tools/compile` 自动重跑一次——这是免费的、不需要额外处理的。
- **缓存命中的收益集中在 `tools/compile`（约 10-15 分钟）与 `toolchain/compile`（约 11-16 分钟）。**
  `target/` 与 `package/` 不缓存，它们仍然每次全编。这是刻意的：它们的输入是包清单与源码，
  变动远比工具链频繁，缓存命中率会低到不值得那份复杂度。
- **7 天不用就过期。** GitHub 驱逐 7 天内没被访问过的条目。隔久不编，第一次必然未命中。
  这是已知行为，不是 bug——本仓库不为此加定时保活任务。
- **`.github/scripts/toolchain-fingerprint.sh` 是新增的第六个脚本**，与其余脚本同形
  （位置参数 `<TOPDIR>`、`GITHUB_OUTPUT` 输出、`::error::` 注解）。
- **`prune-cache.sh` 的 `--keep` / `--ref` 参数不再有调用方。** 保留它们：手动清理时仍有价值，
  且删掉参数会让脚本的用法收窄，收益为零。
- **指纹覆盖 `toolchain/` 与 `tools/`，不覆盖 `feeds`、`package/`。** 后两者不属于缓存的
  host 工具产物输入，仍然每次从当前源码编译。

## 何时重新考虑

- **`tools/` 变动导致缓存命中率明显下降。** 届时应评估把 host 工具拆成独立缓存，而不是从
  指纹里移除 `tools/`，否则会重新引入"命中却缺产物"的错误缓存。
- **`target/` 或 `package/` 的编译时间成为主要成本。** 目前它们在 15 分钟左右，工具链是 25 分钟
  上下。若比例反转，缓存策略应当重新算。
- **GitHub 调整缓存配额或驱逐策略**（例如取消 7 天规则）。README 里的运维须知要跟着改。
- **上游开始维护 `tools/*/Config.version`。** 届时可以低成本地把 host 工具版本纳入指纹，
  消除上面那个盲区。

## 相关

- [ADR-0005](0005-no-test-suite.md)：不维护测试套件。指纹脚本之所以独立成文件，正是为了可单独诊断。
- [ADR-0006](0006-clean-owns-retention.md)：清理与保留归 `Clean` 独有。本 ADR 删掉 `cache-rollover`
  后，"缓存只走手动路径"的理由改由指纹分键给出。
- 参考实现：`refer/Actions-OpenWrt-RTL9617C/.github/scripts/toolchain-fingerprint.sh`
  与它的两个 workflow（`toolchain-builder.yml` / `openwrt-builder.yml`）。本 ADR 借用了它的
  指纹思路、两批时间戳修正、以及保存前的体积检查。
