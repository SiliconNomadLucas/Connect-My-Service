---
name: aliyun-ecs-onboard
description: 从零接通阿里云 ECS —— 自动安装 dsh-workbench-ecs 插件、Workbench CLI、阿里云 CLI，用扫码 OAuth 拿到云凭证，找到实例并写入项目锚点，跑一次只读体检。适用于用户说"帮我连上我的服务器 / 阿里云服务器 / ECS"、"装一下 workbench 插件"、"扫个码登录阿里云"、"看看我服务器什么状态"、"把项目部署到服务器"等场景；也适用于已有环境排障（工具不见了、凭证过期、连不上实例）。
agent_created: true
---

# 阿里云 ECS 一键接入

## 这个技能解决什么

用户想要的是结果："我能让你操作我那台服务器了"，不是一堆命令。所以整条链路由 Agent 跑完：
装插件 → 装 Workbench CLI → 装阿里云 CLI → 扫码拿凭证 → 绑定 → 找实例 → 落锚点 → 体检。

**用户全程只做一个动作：用手机阿里云 App 扫一下屏幕上的二维码并点"确认"。**
不需要输账号密码、不需要复制链接、不需要粘贴任何密钥、不需要记住实例 ID。

如果本机浏览器已有阿里云登录态，连扫码都省了——授权页会自己走过去。

## 红线（任何情况下都不破）

1. **绝不向用户索要 AccessKey / 账号密码 / STS Token。** 凭证只能通过 OAuth 扫码，或复用用户已有的 RAM 角色。
2. **绝不在对话里回显凭证。** 不打印 `~/.aliyun/config.json` 内容、不打印 token、不打印 secret。
3. **不把 `~/.workbench/config.json` 或 `~/.aliyun/config.json` 贴给用户看**，只说结论（"凭证有效 / 已过期"）。
4. **破坏性操作交给插件的审批守卫。** 不要绕过 `fail closed`，不要关 `read_only` 来"提高效率"，不要替用户点"允许"。
5. OAuth 默认授的是**用户本人的主账号**。连上后如实告知，并给出可选的 RAM 子账号收敛方案（见 `references/credentials.md`）。

## 五步流程

