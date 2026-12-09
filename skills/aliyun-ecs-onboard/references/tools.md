# 11 个工具：连上之后怎么干活

插件把官方 Workbench CLI 包成 11 个原生工具。所有实例参数都可以写**锚点名**（如 `prod`），插件会解析成真实 `instance_id` 并补齐 region。

## 侦察

| 工具 | 用途 | 要点 |
|---|---|---|
| `ecs_find` | 跨地域检索实例（名称 / ID / 私网·公网 IP / 规格 / 标签） | 缺省并发扫 22 个公共地域；知道地域就指定，别让它全扫 |
| `ecs_list` | 列出指定地域实例，支持状态 / 标签 / 规格 / 名称过滤 | 分页有已知上限，过滤条件越窄越好 |

## 执行

| 工具 | 用途 | 要点 |
|---|---|---|
| `ecs_exec` | 远端执行命令 | `script` 走 base64 投递落盘再执行：中文、`$`、反引号、heredoc **零转义**；`read_only: true` 在执行前拦写操作；`detach` 起长任务返回 `job_id`；`instance_ids` 可批处理 |
| `ecs_log` | 按字节游标续读远端文件 | 只读；适合追日志，别用 `ecs_exec tail -f` |
| `ecs_upload` | 上传文件或整个目录 | 走 OSS 中转；`local_dir` 打包 + sha256 校验；瞬时失败自动重试 |
| `ecs_download` | 下载文件到本地 | 同上 |

## 体检与发布

| 工具 | 用途 | 要点 |
|---|---|---|
| `ecs_diagnose` | 一键只读体检（主机 / 磁盘 / 内存 / 端口 / 容器） | 默认开只读护栏，作为"动服务器前先看一眼"的起手式 |
| `ecs_deploy` | 受控发布 / 多步编排 | `steps` 串起「上传 → 执行 → 断言 → 读日志」；`assert` 会明确指出哪条断言失败、期望什么、实际什么；先 `dry_run` 预演；失败用 `from_step` 续跑 |
| `ecs_runbook` | 跑书的只读清点与静态校验 | runbook 是纯数据：`.dsh/workbench-ecs/runbooks/*.json`，机制在插件、内容在仓库，可 review 可版本化 |
| `ecs_snapshot` | 发布快照 | `create` 动手前采只读快照（主机信息 / docker images / ps / 端口 / 文件指纹）到 `.dsh/workbench-ecs/snapshots/`；`diff` / `against` 做动手后核对。**改配置或发版前先采一份** |
| `ecs_session` | 伪会话管理 | `session_id` 让 `cd` / `export` 跨调用继承；`detach` 的长任务用它找回上下文 |

## 护栏语义（别试图绕过）

- **破坏性命令 fail closed**：`rm -rf`、`shutdown`、`reboot`、`mkfs`、`dd`、`iptables -F/-X` 等走审批服务，拿不到 `allowed-once` 一律拒绝。无人值守会话里会被直接拒——这是保护。
- **只读护栏**：`read_only: true` 会在执行前拦下重定向、`rm`/`mv`/`chmod`、`docker`/`systemctl` 变更类操作。
- **拒绝分四种情形**：无审批服务 / 策略 never / 用户拒绝 / 无应答。看清是哪一种再决定下一步，别一律当成"插件坏了"。
- **超时语义**：远端超时统一结算为 `exit_code: 124`，不再谎报 0（0.7.0+ 修复）。

## 一条稳妥的改动机器流程

1. `ecs_diagnose` —— 先看现状；
2. `ecs_snapshot create` —— 留回滚点；
3. `ecs_deploy` + `dry_run: true` —— 预演步骤；
4. `ecs_deploy` 正式跑，带 `assert`；
5. `ecs_snapshot diff` —— 核对实际改动是否等于预期；
6. 需要的话 `ecs_log` 追日志确认服务真的起来了。
