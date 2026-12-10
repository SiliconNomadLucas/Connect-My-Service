# 凭证：模式、权限与撤销

两种可选方案，按「打扰次数」和「安全边界」权衡：

| 方案 | 用户动手 | 有效期 | 凭据在磁盘 | 适合 |
|---|---|---|---|---|
| **A. OAuth 扫码**（默认） | 一次扫码；到期再扫 | STS 约 **3 小时** | refresh token + STS | 临时连一次、借用他人机器、不想在机器上留长期密钥 |
| **B. 专用 RAM 用户 + AK** | 配置一次，之后永久免打扰 | 不过期 | 长期 AccessKey 明文 | 长期挂着的 Agent、自动化、CI、无人值守 |

先用 A 跑通，觉得被打断烦了再升到 B。**不要一开始就上 B**：先确认这台机器值得放长期密钥。

> ⚠️ 更正一个流传很广的说法：**阿里云 CLI 不会替你自动续期 OAuth 的 STS。**
> 实测：STS 到期后 CLI 只报 `ConfigurationError` / `profile configuration failed`，
> 不会自己拿 refresh token 换新 STS（Workbench 客户端才会）。所以方案 A 每约 3 小时必须重新授权一次。

---

# 方案 B：长期凭证（免扫码、不过期）

## 原则

1. **绝不用主账号 AK。** 主账号 AK 等于整个账号，泄露就是全丢。
2. **必须新建专用 RAM 用户**，只开程序访问，不开控制台登录。
3. **策略收窄到具体实例 ARN**，不是 `Resource: "*"`。
4. **密钥只写进配置文件，不进仓库、不进对话、不进命令行参数**（argv 会被 `ps` / 历史记录看到）。

## 步骤 1：建策略

RAM 控制台 → 权限策略 → 创建策略（脚本编辑），或直接 CLI：

```bash
aliyun ram CreatePolicy \
  --PolicyName "AgentEcsOps" \
  --Description "Least privilege for an agent to discover and run commands on one ECS instance" \
  --PolicyDocument "$(cat agent-ecs-ops.json)"
```

`agent-ecs-ops.json`（把 `<地域>` / `<实例ID>` 换成你自己的）：

```json
{
  "Version": "1",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["ecs:DescribeRegions"],
      "Resource": ["*"]
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecs:DescribeInstances",
        "ecs:DescribeInstanceStatus",
        "ecs:DescribeCloudAssistantStatus"
      ],
      "Resource": ["*"]
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecs:RunCommand",
        "ecs:DescribeInvocationResults",
        "ecs:DescribeInvocations",
        "ecs:StopInvocation"
      ],
      "Resource": ["acs:ecs:<地域>:*:instance/<实例ID>"]
    }
  ]
}
```

**为什么第一条是 `*`**：`ecs:DescribeInstances` 等查询接口**不支持资源级授权**，只能 `*`。这是阿里云 API 的限制，不是偷懒。代价是：拿到这把 AK 的一方能看到账号内所有实例的名称与 IP（但**改不了**任何一台）。

**为什么第三条能收窄**：`RunCommand` / `DescribeInvocationResults` 支持实例级资源。实测向未授权实例下发命令返回：

```json
{"error_code":"Forbidden.RAM","status_code":403,"message":"User not authorized to operate on the specified resource..."}
```

## 步骤 2：建用户并绑定

```bash
aliyun ram CreateUser --UserName "ecs-agent-ops" --DisplayName "Agent ECS Ops" \
  --Comments "Long-lived credential for agent skill; scoped to one instance"

aliyun ram AttachPolicyToUser --PolicyType Custom \
  --PolicyName "AgentEcsOps" --UserName "ecs-agent-ops"
```

`CreateUser` 默认不开控制台登录，正合适。

## 步骤 3：签发 AK 并写入配置

```bash
aliyun ram CreateAccessKey --UserName "ecs-agent-ops"
```

