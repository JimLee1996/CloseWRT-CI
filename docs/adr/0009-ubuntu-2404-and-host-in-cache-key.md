# ADR-0009：构建主机统一到 Ubuntu 24.04，并把主机系统并入工具链缓存键

## 状态

已接受（修订 [ADR-0007](0007-toolchain-cache-is-fingerprint-keyed.md) 的缓存键）

## 背景

`WRT-CORE.yml` 的 `runs-on` 停在 `ubuntu-22.04`，而 `CWRT-ALL.yml` 与 `Clean.yml` 用的是
`ubuntu-latest`（当前即 24.04）。同一套流程因此跑在两种主机上。

ImmortalWrt 的 `init_build_environment.sh` 按发行版给不同的 host 工具：24.04 上是更新的
GCC / LLVM。仓库现在要同时编四条源码线（MTK 两条、Realtek 一条、Airoha 一条），
host 侧过旧时，「配置写错了」和「主机工具太旧」会在同一次失败里混在一起，
排查成本远高于一次冷编。

更麻烦的是缓存。ADR-0007 定下的键是

```
toolchain-<源码库>-<分支>-<指纹>
```

指纹只覆盖 `ARCH` / `CPU_TYPE` / `GCC_VERSION` / `BINUTILS_VERSION` / `LIBC` /
`build_version` / `toolchain/` 与 `tools/` 内容哈希，**不含主机系统**。而缓存里装的是
`staging_dir/host`、`build_dir/host` 这类**为构建主机编译**的产物。换主机后，
22.04 编出的 host 工具会在同一个键下被 24.04 静默恢复——编得过，产物却与"缓存描述的环境"不一致。

## 决定

**`WRT-CORE.yml` 的 `runs-on` 改为 `ubuntu-24.04`，对全部 target 生效。**

不引入 `TARGET_RUNNER` 之类的按 target 覆盖：仓库只保留一套主机环境，
「某条源码线需要更新的主机」就不该变成每个 target 各自声明的属性。

**工具链缓存键加入主机标识。** 键变成

```
toolchain-<源码库>-<分支>-<主机>-<指纹>
```

主机段取 `/etc/os-release` 的 `ID-VERSION_ID`（如 `ubuntu-24.04`），再带上 `RUNNER_ARCH`
（如 `x64`），因为 arm64 runner 的 host 工具同样不能与 x64 混用。

不用 `$ImageOS`：它是 Actions 的实现细节，自托管 runner 上不一定有；
`/etc/os-release` 在任何 Linux 构建主机上都有，且描述的是"真正在跑的系统"。

**`CWRT-ALL.yml` 与 `Clean.yml` 保持 `ubuntu-latest`。** 它们不编固件，
升级的实际风险面只有 `WRT-CORE`。

## 理由

**为什么统一而不是按 target 挑。** 仓库维护的是一套流程，不是四套。让每个 target 声明
自己的 runner，等于把「主机环境」变成第四份需要同步的配置，而它与 target 的构建内容无关。
四条源码线都能在 24.04 上编，就没有理由保留 22.04。

**为什么主机必须进键，而不是只靠"换主机后手动清缓存"。** 手动清理没有触发点，
也挡不住下一次有人把 `runs-on` 改回去。进键的代价是一次冷编——明确、看得见；
不进键的代价是静默错配——编得过、跑得起来，出错时才追溯。

**为什么主机标识取自系统文件而不是 workflow 上下文。** 键要描述"这份缓存是在什么环境里编的"，
`/etc/os-release` 描述的正是这个；`$ImageOS` 描述的是"GitHub 认为这是什么镜像"，
两者在自托管或镜像更新后可能不一致。

## 后果

- **升级后第一次构建全部冷编一次。** 24.04 的 host 段是新键，22.04 的旧缓存不会被命中，
  也不会被误用。旧键随 GitHub 的 7 天未访问驱逐自然老化，不需要额外的清理 job。
- **ADR-0007 的键格式被本 ADR 取代。** 其余结论（只缓存工具链、不给 `restore-keys`、
  时间戳修正、体积门槛）不变。
- **README 里的缓存键说明同步更新。** 否则读者会按旧格式去 GitHub 缓存列表里找键。
- **`ubuntu-24.04` 的镜像内容由 GitHub 维护。** 若某次镜像更新引入不兼容的 host 工具，
  症状会集中在 `tools/compile` 或 `toolchain/compile`；届时应先怀疑主机，再怀疑配置。

## 何时重新考虑

- **GitHub 下线 `ubuntu-24.04` 标签**（或默认镜像迁移到更新的 LTS）。届时改 `runs-on`，
  主机段会随 `/etc/os-release` 自动换键，不需要改缓存逻辑。
- **需要可复现的构建环境**（例如固定到容器镜像摘要）。那时主机段应改成镜像标识，
  而不是发行版版本号。
- **出现"同一份源码在两种主机上产出不同固件"的需求**（例如为旧设备保留 22.04）。
  那说明需要按 target 声明 runner，本 ADR 的前提不再成立。

## 相关

- [ADR-0007](0007-toolchain-cache-is-fingerprint-keyed.md)：缓存策略本体；本 ADR 只改键的主机段。
- [ADR-0008](0008-disable-image-signing.md)：同一次接入 `an7581` 时做的签名取舍。
