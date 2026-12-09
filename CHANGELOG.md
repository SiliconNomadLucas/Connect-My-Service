# Changelog

本项目的变更记录。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)。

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
