# Changelog

本项目的变更记录。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)。

## [0.2.1] - 2026-12-10

补上「长期凭证」这条路。0.2.0 默认走 OAuth，但实测 OAuth 的 STS 约 3 小时过期，
且阿里云 CLI **不会自动续期** —— 对长期挂着的 Agent 是硬伤。

### Added

- `references/credentials.md` 重写为两种方案的完整对照：OAuth 扫码（A）与专用 RAM 用户 + AK（B）。
  B 路线给出可直接执行的 `CreatePolicy` / `CreateUser` / `AttachPolicyToUser` / `CreateAccessKey`
  步骤、最小权限策略 JSON、四条验收（含两条必须被拒的负向测试）、轮换与三种粒度的撤销。
- `SKILL.md` 第 3 步改为「能免扫码就别扫」的判定表：按 `credential.source` 与
  `credential.state` 决定跳过、提前告知还是发起扫码。`expires_at = null` 视为长期凭证，
  不再打扰用户。

### Changed

- **更正一处错误说法**：此前文档称 OAuth 凭证「自动续期」。实测不会 —— STS 到期后
  CLI 只报 `ConfigurationError`，必须重新授权。README / SKILL.md / credentials.md 均已改正。
- 红线第 1 条与 README 安全模型改为「不要主账号 AK」，而非笼统的「不要 AK」：
  用户自建的专用 RAM 用户 AK 是受支持的长期方案。

### Verified

在真实账号上验证了最小权限策略确实生效：

- `ecs:DescribeInstances` 白名单内 → 正常返回；
- `ecs:DeleteInstance` → `Forbidden.RAM` / 403（策略未授予，符合预期）；
- 向未授权实例 `ecs:RunCommand` → `Forbidden.RAM` / 403（**资源级收窄确实生效**）；
- 授权实例上 `ecs_ops.py run` → 命令执行成功，exit 0。
- `workbench exec` 在收窄 AK 下 → `Forbidden.Unauthorized`（`ecs-workbench:LoginECSInstance`）。
  该动作**不支持资源级授权**：实例级 ARN 仍被拒，只有 `Resource: "*"` 才通过 ——
  而 `*` 等于允许登录账号内任意实例，最小权限作废。故 `doctor` 现在对长期 AK 把
  `preferred_transport` 报成 `aliyun`（云助手通道），Workbench 留给 OAuth 场景。

注：`DescribeInstances` 等查询接口不支持资源级授权，只能 `Resource: "*"`，
因此该 AK 能看到账号内实例的名称与 IP（但改不了任何一台）。这一步无法再收窄，已在文档中写明。

## [0.2.0] - 2026-12-10

目标是「任何人、任何 Agent、连上任何一台自己的阿里云 ECS」。这一版把三个硬依赖拆掉了：
只支持 Windows、必须有 Workbench CLI、必须有 dsh 插件。

### Added

- **`scripts/ecs_ops.py`**：唯一的跨平台核心（Python 3 标准库，无第三方依赖）。
  `doctor` / `fix` / `discover` / `run` / `connect` / `login` / `credential` 七个子命令，
  Windows / macOS / Linux 输出同一份 JSON。
- **Cloud Assistant 通道**：`aliyun ecs RunCommand` + `DescribeInvocationResults`。
  只要阿里云 CLI，就能在任何 OS 上对 Linux / Windows 实例执行命令，无需公网 IP。实测通过。
- **POSIX 入口**：`doctor.sh` / `login.sh` / `connect.sh` / `install.sh`，都是转发壳。
- **`remote-health.ps1`**：Windows 实例的只读体检，与 `remote-health.sh` 输出同样的 `KEY=VALUE`。
- **`references/portability.md`**：OS × Agent × 传输 × 凭证四维矩阵 + JSON 字段契约。
- **凭证梯度**：`env` → `profile` → `instance-role` → `none`，doctor 报 `credential.source`。
- **传输自动选择**：`transports` / `preferred_transport`，`connect --transport auto|aliyun|ssh`。
- **锚点路径自适应**：有 `~/.dsh` 写 `.dsh/workbench-ecs/instances.json`，否则写 `.agent/ecs-anchors.json`。

### Fixed

- **`doctor.ok` 不再要求 dsh**：原来 `dsh && workbench && aliyun` 三者齐备才算 ok，
  没有 dsh 的用户体检直接 false，Agent 会跑去装根本不需要的插件。现在拆成
  `core_ok`（能不能开工）与 `dsh_ok`（插件是否可用），两者独立。