**Secret 只显示这一次。** 立刻用交互式命令写入（不要用 `--access-key-secret` 参数，会进 shell 历史）：

```bash
aliyun configure --mode AK --profile ecs-ops
# 依次输入 AccessKeyId / AccessKeySecret / 默认地域（如 cn-shenzhen）
```

或者把友好名设为默认，之后所有命令自动用它：

```bash
aliyun configure switch -p ecs-ops
```

**想让密钥完全不落盘**（CI / 容器）：改用环境变量，技能会识别为 `credential.source = env`。

```bash
export ALIBABA_CLOUD_ACCESS_KEY_ID="LTAI..."
export ALIBABA_CLOUD_ACCESS_KEY_SECRET="..."
export ALIBABA_CLOUD_REGION_ID="cn-shenzhen"
```

## 步骤 4：验收（四条都要过）

```bash
# 1. 能查（白名单内）
aliyun ecs DescribeInstances --profile ecs-ops --RegionId <地域>

# 2. 能执行（走 Cloud Assistant，不需要公网 IP）
python3 ecs_ops.py run --profile ecs-ops --instance <id> --region <地域> --command "hostname; id -un"

# 3. 改不了（必须被拒）
aliyun ecs DeleteInstance --profile ecs-ops --RegionId <地域> --InstanceId <id>
#   期望：Forbidden.RAM / 403

# 4. 碰不到别的机器（必须被拒）
aliyun ecs RunCommand --profile ecs-ops --RegionId <地域> --InstanceId.1 i-other --Type RunShellScript \
  --CommandContent "$(printf 'true' | base64)" --ContentEncoding Base64
#   期望：Forbidden.RAM / 403
```

第 3、4 条**必须是拒绝**。如果通过了，说明策略写宽了（大概率 `Resource` 还留着 `*`），回去改。

## 方案 B 的一个硬限制：Workbench 通道用不了

`workbench exec` 的登录动作是 `ecs-workbench:LoginECSInstance`，**这个动作不支持资源级授权**。实测过：

| 策略写法 | `workbench exec` 结果 |
|---|---|
| `Resource: ["acs:ecs-workbench:<地域>:*:instance/<id>"]` | 403 `Forbidden.Unauthorized` |
| `Resource: ["*"]` | 成功 |

也就是说，想让 Workbench 通道长期可用，就得给它 `*` —— 那等于允许这把 AK 登录账号内**任意一台**实例，最小权限当场作废。**两者不可兼得。**

本技能的取舍：

- **方案 B（收窄 AK）默认走 Cloud Assistant 通道**（`aliyun ecs RunCommand`），能力完全够用：执行命令、读输出、传文件都支持，也不需要公网 IP。
- `doctor` 会据此把 `preferred_transport` 报成 `aliyun` 而不是 `workbench`（判据：`credential.expires_at = null`，即长期凭证）。
- 若你坚持要 Workbench 通道（例如依赖 dsh 插件的 `ecs_deploy` / `ecs_snapshot`），那就让 Workbench 继续用 OAuth profile（`workbench config` 里 `aliyun_profile` 指向 OAuth 那个），代价是每约 3 小时要重新授权一次。**两条通道可以并存**：技能走随时可用的云助手，插件走会过期的 Workbench。

## 步骤 5：让技能和 Workbench 各用各的（可选）

如果 `~/.workbench/config.json` 里 `aliyun_profile` 仍指向 OAuth profile，先看它现在指向谁：

```bash
cat ~/.workbench/config.json     # 注意：里面有 profile 名，没有密钥；不要贴到聊天里
```

- 想让插件也用长期凭证 → 把 `aliyun_profile` 改成 `ecs-ops`（**但 `ecs_deploy` / `ecs_exec` 会 403**，见上一节）。
- 想让插件保持可用 → 不动它，继续指向 OAuth profile；技能自己走云助手，互不影响。

改之前先备份：`cp ~/.workbench/config.json ~/.workbench/config.json.bak`。

