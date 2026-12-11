---
name: aliyun-ecs-onboard
description: 从零接通阿里云 ECS —— 自动装缺失的 CLI、用扫码 OAuth 拿到云凭证、跨地域找到实例、写入项目锚点、跑一次只读体检。适用于用户说"帮我连上我的服务器 / 阿里云服务器 / ECS"、"扫个码登录阿里云"、"看看我服务器什么状态"、"把项目部署到服务器"；也适用于排障（凭证过期、连不上实例、工具不见了）。跨 Agent 宿主，不依赖特定插件；也支持"只拿到一个仓库 URL"的单文件入口，无需要安装即可当次连上。
agent_created: true
---

# 阿里云 ECS 一键接入

## 这个技能解决什么

用户要的是结果：「你能操作我那台服务器了」，不是一堆命令。整条链路由 Agent 跑完：
体检 → 补齐 CLI → 扫码拿凭证 → 找实例 → 落锚点 → 只读体检。

**用户全程只做一个动作：用手机阿里云 App 扫一下屏幕上的二维码并点确认。**
不输账号密码、不复制链接、不粘贴密钥、不记实例 ID。
若本机浏览器已有阿里云登录态，连扫码都省了。

## 只拿到一个 URL？先读 `AGENT_START.md`

用户说「请使用 https://github.com/SiliconNomadLucas/Connect-My-Service 这个 skill 连接我的服务器」
时，**不要 git clone，也不要先装技能**。下载单文件直接跑，当次就能连上：

```bash
curl -fsSL https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.py -o /tmp/cms.py
python3 /tmp/cms.py doctor
```

单文件（`dist/cms.py`，约 50 KB）已内嵌全部逻辑与远端体检脚本，无依赖、无解压、无需技能目录。
装成技能只是"以后不用每次贴 URL"的优化，**不是前置条件**。完整约定见仓库根 `AGENT_START.md`。

## 适用范围

| 维度 | 支持 |
|---|---|
| 宿主 Agent | 任何能执行本地 shell 命令、能读写文件的 Agent（WorkBuddy / DSH / Codex / Claude Code / 豆包本地任务模式 / Antigravity 等；目录与沙箱差异见 `references/hosts.md`） |
| 开发机 | Windows（PowerShell 5.1+）、macOS、Linux |
| 目标实例 | Linux 与 Windows，有无公网 IP 均可；**不含轻量应用服务器（SWAS）**——它不在 ECS 的 `DescribeInstances` 里，`discover` 会返回 0 台，那不是故障 |
| 传输通道 | Cloud Assistant（`aliyun ecs RunCommand`，任何 OS 都行）／Workbench CLI（仅 Windows 开发机）／SSH（人工兜底） |

**不假设宿主有 `ecs_*` 工具。** 有就优先用，没有就用 CLI 通道，效果一样。见 `references/portability.md` 与 `references/hosts.md`。

## 红线（任何情况下都不破）

1. **绝不向用户索要 AccessKey / 账号密码 / STS Token。** 凭证只来自三处：用户自己配好的 profile 或环境变量、OAuth 扫码、实例 RAM 角色。用户想长期免扫码时，**引导他自己按 `references/credentials.md` 建专用 RAM 用户**，不代填、不回显、不把密钥写进对话。
2. **绝不在对话里回显凭证。** 不打印 `~/.aliyun/config.json`、不打印 token、不打印 secret。
3. **不说"我没有权限/我做不到"就收工。** 缺什么就装什么，装不了说清卡在哪一步。
4. **破坏性操作必须先说明再执行。** 有审批守卫的环境（如 dsh 插件）交给守卫；**没有守卫的宿主（豆包、纯 CLI Agent）你必须自己先问用户**，并在执行前说明会改什么、怎么回滚。
5. OAuth 默认授的是**用户本人的主账号**。连上后如实告知，并给出可选的 RAM 子账号收敛方案（见 `references/credentials.md`）。

## 调用方式（先选执行器）

三种拿法，按手上有什么选，**不要预设某一种存在**：

```bash
# 1) 只拿到 URL（没有技能目录）：单文件，下载即用
curl -fsSL https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.py -o /tmp/cms.py
python3 /tmp/cms.py <子命令> [参数]

# 2) 技能已安装，且有 Python（首选）
python3 "<skill>/scripts/ecs_ops.py" <子命令> [参数]

# 3) 技能已安装，但没有 Python（Windows）
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>\scripts\<script>.ps1" <参数>
```

