# targets/

一个目录 = 一个**构建目标（target）**。

`targets/<name>/` 是这个构建目标的全套输入：编哪个源码库、用哪个平台与子平台、启用哪些设备、
用哪份配置、在什么时机改源码。要理解一次构建，读一个目录就够了；要加一台设备，只改一个文件；
要加一条源码线，只加一个目录。

术语以仓库根的 [`GLOSSARY.md`](../GLOSSARY.md) 为准：**target** 是构建单位，**平台**（`mediatek`、`airoha`）
和**子平台**（`filogic`、`an7581`）是源码库的内部属性，不是 target。

---

## 1. 这是什么

一个 target 目录自述五件事：

| 自述项 | 落在哪个文件 |
|---|---|
| 源码库（仓库 + 分支） | `target.conf` |
| 平台 / 子平台 | `target.conf` |
| 启用的设备 | `devices.txt` |
| 配置（芯片 / 包 / 全局偏好） | `chip.config`、`packages.config`、`general.config` |
| 配置前后的脚本 | `scripts/pre-config.sh`、`scripts/post-config.sh` |

这些文件被 `lib/target.sh` 读成"变量集合 + 校验结果"，workflow 只通过它取用，不自己解析任何一份。
所以**目录是唯一真相来源**：改目录里的东西就够了，不需要改 workflow。

## 2. 目录结构

```
targets/
├── README.md            ← 本文件
└── <name>/              ← 一个构建目标，目录名即 target 名（小写）
    ├── target.conf      ← 必填：源码库 / 平台 / 子平台
    ├── devices.txt      ← 必填：启用的设备，一行一个裸设备名
    ├── chip.config      ← 必填：芯片相关配置
    ├── packages.config  ← 必填：包选择
    ├── general.config   ← 必填：全局偏好
    └── scripts/         ← 可缺失：配置前 / 配置后的脚本
        ├── pre-config.sh
        └── post-config.sh
```

逐个文件：

**`target.conf`** —— shell 变量赋值格式，由 `lib/target.sh` 直接 `source` 进子 shell 读取，不做二次解析。
四个键全部必填，缺任何一个立即失败并指出缺的键名：

```sh
TARGET_SOURCE="chasey-dev/immortalwrt-mt798x-rebase"   # 源码库地址：owner/repository，不带 https:// 与 .git
TARGET_BRANCH="25.12"                                  # 源码库的分支
TARGET_PLATFORM="mediatek"                             # OpenWrt 平台
TARGET_SUBTARGET="filogic"                             # 平台的子平台
```

**`devices.txt`** —— 设备的唯一真相来源。每行一个**裸设备名**（如 `netcore_n60-pro`），不带
`mediatek_filogic_DEVICE_` 前缀。空行和 `#` 注释会被忽略，两端空白会被剥掉。
`CONFIG_TARGET_DEVICE_*` 与 `CONFIG_TARGET_DEVICE_PACKAGES_*=""` 两行由 `render` 自动生成，**不要手写**。

**`chip.config`** —— 芯片相关配置（顶部长尾配置、KMODS、WIFI OPTIONS、MISC 区域）。
这是三个配置文件里唯一必须区分芯片的一份：`CONFIG_MTK_FIRST_IF_MT7981` 与 `..._MT7986` 在同一个
`choice` 里互斥，一份配置只能服务一款芯片。见 [ADR-0002](../docs/adr/0002-one-target-per-chip.md)。

**`packages.config`** —— 包选择（原 `Config/*.txt` 的 PACKAGES 区域）。改包时只碰这个文件，不碰 `chip.config`。

**`general.config`** —— 全局偏好（`CONFIG_TARGET_ROOTFS_INITRAMFS`、默认 IP 之类的通用项）。
每个 target 各存一份、彼此独立，不共享。理由见第 8 节。

**`scripts/pre-config.sh`** —— 配置前调用点。cwd 是克隆下来的源码库根（`./wrt/`）。用途是改 feeds、
替换或更新包源码。**可以缺失**：文件不存在时 workflow 打印一行"跳过"，构建照常进行。

