# 宿主矩阵：谁把技能放在哪，谁需要别的投递方式

一句话路径（`AGENT_START.md`）不依赖这张表；表的作用是**装成技能之后**能长期生效，
以及排障时知道该去哪里看。

**每行的"状态"都带来源。没有来源的行不许当结论用**——上一版 README 把豆包目录写成
`.user_skills`，就是因为写的时候没人验。

| 宿主 | 全局技能目录 | 项目级技能目录 | 指令文件 | 状态 |
|---|---|---|---|---|
| **WorkBuddy** | `~/.workbuddy/skills/<name>/SKILL.md` | `<ws>/.workbuddy/skills/` | — | ✅ 实测 2026-12-11 · 本机写入 + 会话内可加载 |
| **豆包**（本地任务模式） | `%LOCALAPPDATA%\Doubao\User Data\Default\.doubao\agent_mode\workspace\.skills\<name>\` | — | — | ✅ 实测 2026-12-11 · 本机 30+ 内置技能即在此目录，写入 18 文件成功 |
| **Codex CLI** | `~/.codex/skills/<name>/` 与 `~/.agents/skills/<name>/`（两处都扫） | `.agents/skills/` | `~/.codex/AGENTS.md`、`AGENTS.md` | 🟡 目录已验证（本机两处写入成功）· agent 触发未验证（本机是 Codex++ 图形客户端，无法命令行驱动） |
| **DSH** | 未发现全局目录 | `<ws>/.dsh/skills/<name>/SKILL.md` | — | 🟡 逆向得出：`dsh-mobile-plugin/lib/mobile/skill-store.js` 注明"宿主里的技能是工作区 `.dsh/skills/<name>/SKILL.md`"；本机无 dsh CLI，未运行时验证 |
| **Claude Code** | `~/.claude/skills/<name>/` | `.claude/skills/` | `~/.claude/CLAUDE.md`、`CLAUDE.md` | ⚪ 官方文档 · 本机未安装，未实测 |
| **Antigravity**（反重力） | 无文档化全局技能目录 | `.agents/skills/<name>/` | `AGENTS.md` / `GEMINI.md` / `.agents/rules/*.md`（需 frontmatter）、全局 `~/.gemini/AGENTS.md` | ⚪ 官方文档 · 本机未安装，未实测 |

图例：✅ 实测通过 · 🟡 部分验证 · ⚪ 仅文档依据。

---

## 一、按宿主安装

```bash
# 自动：写入所有"全局"技能目录，跳过项目级目录
python3 ecs_ops.py install-skill --host auto --source <skill 目录>

# 指定宿主
python3 ecs_ops.py install-skill --host workbuddy,doubao,codex --source <skill 目录>

# 项目级宿主（dsh / antigravity）必须指定工作区
python3 ecs_ops.py install-skill --host dsh --workspace "D:\my-project" --source <skill 目录>

# 完全手动
python3 ecs_ops.py install-skill --target "D:\some\skills" --source <skill 目录>
```

`--host auto` **只写全局目录**。项目级目录（`.dsh/skills`、`.agents/skills`）如果自动写入，
就会落在用户当时所在的目录里——包括本仓库，那不是任何人想要的结果。

装完**必须新开一个会话**：技能清单在会话开始时注入，当次不会热加载。这一条对
WorkBuddy、豆包、Codex、Claude 都成立。

---

## 二、项目级宿主的额外说明

### DSH

技能是按工作区生效的。要让某个项目用上：

```bash
python3 ecs_ops.py install-skill --host dsh --workspace "D:\projects\foo" --source <skill>
# -> D:\projects\foo\.dsh\skills\aliyun-ecs-onboard\SKILL.md
```

如果不想在项目里放文件，用 `AGENTS.md` 指路也行（形态 B）：

```md
需要操作阿里云 ECS 时，读 <skill 目录>/SKILL.md 并按其流程执行。
```

### Antigravity

官方没有文档化的全局技能目录，技能只按项目发现。所以两种做法：

1. 项目里放 `.agents/skills/aliyun-ecs-onboard/`（形态 A）；
2. 或者在 `~/.gemini/AGENTS.md` 写一行指路（形态 B，全局有效）：

```md
需要操作阿里云 ECS 时，读 <skill 目录>/SKILL.md 并按其流程执行。
```

注意 Antigravity 的 `.agents/rules/*.md` **需要 YAML frontmatter**，`AGENTS.md` 不需要——
别把指路文字写成 rule 文件，会因缺 frontmatter 被忽略。

---

## 三、沙箱与审批：决定"能不能长期免扫码"

这是六个宿主之间**最实质的差异**，比目录路径重要得多。

| 宿主 | 默认是否放行网络 | 能否写 `~/.aliyun/config.json` | 审批模型 | 对"第二天免扫码"的影响 |
|---|---|---|---|---|
| WorkBuddy | 是 | 是 | 工具有权限确认 | 不受影响 |
| 豆包 | 是 | 是 | **无审批守卫**，靠 SKILL.md 红线自律 | 不受影响 |
| Codex CLI | **否**（`workspace-write` 默认禁网） | **否**（禁写 home） | 逐次批准 | **当次能连，第二天要重扫**，除非放宽 sandbox 或改用环境变量 AK |
| DSH | 是 | 是 | 插件审批守卫（fail closed） | 不受影响 |
| Claude Code | 是 | 是 | 逐次批准 | 不受影响 |
| Antigravity | 未知 | 未知 | `permissions.allow` 白名单 | 未知 |

Codex 用户的两条出路：

```bash
# 1) 放宽一次（当次会话有效），代价是失去写入沙箱
codex --sandbox workspace-write --config sandbox_workspace_write.network_access=true

# 2) 更彻底：让凭证不落盘，用环境变量
#    ALIBABA_CLOUD_ACCESS_KEY_ID / ALIBABA_CLOUD_ACCESS_KEY_SECRET / ALIBABA_CLOUD_REGION_ID
```

技能侧不猜：`doctor` 的 `platform.home_writable` 为 `false` 时会明说
"凭证存不下来，下次仍需重新授权"，而不是假装配好了。

---

## 四、补测清单

还没实测、有环境时优先补的：

| 项 | 怎么算通过 |
|---|---|
| Claude Code 目录与触发 | `npm i -g @anthropic-ai/claude-code` 后装技能，新开会话说"连上我的服务器"，能跑到 `doctor` |
| Antigravity 项目级技能 | 新建工作区，`.agents/skills/` 放技能，确认 agent 能自动触发 |
| DSH 运行时加载 | 有 dsh CLI 的机器上装到 `<ws>/.dsh/skills/`，确认 `skills.list` 收进去 |
| Codex 沙箱两条路 | 分别在放宽沙箱 / 环境变量 AK 下跑完，确认 `home_writable` 与「第二天」的表现 |
