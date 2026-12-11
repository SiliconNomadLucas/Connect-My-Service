# 你只拿到了一个 URL —— 从这里开始

这份文件是写给 **Agent** 看的。用户大概只说了一句：

> 请使用 https://github.com/SiliconNomadLucas/Connect-My-Service 这个 skill 连接我的服务器

**你不需要先安装技能，也不需要用户做任何操作**（除了最后扫一次码）。按下面的顺序做，
能跑通一条就继续往下，不要回头问「要怎么安装」。

---

## 0. 四条铁律

1. **不要 `git clone`。** 干净的 Windows 机器通常没有 git，这是最常见的死路。
2. **不要问「帮我装一下技能？」。** 单文件入口就是为你准备的，下载即用。
3. **不要说「我没有某个工具所以做不到」。** `curl` / `Invoke-WebRequest` / `python` 三者任一即可。
4. **用户全程只做一个动作**：用手机阿里云 App 扫二维码并点确认。不要让他复制密钥、敲命令。

---

## 1. 取执行器（第一条成功就停）

**A. 有 Python（首选，Windows / macOS / Linux 通用）**

```bash
curl -fsSL https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.py -o /tmp/cms.py
python3 /tmp/cms.py doctor
```

Windows PowerShell 版：

```powershell
curl.exe -fsSL https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.py -o "$env:TEMP\cms.py"
python "$env:TEMP\cms.py" doctor
```

**B. 没有 curl，但有 PowerShell**

```powershell
powershell -NoProfile -c "irm https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.ps1 | iex"
```

**C. 没有 Python**

`dist/cms.ps1` 会自动回退到仓库里的 PowerShell 实现，命令同 B。回退模式支持
`doctor` / `login` / `connect` 三个动作，其余动作需要 Python。

**D. 宿主根本不能执行本地命令**（纯聊天窗口）
把 B 那一条命令原样交给用户，让他粘进 PowerShell 跑一次，然后把输出贴回来。

---

## 2. 五步流程（每个命令只输出一行 JSON，按字段判断）

```bash
python /tmp/cms.py doctor                      # 1. 体检
python /tmp/cms.py login --action start        # 2. 拿授权链接 + 二维码
python /tmp/cms.py login --action check        # 3. 轮询（3~5 秒一次）
python /tmp/cms.py connect --health            # 4. 找实例 + 落锚点 + 只读体检
```

判据：

| 字段 | 含义 |
|---|---|
| `credential.source` / `state` | `profile` + `expires_at: null` = 长期凭证，**跳过第 2 步** |
| `credential_probe.ok` | **唯一可信的凭证判据**，`aliyun configure list` 的 Valid 列会骗人 |
| `preferred_transport` | 照它选通道；长期 AK 时是 `aliyun`（云助手），不是 workbench |
| `platform.home_writable` | `false` = 沙箱禁写用户目录，凭证存不下来，**下次要重新授权** |
| `login --action start` 的 `qr_path` / `login_url` | 交给用户扫；`browser_opened: false` 不是失败 |

`login --action start` 之后告诉用户这一句就够了：

> 用手机阿里云 App 扫一下二维码（或打开 `login_url`）并点确认。

扫码后继续 `check`，`state` 变 `ready` 再 `connect`。

---

## 3. 常见死路（照这个走，不要临场发挥）

| 现象 | 处理 |
|---|---|
| `git` 不存在 | 正常。用第一步的 curl/python 路径，别装 git |
| `python3` 不存在但 `python` 有 | 用 `python`；Windows 上 `python3` 常常没有 |
| 下载 404 / 超时 | 检查代理；Codex 默认沙箱禁网，**请让用户批准一次网络访问** |
| `credential_probe.ok: false` 且 `profile_region_missing: true` | 跑 `fix --region <地域>`，不要重新授权 |
| `doctor` 说 `state: expired` | 直接 `login --action start`（浏览器有登录态通常自动通过） |
| `discover` 返回 0 台 | 先确认是不是**轻量应用服务器**（SWAS）——它不在 ECS 的 `DescribeInstances` 里，本技能不覆盖 |
| 127.0.0.1:12345 被占用 | `login --action cancel` 后再 `start`，技能会自动清理残留进程 |
| 用户想长期免扫码 | 不要解释 OAuth 原理，直接给 `references/credentials.md` 的专用 RAM 用户方案 |

---

## 4. 想装成技能（可选，不是前置条件）

用户以后不想每次都贴 URL 时：

```bash
python /tmp/cms.py install-skill --host auto    # 写入所有检测到的全局技能目录
```

装完**必须新开一个会话**——技能清单是会话开始时注入的，当次会话不会热加载。
宿主与目录对照见 [`references/hosts.md`](skills/aliyun-ecs-onboard/references/hosts.md)。

---

## 5. 交付给用户的东西

一张表 + 两句话：

- 实例 ID、地域、系统、规格、磁盘、IP、开放端口、状态（来自 `connect --health` 的 `facts`）
- 现在的身份是什么（OAuth = 用户本人主账号；RAM 用户 = 被收窄到哪台实例）
- 怎么撤销（OAuth：RAM 控制台 → 集成管理 → OAuth 应用 → `official-cli` → 移除身份；
  AK：`aliyun ram DeleteAccessKey`）