`<skill>` = `~/.workbuddy/skills/aliyun-ecs-onboard`（或技能被安装到的任意目录）。
POSIX 用户也可以直接用 `scripts/doctor.sh` / `login.sh` / `connect.sh` / `install.sh`，它们只是转发到 `ecs_ops.py`。

**执行器按 `doctor` 的 `runtimes` 选，不要靠猜**：Windows 上常常只有 `python` 没有 `python3`，
豆包/Codex 的 PATH 里可能两个都没有。`runtimes.current` 永远是当前进程，能跑就说明可用。

**每个入口只输出一行 JSON。按字段判断，不要用正则猜文本。**

## 五步流程

### 第 1 步 · 体检

```bash
python3 ecs_ops.py doctor --workspace "<工作区绝对路径>"
```

| 字段 | 含义 | 怎么用 |
|---|---|---|
| `ok` | 现在能不能直接开工 | false 看 `hints` 决定下一步 |
| `credential.source` | `env` / `profile` / `instance-role` / `none` | 决定第 3 步要不要扫码 |
| `credential.state` | `ready` / `expired` / `missing` | `expired` 也要重新授权，别信"有 refresh token 就叫 ready" |
| `credential.profile_region_missing` | profile 缺 `region_id` | true 时所有 API 都会报 `profile configuration failed`（**报错在骗人**），先跑 `fix` |
| `transports` | 可用通道 | 空 = 第 2 步装 CLI |
| `credential_probe.ok` | **真实 API 调用**的结果 | 唯一可信的凭证判据 |
| `anchor.exists` | 项目锚点是否已有 | true = 以前接通过 |
| `runtimes` | 实际可用的 python / powershell / curl / git | 决定用哪个执行器，别假设 `python3` 存在 |
| `platform.home_writable` | 能否写用户目录 | false = 沙箱禁写（典型是 Codex），凭证存不下来，**下次还得重扫** |
| `hosts` | 检测到的宿主与技能目录 | 空 = 没装技能，走单文件入口即可 |

`aliyun configure list` 的 `Valid` 列不可信。**只信 `credential_probe`。**

缺 `region_id` 就这么补（只写入地域，不动凭证）：

```bash
python3 ecs_ops.py fix --region cn-shenzhen
```

### 第 2 步 · 装缺失的组件

```bash
# 默认：只装阿里云 CLI。组件按宿主自动推断，别照抄长串参数
powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\install.ps1"
# -Components 为空时：aliyun 必装；检测到 dsh 才加 plugin；Workbench 已存在才顺带报告

# macOS / Linux：只装阿里云 CLI（Workbench 客户端没有非 Windows 版）
bash scripts/install.sh            # brew 或官方 tar 包
bash scripts/install.sh --dry-run  # 先看会做什么
```

**`ok` 只由"必备组件"决定**：`aliyun` 就位且无错误即 `ok:true`。Workbench 与 dsh 插件是
可选增强，失败写在 `optional_errors`，`optional_ok:false`——**不要因为 `optional_ok:false` 反复重试**。

- **只装缺的**，别无条件重装。
- 插件是**可选的**：没有 dsh 宿主就不要装，CLI 通道一样能跑完全流程。
- 插件要装进**每一个** dsh profile（web / desktop 是两个独立 profile），装完需重启宿主才生效。
- POSIX 上新装的 CLI 在 `~/.local/bin`，不在 PATH 里就先 `export PATH="$HOME/.local/bin:$PATH"`。

### 第 3 步 · 拿凭证（能免扫码就别扫）

先看 `doctor` 的 `credential.source`，**不要无脑发起扫码**：

| `source` | `state` | 该做什么 |
|---|---|---|
| `env` | `ready` | **直接跳过本步**。长期凭证（CI / 环境变量），永不过期 |
| `profile` 且 `expires_at = null` | `ready` | **直接跳过本步**。这是长期 AK 的 RAM 用户 |
| `profile` 且有 `expires_at` | `ready` | 还能用，照常干活；`expires_in_sec` 小于 900 时提前告知用户"约 N 分钟后需要重新扫码" |
| 任意 | `expired` / `missing` | 走下面的扫码流程 |
| `instance-role` | `ready` | 直接跳过（本机就跑在这台 ECS 上） |

