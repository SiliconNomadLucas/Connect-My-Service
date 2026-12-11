# Connect My Service

> 让 Agent 用一句话接管你的阿里云 ECS —— 装插件、装 CLI、扫码登录、找到机器、体检，全程只有一次「扫一下」。

[![License: MIT](https://img.shields.io/badge/License-MIT-black.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20macOS%20%7C%20Linux-blue.svg)](#兼容性)
[![Skill](https://img.shields.io/badge/type-agent%20skill-6f42c1.svg)](skills/aliyun-ecs-onboard/SKILL.md)

---

## 这是什么

一个 **Agent Skill**（技能包），把「从零接上阿里云 ECS」这件事从二十几条命令压成一句话：

> 「帮我连上我的服务器。」

Agent 会按宿主自适应：装阿里云 CLI（有 dsh 才顺带装插件与 Workbench）→ **扫码拿凭证** → 跨地域找实例 → 写入项目锚点 → 跑一次只读体检 → 把结果整理成一张表交给你。
也可以完全跳过安装：下载 [`dist/cms.py`](dist/cms.py) 单文件直接跑，当次就能连上。

你全程只做一个动作：**用手机阿里云 App 扫一下屏幕上的二维码，点确认。**
不用输账号密码，不用复制链接，不用粘贴 AccessKey，也不用记住实例 ID。

如果电脑浏览器里已经有阿里云登录态，连扫码都省了。

## 为什么不直接照着文档一步步做

因为这条链路里有七个坑，每一个都能让人卡住半小时：

| 坑 | 现象 | 本项目怎么处理 |
|---|---|---|
| 授权链接开成账号密码页 | 明明要扫码，打开的却要输用户名 | 包一层 `account.aliyun.com/login/login.htm?oauth_callback=<authorize url>` 才是扫码页 |
| `Start-Process` 直接崩 | 报「字典已添加关键字 HTTPS_PROXY」 | 改用 `ProcessStartInfo`，不碰环境字典 |
| 中文实例名把 JSON 打坏 | PowerShell 按 GBK 解码原生输出 | 脚本开头强制 `[Console]::OutputEncoding = UTF8` |
| 多行脚本传不进去 | `workbench exec -c` 报未知 flag | base64 投递到远端再 `base64 -d \| sh` |
| 临时 profile 抢走 current | 用户原有 profile 被切走 | 只配置 workbench 正在用的那个 profile |
| CLI 超时谎报成功 | JSON 里 `exit_code: 0`，实际 124 | 插件 0.7.0+ 已修正；文档里标注别直接信 CLI |
| 插件静默不加载 | 工具突然消失，宿主不报错 | 已知 `peerDependencies` 版本门，排障表第一条 |

这些不是猜的，是实测出来的。

## 快速开始

### 最省事：把这句话发给 Agent

```
请使用 https://github.com/SiliconNomadLucas/Connect-My-Service 这个skill链接我的服务器
```

Agent 读到仓库根的 [`AGENT_START.md`](AGENT_START.md) 后会自己下载单文件执行：**不 clone、不装技能、
不新开会话**，当次就跑完。用户只做一个动作——扫码确认。

### 手动一条命令（不需要 git）

Windows PowerShell：

```powershell
irm https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.ps1 | iex
```

macOS / Linux：

```bash
curl -fsSL https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.py -o /tmp/cms.py
python3 /tmp/cms.py doctor
```

`dist/cms.py` 是单文件构建产物（约 50 KB，内嵌全部逻辑与远端体检脚本），无需解压、无需技能目录、
无需 `git`。`cms.ps1` 在没有 Python 的 Windows 上会自动回退到仓库内的 PowerShell 实现。
输出一律是**一行 JSON**，Agent 按字段判断。

### 想装成技能（可选，不是前置条件）

装成技能后，以后的会话不必再贴 URL：

```powershell
irm https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/install.ps1 | iex
```

它会自动探测已安装的宿主（WorkBuddy / 豆包 / Codex / Claude Code），把技能写进每个**全局**
技能目录；项目级目录（DSH 的 `.dsh/skills`、Antigravity 的 `.agents/skills`）需要显式给工作区。
`ok:true` 只取决于阿里云 CLI 是否就位——Workbench 与 dsh 插件是可选增强，装不上不算失败。

装完**必须新开一个会话**：技能清单是会话开始时注入的，当次不会热加载。

### 前置条件

- 一个阿里云账号，手机装了**阿里云 App**（扫码用）
- Windows 10/11、macOS 或 Linux
- 目标是 **ECS 实例**（Linux / Windows 均可，有无公网 IP 均可）；**不含轻量应用服务器（SWAS）**
- 无需管理员权限，无需 git；Python 不是必需（有则更稳）

### 用起来

直接说人话：

```
帮我连上我的服务器
看看我服务器现在什么状态
把 nginx 日志最后 100 行拉下来
这台机器上装个 Docker
```

第一次会弹阿里云扫码页，扫一下就好。

⚠️ **凭证会到期**：OAuth 换来的 STS 实测有效期约 3 小时（具体随账号策略），而且**阿里云 CLI 不会自动续期**——到期后只会报 `ConfigurationError`。技能会检测到过期并重新发起授权（浏览器还留着登录态时通常自动通过，不用你动手），但这不适合长期挂着的自动化。

### 两种凭证模式，按需要选

| | OAuth 扫码（默认） | 专用 RAM 用户 + AccessKey |
|---|---|---|
| 你要动手 | 每次到期扫一次 | 只配一次，之后永久 |
| 有效期 | 约 3 小时 | 不过期 |
| 磁盘上留下 | refresh token + STS | 长期 AccessKey 明文 |
| 权限范围 | 你本人（主账号 = 全账号） | 可收窄到单台实例 |
| 适合 | 临时连一次、借用别人的机器 | 长期挂着的 Agent、CI、无人值守 |

从扫码升级到长期：照 [`references/credentials.md`](skills/aliyun-ecs-onboard/references/credentials.md) 建一个专用 RAM 用户（**不要用主账号 AK**）、把策略收窄到具体实例 ARN，然后：

```bash
aliyun configure --mode AK --profile ecs-ops    # 交互式输入，密钥不进 shell 历史
aliyun configure switch -p ecs-ops              # 设为默认
```

技能会自动识别：`doctor` 返回 `credential.source = profile`、`expires_at = null`、`refreshable = false`，**从此不会再发起扫码**。验收要点是"该拒的必须拒"——删实例、碰别的机器，都应该返回 `Forbidden.RAM`。

### 在其他 Agent 上用

技能本体就是一个 `SKILL.md`，任何能执行本地命令、能读写文件的 Agent 都能用。目录别凭记忆，
跑 `python3 ecs_ops.py hosts` 看探测结果：

| 宿主 | 全局技能目录 | 状态 |
|---|---|---|
| WorkBuddy | `~/.workbuddy/skills/` | ✅ 实测 |
| 豆包（本地任务模式） | `%LOCALAPPDATA%\Doubao\User Data\Default\.doubao\agent_mode\workspace\.skills\`（**不是 `.user_skills`**） | ✅ 实测 |
| Codex CLI | `~/.codex/skills/` 与 `~/.agents/skills/` | 🟡 目录已验证，触发未验证 |
| DSH | `<工作区>/.dsh/skills/`（项目级） | 🟡 逆向自 `dsh-mobile-plugin` 的加载器 |
| Claude Code | `~/.claude/skills/` | ⚪ 官方文档 |
| Antigravity（反重力） | `<工作区>/.agents/skills/`（项目级；全局靠 `~/.gemini/AGENTS.md` 指路） | ⚪ 官方文档 |

✅ 实测 2026-12-11 · 本机 ｜ 🟡 部分验证 ｜ ⚪ 仅文档依据。完整矩阵（含沙箱、审批、补测清单）见
[`references/hosts.md`](skills/aliyun-ecs-onboard/references/hosts.md)。

一个宿主差异值得单独说：**Codex 默认沙箱禁网、禁写用户目录**，下载会失败、`~/.aliyun/config.json`
写不进去——当次能连上，但**第二天要重扫**。要长期免扫码，得放宽 sandbox 或改用环境变量 AK；
`doctor` 的 `platform.home_writable` 会如实报 `false`，不会假装成功。

**没有审批守卫的宿主**（豆包、裸 CLI Agent）少了 `fail closed` 保护，破坏性命令要靠 Agent 自己先问——`SKILL.md` 红线第 4 条已写明。

## 它会做什么

| 步骤 | 脚本 | 说明 |
|---|---|---|
| 1. 体检 | `doctor.ps1` | 找 dsh / workbench / aliyun 三件套、查插件版本、**用真实 API 调用**验证凭证是否可用 |
| 2. 补齐 | `install.ps1` | 只装缺的：官方安装脚本 + 官方 zip + 插件装进每一个 dsh profile |
| 3. 扫码 | `login.ps1` | 启动 OAuth、抓到授权链接、打开扫码页、轮询到凭证落盘 |
| 4. 连接 | `connect.ps1` | 跨地域发现实例、写项目锚点、跑只读体检 |
| 5. 交接 | — | 确认 11 个工具就位，输出实例信息表 |

每个脚本只输出**一行 JSON**，Agent 按字段判断，不靠正则猜文本 —— 这是让自动化稳得住的关键。

### 项目锚点

连上之后会写一个文件，把「哪台机器」记在项目里：

```json
{
  "prod": {
    "instance_id": "i-xxxxxxxxxxxxxxxxx",
    "region": "cn-shenzhen",
    "name": "我的服务器",
    "user": "root"
  }
}
```

路径：`<工作区>/.dsh/workbench-ecs/instances.json`。
之后 Agent 调用工具时可以直接传锚点名 `prod`，插件自行解析成真实实例 ID 并补齐地域 —— 换个会话也不用重新问「你那台机器 ID 是多少」。

## 连上之后能干什么

插件提供 11 个工具，覆盖「检索 → 体检 → 执行 → 长任务 → 上传 → 发布 → 快照核对」：

| 类别 | 工具 |
|---|---|
| 侦察 | `ecs_find` `ecs_list` |
| 执行 | `ecs_exec` `ecs_log` `ecs_upload` `ecs_download` |
| 体检与发布 | `ecs_diagnose` `ecs_deploy` `ecs_runbook` `ecs_snapshot` `ecs_session` |

几个值得单独说的：

- **不需要公网 IP**：走 Workbench 后端通道，只开内网的机器也能连。
- **脚本零转义**：`ecs_exec { script }` 用 base64 投递，中文、`$`、反引号、heredoc 都不需要转义。
- **`ecs_deploy` 带 assert / dry_run / from_step**：把「上传 → 执行 → 断言 → 读日志」写成一次调用，发布失败能说清哪条断言没过。
- **`ecs_snapshot` 把回滚点当一等公民**：动手前采只读快照，动手后 diff 核对。

详见 [`references/tools.md`](skills/aliyun-ecs-onboard/references/tools.md)。

## 安全模型

这个项目的立场：**便利不等于放权**。

- **绝不要主账号 AccessKey。** 凭证只有三种来源：OAuth 扫码、你自己配好的专用 RAM 用户 profile / 环境变量、实例 RAM 角色。技能不会向你要密钥，也不会把密钥写进对话或仓库。
- **绝不在对话里回显凭证。** 不打印 `~/.aliyun/config.json`，不打印 token。
- **破坏性命令 fail closed。** `rm -rf`、`reboot`、`mkfs`、`dd` 走审批守卫，拿不到明确放行一律拒绝 —— 这是保护，不是 bug。无人值守会话里它会直接拒，请把这类动作写成 runbook。**没有守卫的宿主（豆包、裸 CLI Agent）没有这层，破坏性动作靠 Agent 自己先问。**
- **只读护栏**：`read_only: true` 在执行前就拦下写操作，`ecs_diagnose` 默认开启。

⚠️ **需要你知道的一点**：OAuth 授的是**你登录时的身份**。如果你用的是主账号，Agent 的权限就等于你在控制台的权限。长期在生产上用，收敛到只对特定实例有权限的 RAM 子账号 —— 完整步骤与策略模板在 [`references/credentials.md`](skills/aliyun-ecs-onboard/references/credentials.md)。收敛后仍然记得：长期 AK 在磁盘上是明文，机器被入侵就等于密钥泄露，所以轮换周期（建议 90 天）要写进你的日程。

**怎么撤销**：OAuth 走 RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份；专用 RAM 用户走 `aliyun ram DeleteAccessKey`。

安全问题请见 [SECURITY.md](SECURITY.md)。

## 仓库结构

```
.
├── AGENT_START.md                   # 给 Agent 的可执行契约（只拿到 URL 时读这个）
├── dist/
│   ├── cms.py                       # 单文件构建产物：内嵌全部逻辑，下载即用
│   └── cms.ps1                      # 无 Python 时回退到 PowerShell 实现
├── tools/
│   └── build_single.py              # 生成 dist/cms.py；CI 用 --check 防止产物过期
├── skills/
│   └── aliyun-ecs-onboard/          # 技能本体（原样可安装）
│       ├── SKILL.md                 # 五步流程、红线、决策表
│       ├── scripts/
│       │   ├── ecs_ops.py           # 跨平台核心：doctor/fix/hosts/install-skill/login/connect/run
│       │   ├── doctor.ps1           # 无 Python 时的 PowerShell 实现
│       │   ├── install.ps1          # 装 aliyun CLI（可选 workbench / dsh 插件）
│       │   ├── login.ps1            # OAuth 扫码（start / check / cancel）
│       │   ├── connect.ps1          # 发现实例 + 锚点 + 体检
│       │   ├── make_qr.py           # 兜底二维码渲染（segno）
│       │   └── remote-health.sh     # 远端只读体检脚本（单文件构建会内嵌它）
│       └── references/
│           ├── hosts.md             # 六宿主矩阵：目录、沙箱、审批、实测状态
│           ├── credentials.md       # 凭证模式、最小权限策略、撤销
│           ├── portability.md       # OS × Agent × 传输 × 凭证矩阵
│           ├── troubleshooting.md   # 症状 → 原因 → 处置
│           └── tools.md             # 11 个插件工具 + 护栏语义
├── examples/prompts.md              # 真实提问示例与预期行为
├── install.ps1                      # 自动探测宿主并安装（也可从 URL 直跑）
├── install.sh                       # POSIX 版本
└── .github/workflows/validate.yml   # CI：frontmatter、语法、单文件同步、凭证扫描
```

## 兼容性

| 维度 | 支持 |
|---|---|
| 开发机 | Windows（PowerShell 5.1+）、macOS、Linux |
| 宿主 Agent | 任何能执行本地命令、能读写文件的 Agent（WorkBuddy / 豆包 / Codex / DSH / Claude Code / Antigravity） |
| 目标实例 | ECS 的 Linux 与 Windows，有无公网 IP 均可；**不含轻量应用服务器（SWAS）** |
| 传输通道 | Cloud Assistant（默认，跨 OS、跨实例类型）／Workbench CLI（仅 Windows 开发机）／SSH |
| 安装方式 | 单文件直跑（无需安装）／自动安装到各宿主技能目录 |

细节：

- **默认通道是云助手**（`aliyun ecs RunCommand`）：只要阿里云 CLI，不需要 Workbench，也不需要公网 IP，Linux/Windows 实例都能连。
- **Workbench CLI 是 Windows 客户端**，且只能连 Linux 实例。macOS/Linux 用户用不到它，功能也不缺。
- **Python 不是必需**：有 Python 时走 `ecs_ops.py`（唯一跨平台实现）；没有时 `cms.ps1` / `install.ps1` 回退到 `.ps1` 实现，覆盖 `doctor` / `login` / `connect`。
- **轻量应用服务器（SWAS）不在覆盖范围**：它不出现在 ECS 的 `DescribeInstances` 里，`discover` 会返回 0 台——这是范围问题，不是故障。
- **分页有上限**：结果数正好等于 limit 时只给提示，不会自动翻页。用更细的过滤条件。
- 完整的 OS × Agent × 传输 × 凭证矩阵见 `references/portability.md`，宿主差异见 `references/hosts.md`。

## 相关

- 插件本体：[`dsh-workbench-ecs`](https://github.com/nishuoyang/dsh-workbench-ecs)（MIT，单作者维护）
- 官方文档：[使用 Workbench CLI 管理 ECS 实例](https://help.aliyun.com/zh/ecs/user-guide/use-workbench-cli-to-manage-ecs-instances)
- 官方文档：[安装并配置 Workbench CLI 凭证](https://help.aliyun.com/zh/ecs/user-guide/install-and-configure-workbench-cli-credentials)

## License

[MIT](LICENSE)