**`scripts/post-config.sh`** —— 配置后调用点。同样以源码库根为 cwd，在 `render` 之后、`make defconfig`
之前跑。用途是改写源码里的默认值（IP、主机名、SSID）与给源码库打补丁。**可以缺失**。

两个调用点必须都可执行（`chmod +x`）。顺序由结构保证（配置前 / 配置后），不依赖文件名排序。

## 3. 加一台新设备

只改 `devices.txt`，一行：

```sh
# 设备清单：每行一个裸设备名，不带 mediatek_filogic_DEVICE_ 前缀。
# 空行和 # 注释会被忽略。

# Netcore N60 Pro（MT7986，mtkuboot 变体）
netcore_n60-pro-mtkuboot
netcore_n60-pro        ← 加这一行
```

步骤：

1. 确认设备名。它是源码库 `target/linux/<平台>/<子平台>/profiles/*.mk` 里
   `DEVICE_<vendor>_<model>` 去掉 `DEVICE_` 前缀后的部分，**大小写与连字符都要一致**。
2. 在对应的 `targets/<name>/devices.txt` 里加一行裸设备名。用 `#` 注释记一句它是什么（半年后你会需要）。
3. 验证：

   ```sh
   bash lib/target.sh check <name>            # 自洽性：缺文件、配置里偷偷声明设备
   bash lib/target.sh render <name> | head    # 看生成的 CONFIG_TARGET_DEVICE_* 行
   ```

4. 提交。**不需要改 workflow、不需要改任何配置文件**——`CONFIG_TARGET_DEVICE_*` 与
   `CONFIG_TARGET_DEVICE_PACKAGES_*=""` 都由 `render` 从这一行展开。

停用一台设备 = 删掉那一行。启用与停用是对称的。

设备名写错不会阻塞构建，但 `check` 会发 `::warning::`（源码库的设备名会随源码线变动，阻塞会让发布卡住）。

## 4. 加一个新 target

从复制一个现有的目录开始，不要从空目录开始：

```sh
cp -r targets/mt7981 targets/<新名>
```

新名用小写（与目录名一致，也是 workflow 的 `WRT_TARGET` 输入值）。然后逐个文件改：

**① `target.conf`** —— 四个键全改。源码库换了就改 `TARGET_SOURCE` / `TARGET_BRANCH`；
芯片换了就改 `TARGET_SUBTARGET`（`filogic` 之外还有 `mt7622`、`an7581` 等）。
**`TARGET_SUBTARGET` 绝对不能留空**，理由见第 5 节第三个坑。

**② `devices.txt`** —— 清空重写。复制来的设备名属于上一个 target 的芯片，在这里全部无效。

**③ `chip.config`** —— 改动最大的一份。第一行 `CONFIG_TARGET_<平台>_<子平台>=y` 跟着平台/子平台改；
其余按源码线分两种：

MTK 源码线至少这几处必须跟着芯片改：

- `CONFIG_MTK_FIRST_IF_<芯片>=y`（真正生效的芯片开关）
- `CONFIG_MTK_CHIP_<芯片>=y`（无效写法，但要留着，见第 5 节）
- `CONFIG_WARP_CHIPSET="<芯片>"` 与 `CONFIG_WARP_VERSION=<n>`（见第 5 节）
- KMODS / WIFI OPTIONS 里所有带芯片型号的符号

非 MTK 源码线（如 `rtl9617c`）没有 `CONFIG_MTK_*` / `CONFIG_WARP_*` 这些符号，要删的是复制过来的
MTK 专属内容：WIFI 配置段、只在上游 MTK 平台存在的 kmod。判据只有一条——**这个符号在新源码库里
存在吗**。删了不存在的符号不会报错，留着才会让配置漂移时说不清哪行是有效声明。

**④ `packages.config`** —— 通常可以直接沿用。只有新源码库缺某个包时才需要删对应行；
删了不存在的包不会报错，但会让产物少一个功能。