## 轮换与撤销

**轮换**（建议每 90 天，或怀疑泄露时立刻做）：

```bash
aliyun ram CreateAccessKey --UserName "ecs-agent-ops"        # 新 AK
aliyun configure --mode AK --profile ecs-ops                 # 写入新值
# 验收通过后再删旧：
aliyun ram ListAccessKeys --UserName "ecs-agent-ops"
aliyun ram DeleteAccessKey --UserName "ecs-agent-ops" --AccessKeyId "<旧 AK ID>"
```

**立即断权**（三种粒度）：

| 动作 | 命令 | 效果 |
|---|---|---|
| 删 AK | `aliyun ram DeleteAccessKey --UserName ecs-agent-ops --AccessKeyId <id>` | 最精准，用户与策略保留 |
| 解绑策略 | `aliyun ram DetachPolicyFromUser --PolicyType Custom --PolicyName AgentEcsOps --UserName ecs-agent-ops` | 用户还在但什么都不能做 |
| 删用户 | `aliyun ram DeleteUser --UserName ecs-agent-ops` | 彻底清空，先删 AK 才能删用户 |

---

# 方案 A：OAuth 扫码

## Workbench CLI 的 7 种凭证模式

`workbench config --mode <mode>` 可交互配置，写进 `~/.workbench/config.json`（0600）。

| 模式 | 用法 | 适合 |
|---|---|---|
| `AliyunCLI` | 复用 `~/.aliyun/config.json` 里的某个 profile | **本技能默认**：本机已配好，插件直接借用 |
| `AK` | 静态 AccessKey | 临时调试 |
| `RamRoleArn` | STS AssumeRole | 生产首选：可随时收回、有独立审计 |
| `StsToken` | 手填临时凭证 | 短期 |
| `CredentialsCmd` | 外部命令输出凭证 | 已有密钥管理系统 |
| `CredentialsURI` | HTTP 端点取凭证 | 有凭证服务 |
| `EcsRamRole` | 从实例元数据取 STS | Agent 本身就跑在那台 ECS 上 |

`AliyunCLI` 的好处：插件不读取、不转发密钥，只调用本机命令。

## OAuth 的真实特性

好的一面：

- 用户不需要交出长期密钥，扫码即可；
- 磁盘上不落长期 AK（`~/.aliyun/config.json` 里是 refresh token + STS）；
- 撤销点集中：RAM 控制台移除 OAuth 应用身份，立刻失效。

必须如实说明的两点：

1. **STS 约 3 小时过期，CLI 不会自动续。** 到期后要重新授权（浏览器有登录态时会自动通过，用户通常不用动手）。
2. **OAuth 授的是登录者的身份。** 若用户是主账号，Agent 就等同主账号权限 —— 能建用户、能改计费、能删所有实例。

所以方案 A 适合"临时用一下"，不适合"长期挂着"。要长期挂，走方案 B。

## 撤销与重建（OAuth）

- **撤销**：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份。插件立刻失去云权限。
- **删某个 profile**：`aliyun configure delete -p <profile>`。
- **重建**：`login.sh -Action start`（或 `ecs_ops.py login --action start`）重走一次扫码。
- **注意**：OAuth 成功后 CLI 会把 `current` 切到刚配的 profile。别拿临时 profile 做实验，否则用户原有配置会被改掉。

## 本机凭证文件位置

| 路径 | 内容 | 要求 |
|---|---|---|
| `~/.aliyun/config.json` | 阿里云 CLI profiles：OAuth refresh token / STS / AK | 0600（Windows 靠用户目录 ACL） |
| `~/.workbench/config.json` | Workbench profile：模式 + 引用哪个阿里云 profile | 0600，`bind` 会备份后重写 |
| `~/.workbench/log/` | daemon 日志 | 排障用 |

**任何情况下都不要把这两个文件的内容贴进对话或提交进仓库。**
