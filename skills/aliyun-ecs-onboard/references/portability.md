# 可移植性：OS × Agent × 传输 × 凭证

这个技能的目标是「任何人、用任何 Agent、连上任何一台自己的阿里云 ECS」。
四个维度相互独立，任意组合都应该能跑：

```
开发机 OS  ×  宿主 Agent  ×  传输通道  ×  凭证来源
Windows        WorkBuddy      Cloud Assistant    OAuth 扫码
macOS          dsh 插件       Workbench CLI      RAM 角色
Linux          Claude Code    SSH                环境变量 AK/STS
               Cursor / Cline
               豆包本地任务模式
               裸 shell Agent
```

## 一、传输通道：决定"怎么在远端执行"

| 通道 | 依赖 | 覆盖 | 何时用 |
|---|---|---|---|
| **Cloud Assistant**（`aliyun ecs RunCommand`） | 只要阿里云 CLI | 任何开发机 OS；Linux + Windows 实例；无需公网 IP | **默认通道**。`ecs_ops.py` 走这条 |
| **Workbench CLI** | Windows 开发机 + 官方客户端 | 仅 Linux 实例 | Windows 上已装 Workbench，想要更长的交互式会话 |
| **SSH** | 本机 `ssh` + 目标可达 + 密钥 | 任何 OS、任何实例 | 人工运维、Cloud Assistant 未安装的机器（`--transport ssh`） |

要点：

- Cloud Assistant 需要实例里装了云助手 Agent（阿里云官方镜像默认预装；早期自建镜像可能没有，`--transport ssh` 兜底）。
- **Workbench CLI 只能连 Linux 实例。** 目标机是 Windows 时不要尝试，直接用 Cloud Assistant。
- 三个通道共用同一套 JSON 输出，Agent 不需要为通道写不同分支。

## 二、凭证梯度：决定"凭证从哪来"

`ecs_ops.py doctor` 按顺序探测，第一个命中的就是 `credential.source`：

| 顺序 | 来源 | 判定 | 说明 |
|---|---|---|---|
| 1 | `env` | `ALIBABA_CLOUD_ACCESS_KEY_ID` + `..._SECRET` 存在 | CI / 服务器上最常见。**不要**把 AK 写进仓库或对话 |
| 2 | `profile` | `~/.aliyun/config.json` 的 current profile 有料且未过期 | 支持 OAuth / AK / STS / RamRoleArn 四种模式 |
| 3 | `instance-role` | `100.100.100.200` 元数据可读到 RAM 角色 | 只有 Agent 本身跑在 ECS 上时才成立 |
| 4 | `none` | 以上都没有 | 走 `login --action start` 扫码 |

三个必查的坑：

1. **过期 ≠ 可用。** 有 `oauth_refresh_token` 不等于凭证有效，STS 有自己的 `sts_expiration`。`credential.state` 为 `expired` 时第一次 API 调用就会失败。
2. **profile 缺 `region_id` 会让所有调用报 `profile configuration failed`。** 阿里云 CLI 3.6 起需要它；Workbench 不需要，所以"Workbench 能用、CLI 不能用"很常见。用 `ecs_ops.py fix --region <地域>` 补，不要重新授权。
3. **`aliyun configure list` 的 `Valid` 列不可信**，唯一可信判据是真实 API 调用的结果（`credential_probe.ok`）。

## 三、宿主 Agent：决定"装到哪、怎么被触发"

技能本体就是 `SKILL.md`（YAML frontmatter + Markdown）。任何能读文件、能执行 shell 的宿主都能用。