- **凭证"假 ready"**：只看 `oauth_refresh_token` 存在就判 ready，STS 过期时依然报 ready，
  随后每个 API 调用失败。现在比较 `sts_expiration` 与当前时间，返回 `ready|expired|missing`。
- **PS 5.1 的 `Get-Date -UFormat %s` 时区偏移**：会多算一个时区（中国 +8h），
  导致刚刷新的凭证被判成过期。改用 `[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()`。
- **`profile configuration failed` 的真正原因**：阿里云 CLI 3.6 起要求 profile 有 `region_id`，
  缺了它**每个** API 都报这条误导性错误（Workbench 不需要，所以会出现"Workbench 能用、
  CLI 不能用"）。新增 `ecs_ops.py fix` 补地域，不必重新授权。
- **`DescribeInvocationResults` 参数名**：`RunCommand` 用 `--InstanceId.1`（数组），
  该接口用 `--InstanceId`（单值），写错只会得到"不是有效参数"。
- **`remote-health.sh` 的 MEM 行**把两个指标挤在一行，解析后 key 里带 `=`。改成一指标一行。

### Changed

- `SKILL.md` 重写为 Agent 无关：不再假设宿主有 `ecs_*` 工具、不再假设 Windows。
  红线新增「没有审批守卫的宿主必须自己先问用户」。
- README 兼容性从「Windows only」改为四维矩阵；删掉"凭证自动续期"这句不准确的说法。

## [0.1.0] - 2026-12-09

首个版本。把一次真实的「从零接通阿里云 ECS」过程固化成可复用技能。

### Added

- **技能本体 `aliyun-ecs-onboard`**
  - `SKILL.md`：五步流程、安全红线、「只在扫码侧做文章」决策表、常见坑清单
  - `scripts/doctor.ps1`：定位 dsh / workbench / aliyun 三件套，读插件版本，用真实 API 调用验证凭证
  - `scripts/install.ps1`：按需安装 Workbench CLI / 阿里云 CLI / 插件（装进每一个 dsh profile）
  - `scripts/login.ps1`：OAuth 扫码流（`status` / `start` / `check` / `cancel` / `bind`）
  - `scripts/connect.ps1`：跨地域发现实例、写入项目锚点、只读体检
  - `scripts/make_qr.py`：无浏览器环境的兜底二维码
  - `scripts/remote-health.sh`：远端只读体检脚本（base64 投递）
  - `references/credentials.md`：7 种凭证模式对比、RAM 最小权限策略、撤销路径
  - `references/troubleshooting.md`：症状 → 原因 → 处置 排障表
  - `references/tools.md`：11 个插件工具与护栏语义

- **仓库脚手架**
  - `install.ps1`：把 `skills/` 下的技能装进本地 skills 目录
  - `.github/workflows/validate.yml`：校验 frontmatter、PowerShell 语法、Python 语法
  - `examples/prompts.md`：真实提问示例与预期行为

### Fixed（这些都是实测踩出来的，不是设计时想到的）

- 授权链接直接打开会落到「账号密码」表单页，而非扫码页 —— 改为包一层
  `account.aliyun.com/login/login.htm?oauth_callback=<authorize url>`。
- `Start-Process` 在父环境同时存在 `HTTPS_PROXY` 与 `https_proxy` 时抛
  「字典已添加关键字」—— 改用 `System.Diagnostics.Process` + `ProcessStartInfo`，
  不触碰 `Environment` 字典。
- PowerShell 5.1 捕获原生命令输出按 OEM 代码页解码，中文实例名会打坏 JSON ——
  脚本入口强制 `[Console]::OutputEncoding = [Text.Encoding]::UTF8`。
- `workbench exec -c` 直传多行脚本会被当成多个参数（`unknown shorthand flag`）——
  改为 base64 单行投递，远端 `base64 -d | sh`。
- `aliyun configure` 在浏览器模式下若 stdin 有连接会卡在站点类型提问 ——
  写一个空行后立即关闭 stdin，等价于 `/dev/null` 行为。
- OAuth 成功会把阿里云 CLI 的 `current` profile 切到新配置的那个 ——
  文档明确「只配置 workbench 正在用的 profile」，避免打乱用户配置。

### Known limitations

- 仅支持 Windows（PowerShell 5.1 + 注册表 + ACL）。
- 仅支持 Linux 实例（Workbench CLI 限制）。
- 列表分页无法翻页：结果数等于 limit 时只提示。
- 手机端扫码会停在「无法访问 127.0.0.1」，属于 OAuth 回调地址设计的必然结果，
  兜底路径要求用户复制回回调地址。
