<div align="center">

# keel

**给任意 Git 仓库装上一套工程规范：纯 CLI + Git + GitHub 原生能力，一条命令安装，按项目取舍，升级时保留你的修改。**

[![CI](https://github.com/brizenchi/keel/actions/workflows/ci.yml/badge.svg)](https://github.com/brizenchi/keel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/brizenchi/keel?sort=semver)](https://github.com/brizenchi/keel/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[English](README.md) · 简体中文

</div>

keel 给仓库补齐整套高信噪比工程治理基础：成文规范、分层 AI 上下文、需求 Issue 表单、PR 契约机检、单一聚合 CI 门禁、逐条机械化检查与只减不增棘轮基线、密钥扫描、GitHub 分支规则、受控生产发版与回滚闭环，以及纯 GitHub Actions 驱动的拨测与飞书/Slack 分群告警。**零额外第三方 SaaS 平台**，全部基于 `keel` CLI + Git + GitHub 原生能力 + 通用 Webhook。

```console
$ keel init
? Components to install
  ◉ docs            规范文档（docs/standards/、docs/ARCHITECTURE_MAP.md）
  ◉ ci              CI 语言检查 + 工作流超时守卫（.github/workflows/keel.yml）
  ◉ commit-lint     PR 标题必须符合 Conventional Commits
  ◉ pr-contract     PR 正文必填章节与可选 Issue 关联机检
  ◉ secrets         密钥扫描：gitleaks 配置 + CI 任务
  ◉ ratchets        逐条机械化检查 + 只减不增技术债基线（CI + CLI）
  ◉ hooks           本地提交钩子：密钥扫描 + 格式化（lefthook.yml）
  ◯ release         受控发版：版本单调校验 + 生产后置验收 + 失败自动回滚与告警
  ◯ probes          纯 GitHub Actions 拨测与第三方巡检 + 飞书/Slack 分群告警
  …
? Backend / web service rules: API design, databases, incident response (Y/n)
```

生成的模板文件（规范文档、PR/Issue 模板、AGENTS.md、workflow 等）均为英文。

## 特点

- **自己选，不强加**：20 个相互独立的组件（`release`、`probes` 默认关闭，随时 `keel enable` 开启）。不勾选就不生成，之后关掉会自动清理。
- **文件归你**：生成的都是普通文件。`keel update` 会做三方合并，升级时保留你的修改。`PROJECT.md`、`ARCHITECTURE_MAP.md`、`CODEOWNERS`、`.keel/ratchet-baseline.txt`、`.keel/architecture.yml`、`.keel/architecture-baseline.txt`、`ops/probes.yml` 以及 `<dir>/AGENTS.md` 等项目自有文件不会被覆盖。
- **可扩展 Custom Actions + 单门禁 CI**：通过 `keel action add` 随时挂载自定义内联命令或可复用 workflow（支持路径过滤、超时、必选/可选）并自动接入单一 `verify` 聚合门禁；Draft PR 自动跳过昂贵检查；`ci-guards` 自动拦截未设 `timeout-minutes` 的 PR 任务；`main` 分支 CI 失败自动发 P0 告警。
- **可执行架构边界（Architecture-as-Code）**：`architecture` 组件通过 `.keel/architecture.yml` + `keel arch` 静态校验 Go / TS / Python 越界 import，支持棘轮基线做到老项目零痛点接入、只拦新增越界依赖。
- **可扩展约束引擎**：`.keel/ratchets.yml` 支持 `pattern`（代码反模式）、`path-immutable`（历史 migration 禁改）、`co-change`（联动变更）和 `root-guard`（仓库根目录白名单）四类约束，用 `keel rule` 命令随时增删开关。
- **可靠通知底座（不丢、不静默失败、不刷屏）**：`.github/workflows/notify.yml` 与 `keel notify test` 提供指数退避重试、飞书响应 JSON 严校（`code == 0` / `StatusCode == 0`）、可选飞书 HMAC-SHA256 加签与 `ALERT_WEBHOOK_FALLBACK` 备用通道兜底，统一贯通 `main` 失败告警、`release` 发版/回滚告警与 `probes` 定时拨测。
- **支持 Go、Node / TypeScript、Python**，也支持包含多个模块的 monorepo。

## 安装

需要 `git` 和 [uv](https://docs.astral.sh/uv/)（或 pipx）。

```bash
curl -fsSL https://raw.githubusercontent.com/brizenchi/keel/main/install.sh | sh
```

这会把 `keel` 这个脚本放到 `~/.local/bin/keel`。每个项目里也会有一份 `.keel/bin/keel`，
团队成员不装全局命令也能直接用。

## 快速开始

```bash
cd your-repo            # 工作区要干净（没有未提交的改动）
keel init               # 勾选组件，回答几个问题
git diff                # 检查生成了什么
keel hooks              # 安装本地钩子（需要 lefthook、gitleaks）
keel ratchet init       # （存量老仓库）将已有技术债写入基线，此后只拦新增违规
keel github --dry-run   # 预览 GitHub 设置（默认仅锁 1 个 verify 检查）；确认后去掉 --dry-run 执行
git add -A && git commit -m "chore: install keel"
```

## 日常使用

| 要做的事 | 命令 |
| --- | --- |
| 查看安装了什么、有没有新版本、还缺什么 | `keel status` |
| 检查本机工具 | `keel doctor` |
| 开关组件 | `keel enable release probes` · `keel disable dependabot` |
| 修改某个配置 | `keel set require_linked_issue=true alert_provider=feishu` |
| 新增要检查的模块 | `keel add go_modules dir=services/api` |
| 挂入 / 管理自定义 GitHub Action | `keel action add e2e --run 'npm run e2e' --paths 'web/**'` · `keel action list` |
| 校验 / 新增可执行架构边界 | `keel arch add-rule api-no-db --from 'api/**' --forbid '*/db*' --message '...'` · `keel arch check` |
| 管理多类型代码约束（`pattern` / `co-change` / `root-guard`） | `keel rule list` · `keel rule add ...` · `keel ratchet check` |
| 端到端自测飞书/Slack 通知链路 | `keel notify test --route p0_prod --dry-run` |
| 为子模块生成模块级 `AGENTS.md` | `keel module add services/api --owner @team --summary "API 服务"` |
| 本地校验拨测配置并预览飞书/Slack 告警 | `keel probe run --dry-run` |
| 交互式重新回答所有问题 | `keel config` |
| 升级到最新版本 | `keel update` |
| 检查提交信息 | `keel lint-commit -m "feat(api): add search"` |

所有会改动模板托管文件的命令都要求工作区干净，执行完会列出改动的文件，每次调整都是一份可以 review 的 diff。

## 自定义

| 想要…… | 做法 |
| --- | --- |
| 调整任何生成的文件 | 直接改。`keel update` 会保留你的修改 |
| 维护架构速查与模块级事实 | 编辑 `docs/ARCHITECTURE_MAP.md`（< 50 行）、`docs/standards/PROJECT.md`，并用 `keel module add <dir>` 沉淀模块不变量与踩坑记录 |
| 追加项目自定义机械规则 | 在 `.keel/ratchets.yml` 末尾追加正则规则，执行 `keel ratchet check` |
| 强制每个 PR 关联 Issue | `keel set require_linked_issue=true`（CI `pr-contract` 与 Claude Code `guard.sh` 同步生效） |
| 切回旧版逐项 required-checks | `keel set ci_aggregate_gate=false` |
| 启用受控发版与自动回滚 | `keel enable release`，在仓库配置 `POST_DEPLOY_HEALTH_URL` 及回滚/告警 Webhook Secret |
| 启用纯 Actions 拨测与飞书分群告警 | `keel enable probes`，编辑 `ops/probes.yml`，本地运行 `keel probe run --dry-run` 验证 |

## 文档

- [命令参考](docs/cli.md)
- [组件说明](docs/components.md)
- [配置项](docs/configuration.md)
- [可复用 workflow](docs/workflows.md)
- [从 dev-standards 1.x 迁移](docs/migration.md)

## 版本

发布以 `vX.Y.Z` 标签标记，遵循语义化版本。生成的 workflow 引用 `@v2`（跟随最新 2.x 版本的分支），
项目里实际安装的版本记录在 `.keel/answers.yml`。变更记录见 [CHANGELOG.md](CHANGELOG.md)。

## 参与贡献

欢迎提 issue 和 PR，见 [CONTRIBUTING.md](CONTRIBUTING.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © brizenchi
