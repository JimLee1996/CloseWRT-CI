# ADR-0008：固件不签名，包索引签名开启

## 状态

已接受

## 背景

`wuziwei/ponwrt-AN7581`（延续 `JimLee1996/ponwrt` 的默认值）开着四个签名开关：

```
CONFIG_SIGNED_PACKAGES=y
CONFIG_SIGNATURE_CHECK=y
CONFIG_SIGN_EACH_PACKAGE=y
CONFIG_SIGN_FIRMWARE=y
```

这套默认放到本仓库的 CI 产物形态里，四个开关的实际效果并不相同。

**固件签名根本不会发生。** `include/image-commands.mk` 的签名命令以
`[ ! -s "$(BUILD_KEY)" … ] ||` 开头，`key-build` 不存在时整段跳过。而 `key-build` 只在
`package/base-files/Makefile` 的**非 APK 分支**（`ifneq ($(CONFIG_USE_APK),)` 的 `else`）
里由 `usign -G` 生成；`USE_APK=y` 时那条分支不执行，全仓再没有别处生成它。
所以 `SIGN_FIRMWARE=y` 在 ponwrt 的默认组合下是死代码，镜像里既没有 `.sig` 也没有 `.ucert`。

**即使固件签名存在也验不了。** `package/base-files/files/lib/upgrade/fwtool.sh` 的
`fwtool_check_signature` 用 `ucert -V … -P /etc/opkg/keys` 校验，而 APK 路径只填充
`/etc/apk/keys/`；`ucert` 也不在默认包集里。an7581 的 `platform.sh` 只设
`REQUIRE_IMAGE_METADATA=1`，`REQUIRE_IMAGE_SIGNATURE` 全仓没有设置，所以"验不过"还会被静默放过。

**包签名分成两层，消费者的位置不同。** `package/Makefile` 用
`openssl ecparam -name prime256v1` 生成 `private-key.pem` / `public-key.pem`，
`SIGNED_PACKAGES` 控制 `apk mkndx --sign`（包索引签名），`SIGN_EACH_PACKAGE` 控制
`package-pack.mk` 里的 `--sign`（每个 `.apk` 签名）。密钥每次构建都换，`base-files` 把公钥装进
`/etc/apk/keys/`。索引签名有真实消费者：per-device rootfs 的 `apk_target` 在
`target-dir-%` 阶段从 `packages.adb` 给每台设备增删 `=m` 包，每次构建都要跑；apk 3.x
读到未签名索引会把整个仓库判为不可用。每包签名则没有可验证的消费者：索引可信后，
包内容由索引里的哈希校验，产物里没有谁会去验每个 `.apk` 自带的签名块。

本仓库不发布包仓库，`WRT-CORE` 在打包前就删掉了 `bin/targets/` 下的 `packages` 索引，
Release 里只有固件。这影响的是"发行方身份"，不是"索引在构建内部有没有消费者"——
原版本把这两件事混为一谈，见下一节。

## 修订

**原决定错在哪。** 本 ADR 最初把"不发布包仓库"直接等同于"包签名在产物里没有消费者"，
漏掉了 per-device rootfs 的 `apk_target`：它每次构建都要从 `packages.adb` 给每台设备
安装 `=m` 包，正是索引签名的消费者。关掉 `SIGNED_PACKAGES` 不是去掉一个没人用的装饰，
而是拆掉了 apk 3.x 判定"仓库可用"的开关。

