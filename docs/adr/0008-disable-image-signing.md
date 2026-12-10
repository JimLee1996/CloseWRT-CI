# ADR-0008：关掉固件与软件包签名

## 状态

已接受

## 背景

`JimLee1996/ponwrt` 的默认配置开着四个签名开关：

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

**即使签名存在也验不了。** `package/base-files/files/lib/upgrade/fwtool.sh` 的
`fwtool_check_signature` 用 `ucert -V … -P /etc/opkg/keys` 校验，而 APK 路径只填充
`/etc/apk/keys/`；`ucert` 也不在默认包集里。an7581 的 `platform.sh` 只设
`REQUIRE_IMAGE_METADATA=1`，`REQUIRE_IMAGE_SIGNATURE` 全仓没有设置，所以"验不过"还会被静默放过。

**包签名是活的，但只是"同一次构建"的自洽标记。** `package/Makefile` 用
`openssl ecparam -name prime256v1` 生成 `private-key.pem` / `public-key.pem`，
`SIGNED_PACKAGES` 控制 `apk mkndx --sign`（包索引签名），`SIGN_EACH_PACKAGE` 控制
`package-pack.mk` 里的 `--sign`（每个 `.apk` 签名）。密钥每次构建都换，`base-files` 把公钥装进
`/etc/apk/keys/`，于是"同一台构建机产出的包"可以在同一份固件上免 `--allow-untrusted` 安装。
它证明不了**发行方身份**，而且本仓库根本不发布包仓库——`WRT-CORE` 在打包前就删掉了
`bin/targets/` 下的 `packages` 索引，Release 里只有固件。于是这套签名的唯一消费者
（同一次构建的包仓库）在产物里并不存在。

## 决定

**在 `targets/an7581/general.config` 里显式关闭四个签名开关，保留 `CONFIG_USE_APK=y`。**

```
CONFIG_SIGNED_PACKAGES=n
CONFIG_SIGNATURE_CHECK=n
CONFIG_SIGN_EACH_PACKAGE=n
CONFIG_SIGN_FIRMWARE=n
CONFIG_USE_APK=y
```

设备匹配与元数据校验（`REQUIRE_IMAGE_METADATA=1`）保持不变。

## 理由

关掉签名**不损失任何当前有效的安全属性**：

- 固件签名本来就是一段不执行的代码，关掉它只是让配置不再声称一件没发生的事。
- 包签名用的密钥每次构建都换，验签只能证明"这份包和这份固件出自同一次构建"。
  本仓库不发布包仓库，产物里也没有包索引可签——`WRT-CORE` 打包时删掉了 `packages` 索引，
  Release 只挂固件。所以这层签名在产物里没有消费者。
- 没有包索引，`SIGN_EACH_PACKAGE` 只是让每个 `.apk` 多一个没人会去验的签名块；
  `SIGNATURE_CHECK` 只被 `opkg` 与 `imagebuilder` 读取，APK 路径上完全不参与，
  在 `USE_APK=y` 时是一行惰性配置。

反过来，留着它的成本是把"已签名"这个误导性状态写进配置与产物说明，
而它既不能证明发行方，也没有配套的包仓库去使用。这是"看起来像安全、实际不是"的决定，
不写下来一定会被改回去。

## 后果

- **`usign` 与 `openwrt-keyring` 从默认包集里消失。** `package/base-files/Makefile` 把它们
  挂在 `+SIGNED_PACKAGES:` 条件依赖上，关掉 `SIGNED_PACKAGES` 后这两个条件依赖不再成立。
  APK 路径不需要它们（校验链是 `/etc/apk/keys/`），所以镜像里少了 `usign` 是预期结果，
  不是漏包。
- **一次性 APK 密钥对仍然会生成，`/etc/apk/keys/` 里的公钥也仍然会安装。** 这两步在
  `USE_APK=y` 时无条件执行（`package/Makefile` 的 `BUILD_KEY_APK_SEC` 目标、
  `base-files` 的 `install-key`），不受 `SIGNED_PACKAGES` 影响。关掉签名只是不再用它
  `--sign`，密钥本身还在。本 ADR 不改这一点：去掉它需要动 `USE_APK` 路径，风险大于收益。
- **产物里本来就没有 `.sig` / `.ucert`**（`key-build` 在 APK 路径下不存在），关掉
  `SIGN_FIRMWARE` 只是让配置与实际一致，不改变产物文件集合。
- **关掉 `SIGNED_PACKAGES` 会让 per-device rootfs 装不上 `=m` 包，必须同时补
  `--allow-untrusted`。** `merge-index` 产出的是未签名的 `packages.adb`；apk 3.x 读到
  未签名索引时只打印 `WARNING: ... UNTRUSTED signature`，随后把整个仓库判为不可用，
  索引里的包全部报 `no such package`。`package/Makefile` 的 `apk_install_rootfs` 已经按
  `CONFIG_SIGNED_PACKAGES` 补了这个开关，但 `include/image.mk` 的 `apk_target`
  （`target-dir-%` 用它给每台设备增删 `DEVICE_PACKAGES`）漏了同一个开关：
  rootfs 缓存里已有的 `=y` 包不受影响，只有必须从索引安装的 `=m` 包
  （kmod、wpad、fitblk 等）会失败。`targets/an7581/scripts/post-config.sh` 用一条
  `apk-target-allow-untrusted` FIX 补上，写法与 `package/Makefile` 一致，重新打开签名时
  该参数自动消失。这是“关签名”这个决定的直接后果，不是独立的上游缺陷。
- **`REQUIRE_IMAGE_METADATA=1` 仍然生效。** 设备匹配、镜像元数据校验不受影响；
  本 ADR 只去掉不可验证的签名，不碰元数据校验。
- **换回签名需要同时补三样东西**：生成并保管一把长期密钥、让 `key-build` 在 APK 路径下也有来源、
  在设备侧提供能验它的信任根。只把 `SIGN_*=y` 改回去，得到的仍是现在这套不可验证的状态。

## 何时重新考虑

- **仓库决定建立发行方身份**（仓库级长期密钥 + 设备预置公钥，或改用 APK 的信任链）。
  那时签名才有可验证的含义，应重新评估这四个开关，并同步更新本 ADR。
- **上游把 `key-build` 的生成挪到 APK 分支**，使 `SIGN_FIRMWARE=y` 不再是死代码。
  届时应先确认设备侧真的会验，再决定是否打开。

## 相关

- [ADR-0003](0003-repeat-is-deliberate.md)：`general.config` 按 target 独立存放，本决定只作用于 `an7581`。
- [ADR-0005](0005-no-test-suite.md)：验证靠 `CWRT-ALL` 勾 `TEST` 核对 `.config` 里的 `CONFIG_SIGN_*`。