| 宿主 | 安装位置 | 备注 |
|---|---|---|
| WorkBuddy | `~/.workbuddy/skills/aliyun-ecs-onboard/` | 仓库根 `install.ps1` 的默认目标之一（自动探测） |
| DSH | `<workspace>/.dsh/skills/aliyun-ecs-onboard/` | 项目级。另可选装 `dsh-workbench-ecs` 插件获得 11 个 `ecs_*` 工具 |
| 豆包（本地任务模式） | `%LOCALAPPDATA%\Doubao\User Data\Default\.doubao\agent_mode\workspace\.skills\` | **不是 `.user_skills`**；路径随客户端版本变化，装完用 `hosts` 复核 |
| Codex CLI | `~/.codex/skills/` 与 `~/.agents/skills/` | 两处都扫；项目级 `.agents/skills/`；指令文件 `~/.codex/AGENTS.md` |
| Claude Code | `~/.claude/skills/aliyun-ecs-onboard/` | 目录名必须等于 frontmatter 的 `name` |
| Antigravity | `<workspace>/.agents/skills/aliyun-ecs-onboard/` | **无全局技能目录**；全局用 `~/.gemini/AGENTS.md` 指路 |
| Cursor / Cline | 无原生技能机制 | 把 `SKILL.md` 作为 rule 引入，或让 Agent 直接读这个文件 |
| 裸 shell Agent | 任意目录 | 直接 `python3 scripts/ecs_ops.py doctor`，或用单文件 `dist/cms.py` |

完整差异（含沙箱、审批、实测状态）见 [`hosts.md`](hosts.md)。驱动这张表的是
`ecs_ops.py hosts` 的探测结果，不是记忆。

**没必要安装的理由**：只拿到仓库 URL 时，直接下载 `dist/cms.py` 单文件运行，当次即可连上，
不需要任何技能目录。安装只解决"以后不用再贴 URL"。

硬性前提（缺一不可）：

1. 能执行本地命令（不是纯聊天窗口）。
2. 能读写本机文件（要写锚点、读 `~/.aliyun/config.json`）。
3. 交互式授权时能打开浏览器**或**把 `login_url` / `qr_path` 交给用户。

**没有审批守卫的宿主**（豆包、裸 CLI Agent）少了 dsh 插件的 `fail closed` 保护，
破坏性命令必须由 Agent 自己先问用户 —— 见 `SKILL.md` 红线第 4 条。
**Codex 默认沙箱禁网且禁写 home**，凭证无法持久化，当次可用但第二天要重扫 —— 见 `hosts.md`。

## 四、JSON 契约

所有入口只输出一行 JSON，字段名跨平台一致。

### `doctor`

```json
{
  "ok": true,
  "platform": { "os": "windows|darwin|linux", "impl": "portable|powershell" },
  "clients": { "aliyun": {"path": "...", "version": "..."}, "workbench": {"path": null}, "ssh": {"path": "..."} },
  "credential": {
    "source": "env|profile|instance-role|none",
    "state": "ready|expired|missing",
    "profile": "dsh",
    "expires_at": 1796890946,
    "expires_in_sec": 10676,
    "refreshable": true,
    "profile_region_missing": false,
    "env_keys_present": []
  },
  "transports": ["workbench", "aliyun", "ssh"],
  "preferred_transport": "workbench",
  "credential_probe": { "attempted": true, "ok": true, "region": "cn-shenzhen", "error": null },
  "anchor": { "path": "...", "exists": false },
  "workspace": "...",
  "hints": [],
  "errors": []
}
```

PowerShell 版额外提供 `core_ok`、`dsh_ok`、`aliyun_credentials`、`workbench_credentials`、`profiles`。

### `connect`

```json
{
  "ok": true,
  "transport": "aliyun|ssh",
  "scanned_regions": ["cn-shenzhen"],
  "instances": [{ "instance_id": "i-...", "region_id": "cn-shenzhen", "instance_name": "...", "status": "Running", "os_type": "linux", "private_ip": "...", "public_ip": "..." }],
  "chosen": { },
  "anchor": { "path": "...", "written": true, "key": "prod" },
  "health": { "ok": true, "status": "Success", "exit_code": 0, "stdout": "...", "facts": { "HOST": "...", "DISK_ROOT": "..." } },
  "errors": []
}
```

### `run`

```json
{ "ok": true, "transport": "aliyun", "invoke_id": "t-...", "status": "Success", "exit_code": 0, "stdout": "...", "error": "" }
```

## 五、已知限制（如实告知用户）

| 限制 | 影响 | 绕法 |
|---|---|---|
| Cloud Assistant 需要实例内有云助手 Agent | 极老的自建镜像可能没有 | `--transport ssh` |
| Workbench CLI 仅 Windows 客户端 | macOS / Linux 用户用不了它 | 默认走 Cloud Assistant，功能不丢 |
| 交互式登录需要浏览器或手机 | 纯 headless 环境无法完成 | 在别的设备扫码后贴回回调链接，或直接用环境变量 AK |
| 分页上限 | `DescribeInstances --PageSize 50` 之后不自动翻页 | 收窄地域或加过滤条件 |
| POSIX 端依赖 `python3` | 极简容器可能没有 | 装 python3；Windows 无 python 时退回 `.ps1` |