**什么时候发现的。** 构建 [48434337892](https://github.com/JimLee1996/CloseWRT-CI/actions/runs/48434337892)
在 per-device rootfs 阶段报 13 个 `=m` 包 `no such package`（`kmod-mt7915e`、
`kmod-mt7916-firmware`、`wpad-openssl`、`fitblk`、`kmod-usb-storage` 等）。这些包都编出来了，
也都在索引里；坏的不是包，而是未签名索引让 apk 3.x 把整个仓库判为不可用。

**当时的 workaround。** 在 `targets/an7581/hooks.sh` 的 `post_config()` 里加
`apk-target-allow-untrusted` FIX，用 `sed` 给 `include/image.mk` 的 `apk_target` 补
`--allow-untrusted`。这个组合在 48472730200 上验证过能出固件。

**为什么现在改成开索引签名。** 用 apk 3.0.11（与 CI 上的 host apk 同版本）做过对照实验：

- 未签名索引 + 未签名包 → 整仓不可用，索引里的包全报 `no such package`。
- 已签名索引 + 未签名包，公钥在 keys 目录 → 免 `--allow-untrusted` 正常安装。
- 已签名索引 + 已签名包 → 正常安装。

所以真正必须开的是 `CONFIG_SIGNED_PACKAGES`，每包签名可以关。而 `sed` 补丁锚定的是
上游一行具体文本：上游改这行（加参数、换行、重构）之后，FIX 只会报"无变化"，构建在
几十分钟后再次失败，失败点离补丁很远。改回上游支持的路径后，per-device rootfs 走的是
上游默认路径，FIX 汇总里也少一项。

## 决定

**在 `targets/an7581/build.config` 里打开包索引签名，关掉每包签名与固件签名，
保留 `CONFIG_USE_APK=y`。**

```
CONFIG_SIGNED_PACKAGES=y
CONFIG_SIGNATURE_CHECK=n
CONFIG_SIGN_EACH_PACKAGE=n
CONFIG_SIGN_FIRMWARE=n
CONFIG_USE_APK=y
```

设备匹配与元数据校验（`REQUIRE_IMAGE_METADATA=1`）保持不变。

## 理由

- **索引签名是 apk 3.x"仓库可用"的开关，不是发行方身份。** apk 3.x 读到未签名
  `packages.adb` 会把整个 ADB 判为不可用（`src/adb.c` 里 `ADB_BLOCK_DATA` 未受信任时
  直接返回 `APKE_SIGNATURE_UNTRUSTED`），索引里的包全部"不存在"。per-device rootfs 的
  `apk_target` 每次构建都要用这份索引装 `=m` 包，所以这一层必须可信。
- **密钥每次构建现场生成，只证明"同一次构建"，不构成发行方身份。** 但它的消费者是
  构建内部的 per-device rootfs，不需要发行方身份也成立；本仓库不发布包仓库这件事
  并不取消这个消费者。
- **每包签名没有可验证的消费者，所以关掉。** 索引可信后，包内容由索引里的哈希校验，
  每个 `.apk` 多出来的签名块没有谁去验。
- **固件签名仍然是死代码，所以关掉。** `key-build` 在 APK 路径下不存在，设备侧
  `fwtool` 只查 `/etc/opkg/keys`，`ucert` 也不在默认包集里。关掉它只是让配置不再声称
  一件没发生的事，不改变产物文件集合。
- **`SIGNATURE_CHECK` 在 APK 路径上不参与任何判断。** 它只被 `opkg` 与 imagebuilder
  读取；显式写 `n` 是为了不让 `make defconfig` 渲染出一个"看起来在验签、实际没人读"的 `y`。
- **不给上游提 PR、不改源码库。** 上游 `apk_target` 缺这个开关，只在 `SIGNED_PACKAGES=n`
  时才暴露，而那是本仓库原来的偏离；改回上游默认配置即可，不需要给上游打补丁。

## 后果

- **`usign` 与 `openwrt-keyring` 回到默认包集。** `package/base-files/Makefile` 把它们
  挂在 `+SIGNED_PACKAGES:` 条件依赖上，打开 `SIGNED_PACKAGES` 后这两个条件依赖成立。
  manifest 里多出这两个包是预期结果，不是莫名其妙多装。
- **信任根发生变化，而不只是体积变化。** `openwrt-keyring` 会把 immortalwrt 快照公钥
  装进 `/etc/apk/keys/`，设备从此信任这份公钥签的索引与包。若日后认为不该信任
  immortalwrt 快照密钥，正确的做法是换掉 keyring，而不是重新关掉索引签名。
- **per-device rootfs 不再需要任何补丁。** `hooks.sh` 的 `post_config()` 里不再有
  `apk-target-allow-untrusted`，`apk_target` 走上游默认路径，FIX 汇总里也少一项。
- **产物里仍然没有 `.sig` / `.ucert`。** `SIGN_FIRMWARE=n`，且 `key-build` 在 APK 路径下
  不存在；打开索引签名不会改变这一点。
- **一次性 APK 密钥对仍然会生成，公钥仍装进 `/etc/apk/keys/`。** 这两步在 `USE_APK=y`
  时无条件执行（`package/Makefile` 的 `BUILD_KEY_APK_SEC` 目标、`base-files` 的
  `install-key`），索引签名用的正是这把密钥；关掉的只是每包签名块与固件签名。
- **`REQUIRE_IMAGE_METADATA=1` 仍然生效。** 设备匹配、镜像元数据校验不受影响。
- **回退信号。** 若签名索引在 CI 上仍被拒（例如 `--keys-dir` 指向的目录里没有公钥），
  回退是把 `SIGNED_PACKAGES` 改回 `n` 并恢复 `apk-target-allow-untrusted` FIX。
  那条 FIX 在 `2648032` 里，`git show 2648032 -- targets/an7581/scripts/post-config.sh`
  可取回原文；这个组合已经在 48472730200 上验证过能出固件。

## 何时重新考虑

- **仓库决定建立发行方身份**（仓库级长期密钥 + 设备预置公钥，或改用 APK 的信任链）。
  那时固件签名与每包签名才有可验证的发行方含义，应重新评估这两个开关，并同步更新本 ADR。
  索引签名与这件事无关：它服务的是构建内部的 per-device rootfs，不依赖发行方身份。
- **上游把 `key-build` 的生成挪到 APK 分支**，使 `SIGN_FIRMWARE=y` 不再是死代码。
  届时应先确认设备侧真的会验，再决定是否打开。

## 相关

- [ADR-0003](0003-repeat-is-deliberate.md)：`build.config` 按 target 独立存放，本决定只作用于 `an7581`。
- [ADR-0005](0005-no-test-suite.md)：验证靠 `bash lib/target.sh check an7581`，以及 `CWRT-ALL`
  勾 `TEST` 后核对 `Config-*.txt` 里 `CONFIG_SIGN_*` 的取值。
