# ADR-0010：按角色拆分配置，机制下沉到 `lib/`

## 状态

已接受

## 背景

一个 target 目录原先只有三份配置文件（`chip.config` / `packages.config` / `general.config`）
和两份长脚本（`pre-config.sh` / `post-config.sh`），角色是混的：

- 改一个 DIY 插件要穿过 WiFi 驱动段，加一个内核模块要确认自己没碰构建策略，改签名要翻到
  `general.config` 的末尾。没有一个文件能单独回答“哪些决定版型、哪些是驱动、哪些是 DIY 插件”。
- 四个 target 的两份脚本里，`UPDATE_PACKAGE` / `UPDATE_VERSION` / 路径推导 / `FIX_SUMMARY` /
  private 扩展点逐字节相同，合计约 1373 行，其中约 560 行是注释。修一个公共函数的 bug 要改四遍。
- 注释大量复述代码本身：文件头写“本文件在哪些目录各存一份”、函数体写“查找匹配的目录”、
  配置首行写“抄自 `Config/GENERAL.txt`”（该目录早已删除）。真正会静默出错的约束反而被淹没。

结果是：人找信息要跨文件拼，agent 每次开发都要载入远超所需的上下文。

## 决定

**一个 target 目录改为一组各自只回答一个问题的角色文件。**

| 文件 | 只回答 | 必填 |
|---|---|---|
| `target.conf` | 从哪条源码线、哪个平台 / 子平台来 | 是 |
| `devices.txt` | 启用哪些设备 | 是 |
| `chip.config` | 哪些开关决定版型 / 芯片 | 否 |
| `hardware.config` | 依赖哪些驱动与内核能力 | 是 |
| `packages.config` | 装完就能用的基础用户态 | 是 |
| `diy.config` | 哪些是个人插件 | 否 |
| `build.config` | 构建策略（签名、initramfs、cgroup、FORTIFY） | 是 |
| `hooks.sh` | 这个 target 要改写 / 修补什么 | 否 |

**`render` 的顺序固定为**：`CONFIG_TARGET_<platform>=y` → `CONFIG_TARGET_<platform>_<subtarget>=y`
→ 每台设备两行 → `chip.config` → `hardware.config` → `packages.config` → `diy.config` →
`build.config`。它只拼接、不去重、不排序、不解析；可选文件缺失时跳过，失败时不输出半份配置。
平台与子平台两行由 `target.conf` 派生，不再手写。

**hooks 的 policy 留在 target，mechanism 进 `lib/`。** `lib/packages.sh` 提供
`UPDATE_PACKAGE` / `UPDATE_VERSION`；`lib/hooks.sh` 负责推导仓库根、加载机制、source
`targets/<name>/hooks.sh`、调用 `pre_config()` / `post_config()`、处理 private 扩展点、
最后打印一次 `FIX_SUMMARY`。`hooks.sh` 只定义这两个函数，不需要可执行位，缺失时打印“跳过”并返回 0。

**注释契约**（写入 `AGENTS.md`）：

1. 只写代码或配置看不出来的东西：为什么必须这样、错了会静默坏在哪。
2. 不写：这个文件是什么、参数含义、历史沿革、操作步骤。
3. 一个事实只讲一次，别处用链接。
4. 超过两行的理由搬进 ADR，代码里留一行指针。

## 理由

**按角色拆，不按来源拆。** 来源（芯片厂商、上游目录）会随源码线变化，而“这是驱动”“这是 DIY 插件”
是维护者每次改动时真正要回答的问题。按角色拆后，加一个 `kmod-*` 不需要读包策略，改签名不需要读
WiFi 选项。

**`chip.config` 与 `diy.config` 可选。** 非 MTK target 没有芯片专属开关，留一份空文件会让
“没有芯片开关”和“忘了写”看起来一样。删除文件是一个明确的声明，`check` 不报错。

**机制下沉不等于共享配置。** 判据仍是 ADR-0003 的那条：这段代码是否会因某个 target 的需求而分支？
`UPDATE_PACKAGE` 的接口对每个 target 相同，不存在“为 airoha 加一个 if”的将来，所以它可以进
`lib/`；而“这个 target 要替换哪个包”是 policy，必须留在 `hooks.sh`。

**`render` 不解析、不去重。** 一旦它开始理解配置内容，就会长出排序、覆盖、条件包含，最终变成
模板引擎。保持纯拼接，才能让“输出里少了某行”等价于“文件里少了某行”。

## 后果

- 四个 target 的最终 `.config` 符号集合与取值必须与重构前一致。验证按符号而不是字节：拆分会改变
  行序，这是预期结果。
- 旧的两份 target 脚本文件名不再存在；workflow 调用 `bash lib/hooks.sh pre|post <target>`。
- 改一个公共机制只需改 `lib/` 一处；改一个 target 的偏离只需改它自己的 `hooks.sh`，不再需要
  `diff` 两份逐字节相同的脚本。
- `check` 的必填/可选分层：缺 `hardware.config` / `packages.config` / `build.config` 阻塞；
  缺 `chip.config` / `diy.config` / `hooks.sh` 合法。
- 注释变少后，`lib/target.sh` 的“补末尾换行”、`lib/fix.sh` 的“守卫缺失不能退化成
  `absent == absent`”、`chip.config` 的 `MTK_CHIP` / `FIRST_IF` 并存、`WARP_*` 写死、
  `LUCI_LANG_zh_Hans` 硬依赖这几条约束必须保留，且各只写一次。

## 相关

- [ADR-0002](0002-one-target-per-chip.md)：配置互斥，或角色与包集无法正向表达时，拆 target。
- [ADR-0012](0012-tyfca1-is-a-target.md)：TYFCA1 因角色与包集差异拆为独立 target。
- [ADR-0003](0003-repeat-is-deliberate.md)：policy / mechanism 边界。
- [ADR-0004](0004-warp-must-be-explicit.md)：`WARP_*` 必须写死。
- [ADR-0005](0005-no-test-suite.md)：验证入口只有 `check` 与 `CWRT-ALL` 的 `TEST`。
