<div align="center">

# keel

**1 个根目录 `keel.yml` + 内置 Presets + 6 个极简命令 — 纯 GitHub 原生代码可靠与通知可靠治理工具。**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[English](README.md) · 简体中文

</div>

keel 聚焦 **GitHub 层代码可靠与通知可靠**，100% 基于 `keel` CLI + Git + GitHub 原生能力（Issues / PR / Actions / Ruleset / Releases / Secrets）+ 通用 Webhook（飞书 / Slack / HTTP），**零额外第三方 SaaS 平台**。

## 1 个主配置文件（`keel.yml`）

```yaml
# yaml-language-server: $schema=.keel/schema.json
version: 1
presets: [go-backend, feishu-alerts]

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

notify:
  provider: feishu
  on_main_fail: p0_prod
```

配套生成的 `.keel/schema.json` 让 VS Code / Cursor / JetBrains 编辑 `keel.yml` 时自带字段补全与红线报错。

## 6 个极简核心命令

```bash
# 1. 初始化（自动探测语言，或一行指定预设包）
keel init --preset go-backend,feishu-alerts

# 2. 改完 keel.yml 后同步生成所有 GitHub Actions、模块 AGENTS.md 与 Ruleset
keel sync --github --dry-run      # 确认后去掉 --dry-run 写入 GitHub 分支保护

# 3. 统一检查（schema 校验 + 架构边界 + 4 类约束规则 + 统一棘轮基线）
keel check                        # --baseline 记录老债，--prune 只减不增收紧基线
keel check --probes --dry-run     # 本地实测拨测并预览飞书/Slack 告警卡片

# 4. 端到端自测通知通道（指数重试 + 飞书 code==0 严校 + 可选 HMAC 加签 + Fallback）
keel notify-test --route p0_prod --dry-run

# 5. 一眼看版本、预设、规则与自定义 Action 数、剩余历史债、以及 keel.yml 同步漂移
keel status

# 6. 三方合并升级（保留 keel.yml、.keel/baselines.txt 与所有项目自有文件）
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
| `feishu-alerts` | `notify.provider: feishu` + `main` 失败告警 + 5 个标准飞书分群槽位 + `heartbeat` |
| `slack-alerts` | 同上，切换 `notify.provider: slack` |
| `production-service` | 开启 `release`（发版后检查健康接口与 Sentry 新错误 + 失败自动回滚）与 `probes`（定时拨测 / Dead-Man's-Switch） |

在 `keel.yml` 里可随时关闭单条预设规则：`rules: { logging-contract-go: { enabled: false } }`。

## 特点

- **单门禁 CI + 可扩展 Actions**：默认 `verify` 聚合门禁（GitHub Ruleset 只需锁 1 个 check）、Draft PR 跳过、`ci-guards` 超时守卫、`main` 失败自动发 P0 告警；在 `keel.yml` 的 `actions:` 下写几行即可把任意命令或可复用 workflow 接入 `verify`。
- **可执行架构边界 + 4 类约束引擎**：跨 Go / TS / JS / Python 静态 import 越界拦截，以及 `pattern`、`path-immutable`、`co-change`（PR 联动变更）、`root-guard`（根目录防污染白名单），统一使用单一 `.keel/baselines.txt` 单调基线。
- **通知不丢、不静默失败、不刷屏**：`.github/workflows/notify.yml` 与 `keel notify-test` 提供指数退避重试、飞书响应 JSON `code == 0` / `StatusCode == 0` 严校、可选 HMAC-SHA256 加签与 `ALERT_WEBHOOK_FALLBACK` 兜底，贯通 CI 失败、发版回滚与定时拨测。
- **完全向后兼容**：保留 v2 原有 `doctor` / `hooks` / `github` / `config` / `enable` / `disable` / `set` / `lint-commit` 兼容命令，以及老版本 `keel update` 三方合并升级路径。生成的模板文件均为英文。

## `keel` 与 `keel-stack` 双仓职责边界

`keel` 管 **GitHub 层的代码质量与发版治理**；独立仓库 `keel-stack` 管 **服务健康**，用托管服务（Sentry、Better Stack、飞书），通过 `keel-stack plan` / `apply` / `verify` 让这些服务和声明保持一致。keel 不碰生产服务器。

`keel.yml` 是描述一个服务的唯一地方：

1. **health.yml（keel → keel-stack）**：`keel.yml` 里有 `service` 段时，`keel sync` 自动生成 keel-stack 的健康声明（默认 `ops/health.yml`，文件头标明“由 keel 生成，勿手改”）；文件与 `keel.yml` 不一致时 `keel check` 会失败。
2. **发版后检查（托管模式）**：发版流程先检查健康 / 就绪接口，再在 N 分钟内（默认 10 分钟）统计这次发版在 Sentry 里新出现的错误（默认超过 0 个即失败）；失败就自动回滚并发 P0 告警。不需要自建 Prometheus。
3. **发版标记**：发版时在 Sentry 登记 release，项目与 health.yml 里写的一致，keel-stack 据此判断是否达到 L3。
4. **漂移检查（可选，默认关）**：`service.keel_stack.plan_in_ci: true` 后，CI 会运行 `keel-stack plan --fail-on drift`。keel-stack 是私有仓库，这一步需要配置有读取权限的 `KEEL_STACK_TOKEN`；其余功能不需要访问 keel-stack。

```yaml
service:
  name: billing-api
  kind: api                    # api | worker | cron
  tier: critical
  level: L3
  base_url: https://billing.example.com   # 探针：/healthz、/readyz
  providers:
    errors: { provider: sentry, project: billing-api }
    uptime: betterstack
    notify: { provider: feishu, route: p0_prod }
    deploy_markers: sentry
```

全部字段、生成出的文件和需要配置的 GitHub Secrets 见 [docs/service-health.md](docs/service-health.md)。原来的自建方式仍可选用：`service.slo` + `observability.export_alert_rules` 导出 Prometheus 告警规则到 `ops/keel-alert-rules.yml`、Grafana 上线标注（`GRAFANA_*`）、以及发版后的 PromQL 检查（`observability.verify_promql`、`PROMQL_URL`）。

`probes` 组件在接入 `keel-stack` 时作为外部 **Dead-Man's-Switch（死手开关，监控观测底座自身是否失联）**，未部署 `keel-stack` 时作为轻量外网探活保底。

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
- [服务健康（`health.yml`、发版后检查、keel-stack）](docs/service-health.md)
- [从 dev-standards 1.x 迁移](docs/migration.md)

## 版本

发布以 `vX.Y.Z` 标签标记，遵循语义化版本。生成的 workflow 引用 `@v2`（跟随最新 2.x 版本的分支），变更记录见 [CHANGELOG.md](CHANGELOG.md)。

## 参与贡献

欢迎提 issue 和 PR，见 [CONTRIBUTING.md](CONTRIBUTING.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © brizenchi
