# AGENTS.md

## Context map

先按任务查表，只读需要的文件；不要为了“了解仓库”通读 `targets/`。

| 要做的事 | 只读 |
|---|---|
| 加 / 删设备、换源码库或分支 | `targets/<name>/target.conf`、`devices.txt` |
| 加驱动、内核模块、WiFi 选项 | `targets/<name>/hardware.config` |
| 加必装用户态包、LuCI、中文界面 | `targets/<name>/packages.config` |
| 加 DIY 插件 | `targets/<name>/diy.config` |
| 改签名、initramfs、cgroup、FORTIFY | `targets/<name>/build.config` |
| 改源码改写、打补丁、换包源码 | `targets/<name>/hooks.sh` |
| 改声明读取或配置拼接 | `lib/target.sh` |
| 改 hooks 的调用顺序、private 扩展点 | `lib/hooks.sh` |
| 改包替换 / 版本更新机制 | `lib/packages.sh` |
| 改修补的判定与汇总 | `lib/fix.sh` |
| 改流水线 | `.github/workflows/WRT-CORE.yml`、`CWRT-ALL.yml` |
| 问为什么 | `docs/adr/`（先看 `0010-role-based-target-config.md`） |

## Comment contract

1. 只写代码或配置看不出来的东西：为什么必须这样、错了会静默坏在哪。
2. 不写：这个文件是什么、参数含义、历史沿革、操作步骤。
3. 一个事实只讲一次，别处用链接。
4. 超过两行的理由搬进 ADR，代码里留一行指针。

`# CONFIG_X is not set` 是 kconfig 指令，不是注释；不要按 `#` 前缀批量删除。`#CONFIG_X=...`
（无空格）是普通注释，维持现状，不提升为生效配置。

## Testing

**本仓库没有测试套件，也不要添加。** 新增功能时不写测试代码、不建测试目录、不在流程里加跑测试这一步。

改动后的验证只有两条，都在真实路径上：

```sh
bash lib/target.sh check <target>
```

以及手动跑一次 `CWRT-ALL` workflow（勾上 `TEST`，只输出配置不编固件）看日志。改了 `lib/hooks.sh`
或某个 target 的 `hooks.sh` 时，还要在真实源码树里手工跑 `bash lib/hooks.sh pre|post <target>`。
理由与重新引入测试的条件见 `docs/adr/0005-no-test-suite.md`。

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage roles, using the default label strings. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