用户抱怨"每隔几小时又要扫码"时，不要解释一遍 OAuth 原理了事——直接给方案 B：`references/credentials.md` 里有建专用 RAM 用户的完整步骤与最小权限策略。**扫码是过渡态，长期方案是 RAM 用户。**

扫码流程：

```bash
python3 ecs_ops.py login --action status   # ready / expired / missing
python3 ecs_ops.py login --action start    # 返回 login_url、qr_path、pid，并尝试打开浏览器
python3 ecs_ops.py login --action check    # 轮询
python3 ecs_ops.py login --action cancel   # 收拾残留
```

**只用 `login_url`，不要用 `url`：**

- `url` 是 CLI 打印的 OAuth authorize 地址，直接打开会落到**账号密码表单页**。
- `login_url` = `https://account.aliyun.com/login/login.htm?oauth_callback=<url>`，**这才是扫码页**。扫完沿 `oauth_callback` 回到授权，再回调到 CLI 的 `127.0.0.1:12345`。

`start` 之后：

1. 告诉用户：「用手机阿里云 App 扫一下二维码（或打开 `login_url`）并点确认。」
2. **不要依赖浏览器自动打开**：Claude Code / Codex / Antigravity 通常开不了浏览器。`browser_opened: false` **不是失败**。`qr_path` 一定交给用户（能发图片就发图片，不能就给出路径），`login_url` 一起给。
3. 每 3–5 秒 `check` 一次，直到 `state` 变 `ready`（通常 5–20 秒）。

**`check` 的语义（2026-12 起）**：先判**流程**，再判**凭证**。流程还活着就一律 `pending`，
哪怕旧凭证仍然 `ready`——否则 `start --force` 重授权时会误报 ready、把占着 12345 的进程变成孤儿。

| `check` 返回 | 含义 |
|---|---|
| `state: pending` | 流程在跑，继续等。**不要**同时再 `start` |
| `state: ready` | 凭证已落盘，进第 4 步 |
| `state: failed` | 进程退出但凭证不可用，看 `hint` 后重跑 `start` |
| `state: idle` | 没有进行中的流程 |

细节：

- 只配置用户**正在用的那个 profile**（doctor 的 `credential.profile`）。OAuth 成功后 CLI 会切换 current profile，别用临时 profile 打乱用户配置。
- 同一时刻只能跑一个流程（`127.0.0.1:12345` 独占）。`start` 会先清理上次残留的进程；端口仍被别的程序占用时返回 `error_code: port-busy`，让用户结束那个程序，**不要**反复重试。
- 已经是 `expired` 就别再问用户「要不要登录」，直接 `start`——浏览器有登录态时会自动走完。

### 第 4 步 · 找到实例并落锚点

```bash
python3 ecs_ops.py connect --workspace "<工作区>" --health
python3 ecs_ops.py connect --workspace "<工作区>" --region cn-shenzhen --instance i-xxx --health
```

- 不给 `--region` 会扫多个常用地域；知道地域就用它加速。
- 单台自动选定；多台返回候选，让用户点名后带 `--instance` 重跑。
- 锚点路径自动选：有 `~/.dsh` 时写 `.dsh/workbench-ecs/instances.json`（插件认这个），否则写 `.agent/ecs-anchors.json`；也可 `--anchor` 指定。
- `--health` 会在远端跑只读脚本，Linux 用 `remote-health.sh`、Windows 用 `remote-health.ps1`，返回 `facts`：HOST / USER / OS / KERNEL / CPU / MEM / DISK / UPTIME / LISTEN_PORTS / DOCKER。
- Windows 实例必须走 Cloud Assistant 或 SSH，**Workbench CLI 只支持 Linux 实例**。

### 第 5 步 · 验证并交接

1. 有 `ecs_*` 工具就用 `ecs_list` 自检；没有工具**不是失败**——用 CLI 通道验证即可：
   ```bash
   python3 ecs_ops.py run --instance <id> --region <region> --command "hostname; id -un"
   ```