**⑤ `general.config`** —— 按新源码线自己的需求调整。这是唯一能表达"这条线与那条线全局偏好不同"的地方
（例如 airoha 源码线需要 `CONFIG_TARGET_ROOTFS_INITRAMFS=y` 才产出 `-recovery.itb`）。

**⑥ `scripts/`** —— 先原样保留，逐条核对每个修补的守卫路径在新源码库里是否还存在。
守卫路径不存在时 `FIX` 会跳过并计入"跳过"项，不会报错——所以**必须自己核对**，否则修补会静默失效。
新源码库特有的修补直接加在这个 target 的脚本里。

**⑦ 不需要改任何 workflow。** `.github/workflows/CWRT-ALL.yml` 的矩阵里没有任何写死的 target
名单：`prepare` job 调 `.github/scripts/resolve-targets.sh`，名单来自 `lib/target.sh list`，
而 `list` 列的就是 `targets/` 下的目录本身。`TARGETS` 输入**留空即全部**，所以新目录建好就
自动被编到——**一行 workflow 都不用加**，`resolve-targets.sh` 也不用动。

想确认它确实已经进入名单：

```sh
bash lib/target.sh list        # 新目录应当出现在输出里，一行一个
```

最后验证：

```sh
bash lib/target.sh check <新名>
```

## 5. 三个必须知道的坑

这三条都会**静默失败**：写错了不报错，编出来的固件是错的，CI 是绿的。

### 坑一：`CONFIG_MTK_CHIP_MT7981=y` 是无效的，真正生效的是 `CONFIG_MTK_FIRST_IF_MT7981=y`

`CONFIG_MTK_CHIP_MT7981` 在 `package/mtk/drivers/mt_wifi/config.in` 里是**没有 prompt 的裸 `bool`**
（`bool` 后面没有字符串）。kconfig 里没有 prompt 的符号不接受用户输入，手写的 `=y` 会被**直接忽略**，
只有别处的 `select` 能把它拉高。真正的开关是 `CONFIG_MTK_FIRST_IF_MT7981`——它是有 prompt 的 `choice`
成员，也是 `CONFIG_MTK_CHIP_MT7981` 的唯一 `select` 来源。

**为什么两行都必须保留**：删掉无效的那行不会报错，但会误导后来的人——看起来"这个文件里没有芯片声明"，
于是有人会去别处找，或者以为改 `FIRST_IF` 就够了而不再核对 `CHIP`。留着它，并在旁边写清楚哪行无效，
是给下一个读这个文件的人留的路标。

**错了会怎样**：如果只保留 `CHIP` 那行而删掉 `FIRST_IF`，芯片开关根本没被打开，编译会走驱动的默认分支，
产出的是一个 wifi 驱动配置完全错误的固件——而编译过程零报错。

### 坑二：`CONFIG_WARP_VERSION` 与 `CONFIG_WARP_CHIPSET` 必须硬编码

这两个符号的 `default` 条件引用的是**不存在的子平台名**，条件永远不成立：

- `package/mtk/drivers/warp/config.in:3-8`：`WARP_VERSION` 是 `int`，`range 1 3`，`default` 挂在
  `mediatek_mt7622` / `mediatek_mt7986` / `mediatek_mt7988` 这些**不存在的子平台**上。
- `package/mtk/drivers/warp/config.in:27-29`：`WARP_CHIPSET` 是 `string`，`default mt7988`。

**为什么必须写死**：`default` 永不命中，不写就取 kconfig 的兜底值。`WARP_VERSION` 落到 `range 1 3`
的下界，`WARP_CHIPSET` 变成 `"mt7988"`——一台**完全无关的芯片**。

**错了会怎样**：WARP 是 MTK 的无线加速驱动，芯片名写错会让它按 mt7988 的硬件参数初始化。
固件能编出来、能刷进去、能启动，wifi 加速是坏的。这类问题在编译日志里一个字都不会出现。

### 坑三：子平台绝不能省略

`target.conf` 的 `TARGET_SUBTARGET` 留空（或写了一个源码库里不存在的子平台名）时，
`lib/target.sh` 会在读声明阶段就失败——这是新结构专门堵上的口子。

