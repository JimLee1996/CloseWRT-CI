# ADR-0003：重复是刻意的

## 状态

已接受

## 背景

`targets/mt7981/scripts/pre-config.sh` 与 `targets/mt7986/scripts/pre-config.sh` **逐字节相同**，
`post-config.sh` 同理；两份 `general.config` 也完全相同，`packages.config` 目前只有少量差异。

两个 target 指向同一个源码库（`chasey-dev/immortalwrt-mt798x-rebase`，分支 `25.12`），
配置的绝大部分因此必然相同。任何一次"抽公共层"的冲动都从这里开始：既然一样，为什么不共用？

旧结构正是这么做的——`Config/GENERAL.txt` 被无条件追加到所有配置，`Scripts/*.sh` 是所有源码线共用的
一份。它的第一个后果已经出现了：`CONFIG_TARGET_ROOTFS_INITRAMFS=n` 与 airoha 源码线需要的
`-recovery.itb` 产物直接冲突，而**没有任何办法让某一条源码线单独改这一行**——因为那一行不在任何
target 的手里。

## 决定

**不抽公共 `lib/` 或公共配置。** 每个 target 独立存放自己的全部脚本与配置，即使当前内容逐字节相同。

用户原话：

> 即使不同构建目标中有相同的部分，我建议也是独立存放以避免耦合。

## 理由

耦合的代价不在"今天要不要多写几行"，在**改动时机**上。

一旦两个 target 共用一份脚本或配置，改动就不再是"改一个 target 的需求"，而是"改所有 target 的构建"：

- 改一处 → 两个 target 的产物都变了 → 两个 target 都要验证。
- 而验证一个 target 的成本是**一次完整编译**（含克隆源码、装 feeds、编工具链，小时级）。
- 于是每一次本该局部的改动，都变成一次全量回归。改得越频繁，这个成本越不可接受。

独立存放把"改一个 target"的成本固定在**一次编译**，并且让"这条源码线需要偏离"变成一件不需要设计的
事情——直接改它自己的文件即可，不必先想"怎么在不影响另一条线的前提下共享"。

重复的成本是"改一处要记得改两处"。这是一个**可被工具兜住**的成本（见下），而耦合的成本不能。

## 后果

- 改一处要记得改两处。缓解手段是 `tests/scripts/scripts.test.sh` 断言两个 target 的
  `pre-config.sh` / `post-config.sh` 逐字节相同。

  **这条断言的作用是让"只改了一边"立刻失败，而不是禁止差异。** 它把"忘记同步"从一个
  需要在 code review 里靠人眼发现的问题，变成一个在 `bash tests/run.sh` 里直接变红的问题。

- 若将来某个 target 确实需要不同的行为，**删掉该断言**并在本 ADR 里记录偏离（哪个 target、
  为什么、偏离了什么）。这不是违反本 ADR，而是本 ADR 预期内的演进路径——断言是同步的护栏，
  不是一致性的教条。

- `general.config` 的重复没有被断言覆盖（它的差异是合法的，例如 airoha 需要
  `CONFIG_TARGET_ROOTFS_INITRAMFS=y`）。它的同步靠"两份都改"的人工纪律，以及 `render` 之后
  逐行核对。

- 新增 target 时从复制现有目录开始（见 `targets/README.md` 第 4 节），复制本身就是本 ADR 的
  落地方式：重复是默认动作，不需要额外决策。

## 相关

- [ADR-0001](0001-target-as-build-unit.md)：target 是构建单位。
- [ADR-0002](0002-one-target-per-chip.md)：一款芯片一个 target。
