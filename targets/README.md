# targets/

一个目录 = 一个**构建目标（target）**。目录里的每个文件只回答一个问题；改什么，就读哪个文件。
术语以 [`GLOSSARY.md`](../GLOSSARY.md) 为准：**target** 是构建单位，**平台** / **子平台**是源码库的内部属性。
拆分判据不是只看芯片：当角色与包集无法在同一份配置里正向表达时，也拆成独立 target
（见 [ADR-0002](../docs/adr/0002-one-target-per-chip.md) 与 [ADR-0012](../docs/adr/0012-tyfca1-is-a-target.md)）。

## 角色文件

| 文件 | 只回答 | 缺失时 |
|---|---|---|
| `target.conf` | 从哪条源码线、哪个平台 / 子平台来 | 阻塞 |
| `devices.txt` | 启用哪些设备 | 阻塞（空清单也要留文件） |
| `chip.config` | 哪些开关决定版型 / 芯片 | 合法，表示没有芯片专属开关 |
| `hardware.config` | 依赖哪些驱动与内核能力 | 阻塞 |
| `packages.config` | 装完就能用的基础用户态 | 阻塞 |
| `diy.config` | 哪些是个人插件 | 合法，表示没有 DIY 插件 |
| `build.config` | 构建策略（签名、initramfs、FORTIFY 等） | 阻塞 |
| `hooks.sh` | 这个 target 要改写 / 修补什么 | 合法，打印“跳过” |

`target.conf` 是 shell 赋值格式，四个键全部必填：

```sh
TARGET_SOURCE="owner/repository"
TARGET_BRANCH="branch"
TARGET_PLATFORM="mediatek"
TARGET_SUBTARGET="filogic"
```

`devices.txt` 每行一个**裸设备名**（去掉 `DEVICE_` 前缀），空行与 `#` 注释被忽略。
`CONFIG_TARGET_DEVICE_*` 与 `CONFIG_TARGET_DEVICE_PACKAGES_*=""` 由 `render` 生成，不要手写。

`hooks.sh` 由 `lib/hooks.sh` source，只定义 `pre_config()` / `post_config()`，不需要可执行位。
写法和边界见 [ADR-0010](../docs/adr/0010-role-based-target-config.md)。
私有扩展点 `private.sh` / `private.config` 也放在 target 目录根，分别在 pre / post 阶段
source / 追加，缺失即跳过。

`render` 的输出顺序固定：平台行 → 子平台行 → 设备行 → `chip.config` → `hardware.config` →
`packages.config` → `diy.config` → `build.config`。它只拼接，不去重、不排序、不解析。

## 改哪里

| 要做的事 | 只改 |
|---|---|
| 加 / 删设备 | `devices.txt` |
| 换源码库、分支、子平台 | `target.conf` |
| 换芯片开关、WARP、firmware path | `chip.config` |
| 加驱动、内核模块、WiFi 选项 | `hardware.config` |
| 加必装用户态包、LuCI、中文界面 | `packages.config` |
| 加个人插件、明确不装的包 | `diy.config` |
| 改签名、initramfs、cgroup、FORTIFY | `build.config` |
| 改 feeds、换包源码、改写源码默认值 | `hooks.sh` |

同一个符号不要在两份配置里各写一遍：后写入的那份会覆盖前一份，改错时很难看出是哪一处生效。

## 加一台设备

1. 在源码库 `target/linux/<平台>/<子平台>/profiles/*.mk` 找到 `DEVICE_<vendor>_<model>`，
   去掉 `DEVICE_` 就是设备名，大小写与连字符必须一致。
2. 在对应 `devices.txt` 加一行，并用 `#` 注释记一句它是什么。
3. 验证：

   ```sh
   bash lib/target.sh check <target>
   bash lib/target.sh render <target> | grep TARGET_DEVICE
   ```

停用设备 = 删掉那一行。不需要改 workflow，也不需要动任何配置文件。

## 加一个 target

从复制现有目录开始，不要从空目录开始：

```sh
cp -r targets/mt7981 targets/<新名>
```

然后逐个文件改：

1. `target.conf`：四个键全改。`TARGET_SUBTARGET` 绝不能留空。
2. `devices.txt`：清空重写，复制来的设备名属于上一个 target。
3. `chip.config`：MTK 源码线改 `CONFIG_MTK_FIRST_IF_*`、`CONFIG_MTK_CHIP_*`、`CONFIG_WARP_*`
   与 firmware path；非 MTK 源码线删掉整个文件，而不是留一份空配置。
4. `hardware.config` / `packages.config` / `diy.config` / `build.config`：按新源码库逐符号核对。
   符号不存在时删掉，不要留着赌它“可能有用”。
5. `hooks.sh`：逐条核对每个修补的守卫路径在新源码库里是否还存在。`FIX` 在守卫缺失时只记“跳过”，
   不会报错——**必须自己核对**，否则修补会静默失效。
6. 不需要改 workflow：矩阵名单来自 `lib/target.sh list`，新目录建好就会自动被编到。

## 三个坑

这三条都会**静默失败**：编译零报错、CI 全绿，产物却是错的。

- **`CONFIG_MTK_CHIP_MT7981=y` 不生效，真正生效的是 `CONFIG_MTK_FIRST_IF_MT7981=y`。**
  `CHIP` 是没有 prompt 的裸 `bool`，手写 `=y` 会被 kconfig 忽略；两行都保留，是给读文件的人留路标。
  只留 `CHIP` 会走驱动的默认分支，wifi 配置全错。见 [ADR-0002](../docs/adr/0002-one-target-per-chip.md)。
- **`CONFIG_WARP_VERSION` / `CONFIG_WARP_CHIPSET` 必须写死。**
  它们的 `default` 引用了不存在的子平台，不写就落到 `mt7988`；固件能刷能启动，无线加速是坏的。
  见 [ADR-0004](../docs/adr/0004-warp-must-be-explicit.md)。
- **子平台绝不能省略。** 源码库内部的 kconfig 会静默选中 `SUBTARGETS` 的第一项，编出一台无关的机器。
  `target.conf` 把它列为必填，就是为了在读取声明时失败，而不是等到产物出来才发现。

## feeds

源码库自带的 `feeds.conf.default` **原样使用**。它带着闭源驱动 feeds（`pon_drivers` / `pon_userspace`），
覆盖后这些包会直接从编译里消失，而编译依然成功。真要改 feeds，唯一入口是该 target 的 `hooks.sh`。

## 本地验证

```sh
bash lib/target.sh list                  # 有哪些 target
bash lib/target.sh load <target>         # 四个声明键
bash lib/target.sh render <target>       # 会写进 .config 的完整片段
bash lib/target.sh check <target>        # 声明是否自洽
```

`check` 查目录、`target.conf` 四键、必填角色文件，以及配置文件里有没有偷偷声明设备。
退出码 `0` 通过（可能带 `::warning::`），`1` 声明不成立，`2` 用法错误。它**不检查** `lib/` 与
workflow；那部分靠跑一次 `CWRT-ALL` 并勾上 `TEST`。本仓库不维护测试套件（[ADR-0005](../docs/adr/0005-no-test-suite.md)）。
