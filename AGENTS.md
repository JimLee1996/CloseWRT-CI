# AGENTS.md

## Testing

**本仓库没有测试套件，也不要添加。** 新增功能时不写测试代码、不建测试目录、不在流程里加跑测试这一步。

改动后的验证只有两条，都在真实路径上：

```sh
bash lib/target.sh check <target>
```

以及手动跑一次 `CWRT-ALL` workflow（勾上 `TEST`，只输出配置不编固件）看日志。理由与重新引入测试的
条件见 `docs/adr/0005-no-test-suite.md`。

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage roles, using the default label strings. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