但在**源码库内部**，子平台是一个 `choice`：`airoha/Makefile:6` 是
`SUBTARGETS:=en7523 an7581 an7583`，`mediatek` 同理。`choice` 的第一项在没有 `DEFAULT_SUBTARGET` 时
是**可见且默认选中**的。

**错了会怎样**：省略子平台后，kconfig 会**静默落到 `SUBTARGETS` 的第一项**（也就是第一个子平台），
编出一台毫不相干的机器——
设备清单对不上、内核配置对不上、产物文件名对不上，而编译全程零报错。这也是为什么本仓库的
`target.conf` 把子平台列为**必填项**而不是可选项。

## 6. 失败处理分层

构建里有四类「不对」，处理方式**不一样**。混为一谈会两头都错：把该失败的降级成警告，就会产出
「全绿但缺东西」的固件；把该警告的升级成失败，一次源码库改名就能把发布卡死。

| 情形 | 处理 | 谁在做 |
|---|---|---|
| 前置条件不满足（缺目录、缺键、缺 `devices.txt`、缺配置文件、配置文件里又声明设备） | **失败**（退出 1） | `lib/target.sh` |
| 修补命令失败 | 警告，继续 | `lib/fix.sh` |
| 声明与实际可能不符（设备清单为空、设备名不在符号清单里） | 警告，继续 | `lib/target.sh check` |
| 产物缺声明为必需的包 | **失败** | 尚未实现 |

**前置条件一律失败**，不存在「静默成功退出」。最要紧的是 `devices.txt`：它是设备的唯一真相来源，
文件**不存在**意味着声明没写完，`render` 直接失败，而不是输出零台设备——一份零设备的固件能编过、
能刷、CI 全绿，但里面没有任何一台你要的机器。

文件**存在但只有注释**是另一回事：那是合法的「这个 target 暂时不产出固件」声明。`render` 照常
退出 0，`check` 只发一句 `::warning::`。这两件事必须分开，改这里时不要一起动。

**当前实现情况（按规格里的三层编号，别按上面表格的行号）**：

| 规格里的层 | 情形 | 状态 |
|---|---|---|
| 第 1 层 | 修补失败 → 警告继续 | **已实现**（`lib/fix.sh`） |
| 第 2 层 | 声明与实际不符 → 警告继续 | **已实现**（`lib/target.sh check`） |
| 第 3 层 | 产物缺声明必需的包 → 失败 | **尚未实现** |

外加一条横贯三层的规矩：**前置条件不满足一律失败**（上面表格第一行）。

**第 3 层没有实现。** 它在规格里有要求，但没有任何工单要求落地：workflow 里抽出来的 `WRT_LIST`
目前只写进发版说明，不参与判定。所以**不要**以为「CI 绿了就等于产物里的包齐了」——这一层现在
没有任何防线。写在这里是为了不让读的人以为三层都在。

**第 2 层只在本地生效。** 它的「设备名对不上符号清单」分支只在
`bash lib/target.sh check <target> <符号清单>` 时检查，而 `check` **目前只在本地使用，CI 不调用它**
（构建流程里拿不到源码库的符号清单，没有合适的时机）。也就是说第 2 层在真实构建中不会触发，
它是给人在本地改完 `devices.txt` 后自查用的。

## 7. feeds 不要碰

源码库自带的 `feeds.conf.default` **原样使用，不要重写**。

它里面带着闭源驱动 feeds（`pon_drivers` / `pon_userspace`）。用一份自写的 `feeds.conf` 覆盖它，
这些包会直接从编译里消失——而编译依然成功、CI 依然全绿，产物只是少了功能。这类错误在日志里
一个字都不会出现，只能靠人记住这条规矩。

workflow 的 `Update Feeds` 步骤里有同样的注释，两处说的是同一件事。

**真要改 feeds，唯一入口是 `targets/<name>/scripts/pre-config.sh`**：它跑在 feeds 更新之后，
改动留在 target 自己的目录里，看得见、可回滚、不波及别的 target。不要去改 workflow 里那一步。

