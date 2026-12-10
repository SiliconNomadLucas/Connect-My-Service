# 凭证：模式、权限与撤销

## Workbench CLI 的 7 种凭证模式

`workbench config --mode <mode>` 可交互配置，写进 `~/.workbench/config.json`（0600）。

| 模式 | 用法 | 适合 |
|---|---|---|
| `AliyunCLI` | 复用 `~/.aliyun/config.json` 里的某个 profile | **本技能采用**：OAuth 扫码后由阿里云 CLI 保管与自动续期 |
| `AK` | 静态 AccessKey | 临时调试，不推荐长期 |
| `RamRoleArn` | STS AssumeRole | 生产首选：可随时收回、有独立审计 |
| `StsToken` | 手填临时凭证 | 短期 |
| `CredentialsCmd` | 外部命令输出凭证 | 已有密钥管理系统 |
| `CredentialsURI` | HTTP 端点取凭证 | 有凭证服务 |
| `EcsRamRole` | 从实例元数据取 STS | Agent 本身就跑在那台 ECS 上 |

`AliyunCLI` 的好处：插件与 CLI 都不读取、不转发密钥，只调用本机 `workbench` 命令；OAuth 的临时凭证会自动续期，磁盘上不落长期 AK（`~/.aliyun/config.json` 里是 refresh token + STS）。

## 为什么优先 OAuth 而不是 AK

- 用户不需要交出长期密钥，扫码即可；
- 凭证可续期，不会因为 token 过期让"昨天还好好的工具"突然失败；
- 撤销点集中：RAM 控制台移除 OAuth 应用身份，立刻失效。

代价：OAuth 授的是**登录者的身份**。若用户是主账号，Agent 就等同主账号权限。这必须如实说明。

## 收敛到最小权限（推荐生产照做）

1. RAM 控制台新建专用 RAM 用户（如 `agent-ecs`），不开控制台登录，只给程序访问。
2. 授权策略收窄到具体实例 ARN（把 `<地域>` 和 `<实例ID>` 换成你自己的，别照抄）：

```json
{
  "Version": "1",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ecs:DescribeInstances",
        "ecs:DescribeInstanceStatus",
        "ecs:DescribeInstanceMonitorData",
        "ecs:RunCommand",
        "ecs:DescribeInvocationResults",
        "ecs:DescribeCloudAssistantStatus"
      ],
      "Resource": [
        "acs:ecs:<地域>:*:instance/<实例ID>"
      ]
    },
    {
      "Effect": "Allow",
      "Action": ["ecs:DescribeRegions"],
      "Resource": ["*"]
    }
  ]
}
```

3. 让 Workbench 用这个身份：

```powershell
workbench config --mode RamRoleArn     # 交互式：填 RAM 用户 AK + 目标角色 ARN
```

也可以保留 OAuth，但把 OAuth 应用换绑到这个 RAM 用户（RAM 控制台 → 集成管理 → OAuth 应用）。

> 收窄 `Resource` 是这一步的关键。只收窄 `Action`、`Resource` 仍写 `*`，等于没收敛。

## 撤销与重建

- **撤销 OAuth**：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份。插件立刻失去云权限。
- **本机清理某个 profile**：`aliyun configure delete -p <profile>`（会连同 token 一起删）。
- **重建**：`login.ps1 -Action start` 重走一次扫码即可；不需要动 workbench 配置。
- **注意**：OAuth 成功后阿里云 CLI 会把"当前 profile"切到刚配的那个。别用临时 profile 做实验，否则用户原有 profile 的 `current` 会被改掉。

## 本机凭证文件位置

| 路径 | 内容 | 要求 |
|---|---|---|
| `~/.aliyun/config.json` | 阿里云 CLI profiles，含 OAuth refresh token / STS | 0600，`bind` 步骤会收紧 ACL |
| `~/.workbench/config.json` | Workbench profile：模式 + 引用哪个阿里云 profile | 0600，`bind` 会备份后重写 |
| `~/.workbench/log/` | daemon 日志 | 排障用 |

任何情况下都不要把这两个文件的内容贴进对话。
