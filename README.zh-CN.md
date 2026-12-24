<div align="center">

# keel

**1 个根目录 `keel.yml` + 内置 Presets + 5 个极简命令 — 代码审查层：PR 能不能合由它把关。**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[English](README.md) · 简体中文

</div>

keel 是 **代码审查层**：只负责判断一个 PR 能不能合并，100% 基于 `keel` CLI + Git + GitHub 原生能力（PR / Actions / Ruleset / Releases）：CI 门禁、PR 规范、架构边界、约束规则和历史债基线。发通知、关心线上服务状况不是 keel 的事，交给 [keel-stack](#keel-与-keel-stack-双仓职责边界)。

## 1 个主配置文件（`keel.yml`）

```yaml
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, strict-pr]

github:
  repo: acme/service
  branch: main
  require_issue: false
  aggregate_gate: true
  skip_draft: true

actions:
  api-contract:
    run: npm run test:contract
    dir: web
    paths: ["api/**", "web/**"]
    timeout: 15

architecture:
  modules:
    - path: internal/billing
      owner: "@billing-team"
      summary: "Invoices and ledger"
  forbid:
    - id: no-api-direct-db
      from: "internal/api/**/*.go"
      import: ["internal/db/**", "database/sql"]
      reason: "API handlers must call domain services"

rules:
  api-client-sync:
    type: co-change
    when: ["api/openapi.yaml"]
    require: ["web/src/api/**"]
    reason: "Regenerate frontend client in the same PR"
```

配套生成的 `.keel/schema.json` 让 VS Code / Cursor / JetBrains 编辑 `keel.yml` 时自带字段补全与红线报错。

## 5 个极简核心命令

```bash
# 1. 初始化（自动探测语言，或一行指定预设包）
keel init --preset go-backend,strict-pr

# 2. 改完 keel.yml 后同步生成所有 GitHub Actions、模块 AGENTS.md 与 Ruleset
keel sync --github --dry-run      # 确认后去掉 --dry-run 写入 GitHub 分支保护

# 3. 统一检查（schema 校验 + 架构边界 + 4 类约束规则 + 统一棘轮基线）
keel check                        # --baseline 记录老债，--prune 只减不增收紧基线

# 4. 一眼看版本、预设、规则与自定义 Action 数、剩余历史债、以及 keel.yml 同步漂移
keel status

# 5. 三方合并升级（保留 keel.yml、.keel/baselines.txt 与所有项目自有文件）
keel update
```

## 内置 Presets（90% 项目零手写规则）

| 预设 | 内置能力 |
| --- | --- |
| `go-backend` | Go 检查 + 后端规范 + SQL 拼接/历史 migration 禁改 + 禁生产 `fmt.Print*` + 禁测试 `time.Sleep` |
| `node-web` | Node/TS 检查 + 禁生产 `console.log` + 禁测试 `setTimeout` 轮询 |
| `python-service` | Python 检查 + 后端规范 + SQL 拼接/历史 migration 禁改 + 禁生产 `print(` + 禁测试 `time.sleep` |
| `docker-service` | 多阶段 Dockerfile 静态检查：末阶段必须声明 `HEALTHCHECK`（非 `NONE`）与非 root `USER` |
| `observability` | 拦截高基数 Metrics 标签（`user_id`/`tenant_id`/`request_id`/`trace_id`/`session_id`/`email`/`raw_url`）+ 强制结构化日志 |
| `strict-pr` | 开启 `issue-templates`、`pr-contract` 与 `github.require_issue: true` |

在 `keel.yml` 里可随时关闭单条预设规则：`rules: { logging-contract-go: { enabled: false } }`。

## 特点

- **单门禁 CI + 可扩展 Actions**：默认 `verify` 聚合门禁（GitHub Ruleset 只需锁 1 个 check）、Draft PR 跳过、`ci-guards` 超时守卫、GitHub Ruleset 同步；在 `keel.yml` 的 `actions:` 下写几行即可把任意命令或可复用 workflow 接入 `verify`。
- **可执行架构边界 + 4 类约束引擎**：跨 Go / TS / JS / Python 静态 import 越界拦截，以及 `pattern`、`path-immutable`、`co-change`（PR 联动变更）、`root-guard`（根目录防污染白名单），统一使用单一 `.keel/baselines.txt` 单调基线。
- **简单的发版**：可选的 `release` 组件计算下一个单调递增的语义化版本号，打 tag 并发布 GitHub Release；部署由你从发布事件触发。
- **兼容命令**：保留 v2 原有 `doctor` / `hooks` / `github` / `config` / `enable` / `disable` / `set` / `lint-commit` 兼容命令，以及老版本 `keel update` 三方合并升级路径。生成的模板文件均为英文。

## `keel` 与 `keel-stack` 双仓职责边界

- **keel** 管代码审查：一个改动能不能合并。它不发任何通知，也不关心线上服务。
- **keel-stack** 管合并之后的事：线上服务健康、告警与通知。主分支 CI 失败等 GitHub 事件，由 keel-stack 接收 GitHub webhook（`workflow_run` 事件）后分级发出。说明见 [keel-stack](https://github.com/brizenchi/keel-stack)（私有仓库）。

从 keel 2.x 升级：见 [CHANGELOG.md](CHANGELOG.md) 里 3.0.0 的迁移说明。

## 安装

需要 `git` 和 [uv](https://docs.astral.sh/uv/)（或 pipx）。

```bash
curl -fsSL https://raw.githubusercontent.com/brizenchi/keel/main/install.sh | sh
```

这会把 `keel` 放到 `~/.local/bin/keel`。每个项目里也会有一份 `.keel/bin/keel`，团队成员不装全局命令也能直接用。

## 文档

- [命令参考](docs/cli.md)
- [配置与预设（`keel.yml`）](docs/configuration.md)
- [组件说明](docs/components.md)
- [可复用 workflow](docs/workflows.md)
- [迁移指南（2.x → 3.x、dev-standards 1.x → 2.x）](docs/migration.md)

## 版本

发布以 `vX.Y.Z` 标签标记，遵循语义化版本。生成的 workflow 引用 `@v3`（跟随最新 3.x 版本的分支；`v2` 分支停在最后一个 2.x 版本，供未升级的项目使用），变更记录见 [CHANGELOG.md](CHANGELOG.md)。

## 参与贡献

欢迎提 issue 和 PR，见 [CONTRIBUTING.md](CONTRIBUTING.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © brizenchi