## 8. 为什么 target 之间会逐字节重复

`targets/mt7981/scripts/pre-config.sh` 与 `targets/mt7986/scripts/pre-config.sh` 逐字节相同，
`post-config.sh` 同理；两份 `general.config` 也完全相同。

**这是刻意的，不是待消除的冗余。** 决定见 [ADR-0003](../docs/adr/0003-repeat-is-deliberate.md)：
两个 target 指向同一个源码库，此刻"抽一个公共 `lib/`"看起来是免费的，但耦合的代价不在今天，
在**改动时机**上——一旦共用，改一个 target 的需求就会波及另一个 target 的构建，而验证一次的成本
是一次完整编译。重复的成本只是"改一处要记得改两处"。

**这条成本没有自动化兜底。** 改完一个 target 的脚本，自己 diff 一下另一个：

```sh
diff targets/mt7981/scripts/pre-config.sh targets/mt7986/scripts/pre-config.sh
diff targets/mt7981/scripts/post-config.sh  targets/mt7986/scripts/post-config.sh
```

两条都无输出即为同步。若将来某个 target 确实需要不同行为，那就让它不同，并在 ADR-0003 里记录偏离
（哪个 target、为什么、偏离了什么）——差异是被允许的，忘记同步才是要防的。

`targets/rtl9617c/` 与 `targets/an7581/` 就是这样偏离的 target：前者是非 MTK 源码线，后者是
`airoha` 平台，脚本与配置都**不**逐字节相同。逐条理由记在
[ADR-0003](../docs/adr/0003-repeat-is-deliberate.md) 的"已记录的偏离"一节。上面那两条 `diff`
只覆盖 mt7981 与 mt7986；再新增 target 时，把 `diff` 的两边换成"新目录 vs 它复制自的那个目录"，
每一处差异都应当能在 ADR-0003 里查到理由。

## 9. 怎么本地验证

本仓库不维护测试套件（见 [ADR-0005](../docs/adr/0005-no-test-suite.md)），验证靠下面几条命令。

```sh
bash lib/target.sh check <target>
```

查一个 target 是否自洽：目录存在、`target.conf` 四个键齐全、三份配置文件齐全、
配置文件里没有偷偷声明设备（`CONFIG_TARGET_DEVICE_` 只允许出现在 `devices.txt` 派生出来的行里）。
声明不成立时退出 1 并指出文件与行号；设备清单为空或设备名对不上源码库符号清单时只发 `::warning::`。

```sh
bash lib/target.sh check <target> <符号清单>
```

再额外核对设备名是否真的存在于源码库。符号清单可以是源码库里 `profiles/*.mk` 抽出来的符号列表。
拿不到源码库源码时省略第二个参数即可——自洽性检查不需要网络。

```sh
bash lib/target.sh render <target>
```

打印这个 target 会写进 `.config` 的完整片段，顺序是：**设备行 → `chip.config` → `packages.config` → `general.config`**。
检查时看三件事：

1. 开头两行是每台设备一对的 `CONFIG_TARGET_DEVICE_*` / `CONFIG_TARGET_DEVICE_PACKAGES_*=""`，
   设备数量与 `devices.txt` 一致。
2. MTK target 看 `CONFIG_MTK_FIRST_IF_*`、`CONFIG_WARP_CHIPSET`、`CONFIG_WARP_VERSION` 三个符号
   存在且取值正确；非 MTK target 反过来看——这三个符号**不应当**出现，出现了说明复制时没删干净。
3. 每一段的内容与对应的 `*.config` 逐行一致。`render` **不做**去重、排序、规范化——它原样拼接，
   只在一个文件末尾缺换行时补一个换行（避免两份配置的末行与首行粘成一行）。
   所以"输出里少了某行"就是"文件里少了某行"，不会是被 `render` 吃掉的。

`render` 在声明不成立时**不输出任何内容**并返回非 0——失败时不会给出半份配置。
