# Security Policy

## 这个项目碰云凭证，所以把话说明白

本技能会在你的机器上驱动阿里云 CLI 与 Workbench CLI，因此它天然握着「能登你服务器」的能力。
设计上我们尽量减少这类能力的暴露面，但你需要知道边界在哪。

## 我们承诺不做什么

| 不做 | 说明 |
|---|---|
| 索要 AccessKey / 账号密码 / STS Token | 凭证只能通过 OAuth 扫码，或复用你已配置的 RAM 角色 |
| 回显凭证 | 不打印 `~/.aliyun/config.json`、`~/.workbench/config.json` 的内容，不打印 token |
| 上传凭证 | 脚本不向外发任何凭证；唯一的网络出口是阿里云官方接口与官方安装源 |
| 绕过审批 | 不关闭 `read_only` 护栏，不替用户批准破坏性命令 |
| 静默改配置 | 改写 `~/.workbench/config.json` 前先备份为 `*.bak-<timestamp>`，且只写「用哪个阿里云 profile」这一层映射 |

## 脚本的网络出口

只有这几处，都可在源码里逐行核对：

- `workbench-cli.oss-cn-hangzhou.aliyuncs.com/install.ps1` —— 官方 Workbench CLI 安装脚本
- `aliyuncli.alicdn.com/aliyun-cli-windows-latest-amd64.zip` —— 官方阿里云 CLI
- `signin.aliyun.com` / `account.aliyun.com` —— OAuth 授权与扫码登录
- `pypi.org`（仅在生成兜底二维码时，安装 `segno` 一个纯 Python 包）

除此之外没有任何外发。

## 仓库里不该出现的东西

`.gitignore` 已挡住这些，提交前请确认没有漏网：

```
.aliyun/            # 阿里云 CLI 配置，含 refresh token
.workbench/         # Workbench 配置与日志
.dsh/               # 项目锚点、快照、登录状态
*-qr.png            # 二维码里是带 state 与 PKCE 的授权链接
login-state.json
login-stdout.log
```

如果你不小心提交了凭证：**先撤销，再收拾仓库**。
撤销路径：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份。
只删 commit 是没用的，凭证已经在历史里了。

## 权限收敛建议

OAuth 授的是你登录时的身份。用主账号登录，Agent 就拿到主账号权限。
长期在生产环境使用时，请收敛到专用 RAM 子账号，并把策略里的 `Resource` 收到具体实例 ARN
（模板见 [`skills/aliyun-ecs-onboard/references/credentials.md`](skills/aliyun-ecs-onboard/references/credentials.md)）。

同时建议打开阿里云 ActionTrail，把 Agent 的操作与人的操作区分开审计。

## 报告问题

发现安全问题请不要开公开 issue，直接联系仓库维护者，或在 GitHub 上用
[Private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)。

请附上：受影响的脚本与版本、复现步骤、影响范围（是否涉及凭证外泄）。