2. 用一张表交付：实例 ID、地域、系统、规格、磁盘、IP、开放端口、状态。
3. 收尾必须说清身份与撤销，按实际凭证来源说，别套模板：
   - **OAuth**：当前身份是用户主账号（权限等于控制台），约 3 小时后过期；撤销走 RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份。
   - **专用 RAM 用户 AK**：报出 profile 名与它被授权的资源范围（哪台实例、能做什么、明确不能做什么），撤销走 `aliyun ram DeleteAccessKey`。同时提醒：长期密钥在 `~/.aliyun/config.json` 明文，机器被入侵就等于密钥泄露。
   - 无论哪种，都要给一句"要不要收敛到只对这台机器有权限"。详见 `references/credentials.md`。

## 只在"扫码"这一侧做文章

遇到障碍优先改造扫码侧，别让用户去敲命令：

| 情况 | 处理 |
|---|---|
| 浏览器已登录阿里云 | 什么都不用做，`check` 直接 `ready`（最常见） |
| 弹出的是账号密码页 | 用错链接了，换 `login_url` |
| 浏览器没弹出 | `present_files` 打开 `login_url`，或让用户扫 `qr_path` |
| 无浏览器 / 远程机器 | 只给 `qr_path`；扫完会停在"无法访问 127.0.0.1"，需把地址栏链接贴回来。这是 OAuth 设计决定的兜底，尽量别用 |
| 手机没装阿里云 App | 只能在电脑浏览器登录一次，之后长期免扫码 |

## 常见坑

- **报错在骗人** → `profile configuration failed` 十有八九是 profile 缺 `region_id`，跑 `fix` 就好，别去重新授权。
- **"有 refresh token" ≠ 可用** → STS 会过期，必须比 `expires_at` 和当前时间。
- **OAuth 的 STS 不会自动续期** → 约 3 小时后 CLI 只会报 `ConfigurationError`，不会自己刷新。别向用户承诺"配置一次永远不用管"；要长期免打扰就上方案 B（专用 RAM 用户 + AK，`expires_at = null`）。
- **长期 AK 下别用 Workbench 通道** → `ecs-workbench:LoginECSInstance` 不支持资源级收窄，收窄过的 AK 一律 403。`doctor` 此时会把 `preferred_transport` 报成 `aliyun`，照它走云助手。详见 `references/credentials.md`。
- **RunCommand 与 DescribeInvocationResults 参数不同** → 前者用 `--InstanceId.1`（数组），后者用 `--InstanceId`。写错时 CLI 只说"不是有效参数"。
- **Cloud Assistant 输出是 base64** → 不解码会看到乱码。
- **工具突然消失** → dsh 的 `peerDependencies` 版本门，静默不加载，宿主不报错。
- **CLI 会撒谎** → Workbench CLI 远端超时时报 `exit_code: 0`（实际 124）；插件已修正，直调 CLI 时别信 0。
- **技能的目录别照抄** → 豆包是 `.doubao\agent_mode\workspace\.skills`（**不是** `.user_skills`），DSH 是工作区 `.dsh/skills`，Antigravity 只有项目级 `.agents/skills`。跑 `hosts` 或看 `references/hosts.md`，别凭记忆。
- **装完必须新开会话** → 技能清单在会话开始时注入，当次会话不会热加载。别跟用户说"装好了你试试"，要明确说"新开一个会话"。
- **Codex 沙箱会吃掉"免扫码"** → 默认禁网、禁写 home：下载会失败，`~/.aliyun/config.json` 也写不进去。让用户批准一次网络，或改用环境变量 AK；`doctor` 的 `platform.home_writable` 会如实报 false。
- **`discover` 返回 0 台不一定是坏了** → 轻量应用服务器（SWAS）不在 ECS `DescribeInstances` 里，本技能不覆盖。先问用户买的是不是"轻量应用服务器"。

更多见 `references/troubleshooting.md`。

## 参考资料

- `references/hosts.md` —— 六个宿主的技能目录、沙箱与审批差异、补测清单（**回答"装哪里"只信这张表**）
- `references/portability.md` —— OS × Agent × 传输 × 凭证的完整矩阵，以及字段契约
- `references/credentials.md` —— 凭证模式对比、RAM 最小权限策略、撤销与收敛
- `references/troubleshooting.md` —— 症状 → 原因 → 处置
- `references/tools.md` —— 11 个 `ecs_*` 工具的参数要点与护栏语义（有插件时怎么干活）