脚本都在 `scripts/` 下，统一这样调用（Windows PowerShell）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill>/scripts/<script>.ps1" <参数>
```

`<skill>` = `~/.workbuddy/skills/aliyun-ecs-onboard`。每个脚本只输出**一行 JSON**，按字段判断，不要靠正则猜文本。

### 第 1 步 · 体检现有环境

```powershell
... doctor.ps1 -ProbeCredential -Workspace "<当前会话工作区绝对路径>"
```

| 字段 | 含义 | 怎么看 |
|---|---|---|
| `ok` | 三件套是否齐（dsh / workbench / aliyun） | false 就去第 2 步 |
| `dsh.path` `workbench.path` `aliyun.path` | 实际可执行文件路径 | `null` = 缺 |
| `profiles[]` | 每个 dsh profile 的 `plugin_installed` / `plugin_version` / `bundle_registered` | 全 false 或版本旧 → 第 2 步 |
| `credential_probe.ok` | **真实 API 调用**是否成功 | 唯一可信的凭证判据 |
| `anchor.exists` | 项目锚点是否已存在 | true = 这台机器以前接通过 |

> `aliyun configure list` 的 `Valid` 列经常显示 `Invalid` 但实际可用（依赖一次联网校验）。**只信 `credential_probe`。**

### 第 2 步 · 装缺失的组件

```powershell
... install.ps1 -Components workbench,aliyun,plugin -PluginVersion 0.11.1
```

- 只装缺的：把 `-Components` 收窄成实际缺的那几项，别无条件重装。
- 插件装进**每一个** dsh profile（`~/.dsh/profiles/*`）。web 与 desktop 是两个独立 profile，只装一个另一边看不到。
- 装完插件**必须重启宿主**才生效（桌面端只读一次 profile）。若当前会话已经能看到 `ecs_*` 工具，说明已生效，不必重启。
- 读 `plugin[].ok` 与 `plugin[].version` 确认，`tail` 有失败原因。

### 第 3 步 · 扫码拿凭证

```powershell
... login.ps1 -Action status    # ready / missing / pending
... login.ps1 -Action start     # 返回 login_url 与 pid，并自动打开浏览器
```

**只用 `login_url`，不要用 `url`：**

- `url` = CLI 生成的 OAuth authorize 地址。直接打开会落到"账号密码"表单页，**不是扫码页**。
- `login_url` = `https://account.aliyun.com/login/login.htm?oauth_callback=<url>`。**这才是扫码登录页**；扫完会沿 `oauth_callback` 回到授权，再回调到 CLI 的 `127.0.0.1:12345`。

`start` 已经在默认浏览器里打开了 `login_url`。此时：

1. 告诉用户："浏览器已弹出阿里云扫码登录页，用手机阿里云 App 扫屏幕上的二维码，点确认。"
2. 浏览器没弹出（或用户在 App 内嵌环境里看不到），就把 `login_url` 交给 `present_files`，在预览面板里打开同一页让用户扫。
3. 每 3–5 秒轮询 `... login.ps1 -Action check`，直到 `state` 变 `ready`（通常 5–20 秒）。`pending` 继续等，`failed` 看 `error`。

关键细节：

- **只配置 workbench 正在用的那个 profile**（doctor 里的 `workbench_credentials.aliyun_profile`，通常是 `dsh`）。OAuth 成功后阿里云 CLI 会把"当前 profile"切到刚配置的那个，用临时 profile 会打乱用户配置。
- 同一时刻只能跑一个登录流程（`127.0.0.1:12345` 独占）。残留进程用 `-Action cancel`，或 `Get-Process aliyun | Stop-Process -Force`。
- 授权完成后若 `workbench_credentials.mode` 不是 `AliyunCLI` 或 `aliyun_profile` 对不上：
  ```powershell
  ... login.ps1 -Action bind -Profile dsh
  ```
  它只写"用哪个阿里云 profile"的映射，**不复制任何密钥**，且会先备份原文件。

### 第 4 步 · 找到实例并落锚点

```powershell
... connect.ps1 -Workspace "<工作区>" -Health
```

- 默认并发扫 6 个常用地域；知道地域就用 `-Region cn-shenzhen` 加速。
- 单台实例自动选定；多台会返回候选并提示，让用户点名后带 `-InstanceId <id> -Region <region>` 重跑。
- 成功后写入插件约定的项目锚点 `<工作区>/.dsh/workbench-ecs/instances.json`：
  ```json
  { "prod": { "instance_id": "i-xxx", "region": "cn-shenzhen", "name": "我的服务器", "user": "root" } }
  ```
  之后 Agent 可以把 `instance_id` 直接写成锚点名 `prod`，插件自行解析并补齐 region。
- `-Health` 走一段只读脚本（base64 投递到远端执行），返回 `facts`：HOST / USER / OS / KERNEL / CPU / MEM / DISK / UPTIME / LOADAVG / LISTEN_PORTS / DOCKER。

### 第 5 步 · 验证并交接

1. 会话里应出现 11 个工具：`ecs_find` `ecs_list` `ecs_exec` `ecs_log` `ecs_upload` `ecs_download` `ecs_diagnose` `ecs_deploy` `ecs_runbook` `ecs_snapshot` `ecs_session`。
2. 有工具就用 `ecs_list { region: "<region>" }` 自检；没有工具说明插件刚装还没重启宿主，明确告诉用户"重启一次即可，不用重装"。
3. 用一张表把结果交给用户：实例 ID、地域、系统、规格、磁盘、公网 IP、开放端口、状态。
4. 收尾必须说清两件事：
   - **当前授权身份是用户主账号**（权限等于控制台），生产环境建议换 RAM 子账号（见 `references/credentials.md`）；
   - **怎么撤销**：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份，插件立刻失去云权限。

## 只在"扫码"这一侧做文章

用户要求"除了扫码什么都不用做"。遇到障碍时，优先改造扫码侧，别让用户去敲命令：

| 情况 | 处理 |
|---|---|
| 浏览器已登录阿里云 | 不用做任何事，`check` 直接 ready（最常见） |
| 弹出的是账号密码页 | 用错链接了：改用 `login_url`（扫码页），别用 `url` |
| 浏览器没弹出来 | `present_files` 打开 `login_url`，让用户在预览面板里扫 |
| 桌面无浏览器 / 远程机器 | `start -WithQr` 生成二维码 PNG 后 `present_files`；同时告知：手机扫完会停在"无法访问 127.0.0.1"，需把地址栏链接复制回来。这是 OAuth 设计决定的兜底路径，尽量别用 |
| 手机没装阿里云 App | 只能账号密码登录；引导用户在**电脑浏览器**登录一次，之后长期免扫码 |

## 常见坑（先查这几条，别乱改配置）

- **工具突然消失** → 先怀疑 `peerDependencies` 版本门：宿主升级后不匹配时插件**静默不加载**，宿主不报错。
- **两个 profile** → web 与 desktop 各装一次；桌面端要退出重开。
- **CLI 会撒谎** → Workbench CLI 在远端超时时 JSON 报 `exit_code: 0`（进程实际 124），插件已修正为 `124 + timed_out`。直接调 CLI 时别信 0。
- **分页做不到** → 结果数正好等于 limit 时只给提示，不自动翻页。
- **别并发登录** → 端口 12345 冲突会静默失败。

更多见 `references/troubleshooting.md`。

## 参考资料

- `references/credentials.md` —— 凭证模式对比、RAM 最小权限策略、撤销与收敛
- `references/troubleshooting.md` —— 症状 → 原因 → 处置 排障表
- `references/tools.md` —— 11 个工具的参数要点与护栏语义（连上之后怎么干活）
