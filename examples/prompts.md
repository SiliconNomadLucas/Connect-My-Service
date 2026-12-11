# 示例提问与预期行为

用户不需要知道任何命令。下面这些说法都应该被正确接住。

## 0. 只给一个链接（不装技能，当次就通）

> 请使用 https://github.com/SiliconNomadLucas/Connect-My-Service 这个skill链接我的服务器

Agent 会读仓库根的 `AGENT_START.md`，下载 `dist/cms.py` 单文件执行：体检 → 扫码 → 找实例 → 体检表。
**不会** `git clone`、**不会**要求先安装、**不会**让你新开会话。你只做一件事：扫码确认。

反过来，下面这些回答都是错的，说明它没读到 `AGENT_START.md`：

- 「请先把仓库 clone 下来」
- 「我无法访问 GitHub / 我没有相应工具，所以做不到」
- 「技能已安装，请新开一个会话再试」

## 1. 第一次接入（技能已安装）

> 帮我连上我的服务器

Agent 会：体检 → 装缺的 → 弹出阿里云扫码页 → 等你扫 → 找实例 → 落锚点 → 体检 → 输出表格。

你看到的最后一段大致是：

| 项 | 值 |
|---|---|
| 实例 | i-xxxxxxxxxxxxxxxxx（我的服务器） |
| 地域 | 华南1（深圳） cn-shenzhen |
| 系统 | Alibaba Cloud Linux 3，内核 5.10，x86_64 |
| 规格 | ecs.e-c1m1.large（2 vCPU / 2 GB） |
| 磁盘 | 40 G，已用 4.6 G（13%） |
| 公网 IP | 47.x.x.x；私网 172.x.x.x |
| 状态 | Running，负载 0.00 |
| 开放端口 | 22 |

## 2. 我知道地域，想快点

> 帮我连上深圳那台机器

Agent 会带 `-Region cn-shenzhen` 只扫一个地域，省掉并发扫 22 个地域的时间。

## 3. 我已经装过插件了

> 帮我看看服务器磁盘

Agent 会先 `doctor.ps1 -ProbeCredential`；凭证有效就直接 `ecs_exec` 查磁盘，不重复安装、不重复授权。

## 4. 工具突然消失了

> 咦，怎么 ecs_ 工具都不见了

Agent 会想到 `peerDependencies` 版本门与「桌面端只读一次 profile」这两条，先确认插件版本与宿主版本，
再判断是重启还是降版本 —— 而不是让你重装整个环境。

## 5. 想发布

> 把这个项目发到服务器上跑起来

Agent 应该：`ecs_diagnose` 看现状 → `ecs_snapshot create` 留回滚点 → `ecs_upload` → `ecs_deploy` 带 `assert`
→ `ecs_snapshot diff` 核对 → `ecs_log` 确认服务起来。
涉及重启/删除时会停下来征求你同意（审批守卫 fail closed）。

## 6. 凭证过期了

> 昨天还好好的，今天连不上了

Agent 会跑 `doctor.ps1 -ProbeCredential`；探针失败就走 `login.ps1 -Action start` 重新扫码，
而不是让你去翻配置文件。

## 7. 我想收回权限

> 把 Agent 的云权限撤了

Agent 会告诉你路径：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份；
本机侧则 `aliyun configure delete -p dsh`。撤销后插件立刻失效，不需要卸载。

## 不该出现的回答

- ❌「请把你的 AccessKey 发给我」—— 永远不该出现，凭证只能扫码拿。
- ❌「你自己执行一下这几条命令」—— 除非用户明确说要手动，否则应由 Agent 自己跑。
- ❌「建议关闭审批守卫方便自动化」—— 护栏是特性，不是障碍。
