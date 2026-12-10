# 排障表：症状 → 原因 → 处置

## 装在身上

**工具列表里没有 `ecs_*`**
1. 插件没装进当前 profile → `doctor.ps1` 看 `profiles[].plugin_installed`。
2. 装了但没重启宿主 → 桌面端只读一次 profile；退出重开。
3. 重启了还是没有 → 版本门：`peerDependencies` 与宿主不匹配时插件**静默不加载**，宿主不报错。降/升级插件版本，或对齐宿主版本。

**`install.ps1` 报 pnpm 失败**
`dsh plugin` 只是把参数转给 profile 目录里的 pnpm。看 `plugin[].tail`：
- 网络/registry 问题 → 重试，或 `-PluginVersion` 指定已发布版本；
- 权限问题 → profile 目录可写性。

**装完 web 端有、桌面端没有（或反过来）**
`~/.dsh/profiles/<name>` 是两套独立环境。`install.ps1` 默认装进每一个 profile；若手动装，两条命令都要执行。

**`workbench` 命令找不到**
装到 `%LOCALAPPDATA%\Programs\workbench` 或 `C:\Program Files\workbench`，不一定进 PATH。脚本内部按绝对路径解析，Agent 手动敲命令时用完整路径，或把目录加进 PATH 后重开终端。

## 凭证

**`aliyun configure list` 显示 Valid = Invalid，但功能正常**
不用管。该列依赖一次联网校验，代理/网络受限时会误报。**只信 `doctor.ps1 -ProbeCredential`** 的真实 API 调用结果。

**`credential_probe.ok = false`，error 里是 `failed to update OAuth tokens`**
多个地域并发请求时，OAuth 临时凭证刷新会互相抢写配置文件。指定单一 region 重试即可：
```powershell
... doctor.ps1 -ProbeCredential -Region cn-shenzhen
```

**授权页打开是账号密码表单，没有二维码**
用错了 URL。直接打开 `signin.aliyun.com/oauth2/v1/auth?...` 会落到表单页；应打开
`https://account.aliyun.com/login/login.htm?oauth_callback=<authorize url>`（即 `login.ps1` 返回的 `login_url`）。

**扫码后手机停在"无法访问 127.0.0.1"**
预期行为：OAuth 回调地址是本机 `127.0.0.1:12345`，手机上的 `127.0.0.1` 指向手机自己。
正确姿势是**在电脑浏览器里扫**（回调与 CLI 同机）。若只能在手机上扫，则复制地址栏里的完整
`http://127.0.0.1:12345/cli/callback?code=...`，改用：
```powershell
aliyun configure --mode OAuth --no-browser --profile dsh
# 按提示打开链接，登录后把完整回调地址粘回去
```

**登录流程卡住 / 反复 pending**
- 残留进程占着 12345：`Get-Process aliyun | Stop-Process -Force`，再 `login.ps1 -Action cancel` 后重来；
- 端口被别的程序占用：`netstat -ano | findstr 12345`；
- 用户实际没点"确认"：确认一次即可，不需要重扫。

**授权成功了但插件仍要求凭证**
`workbench` 还指着旧 profile：`login.ps1 -Action bind -Profile <名>`，再 `doctor.ps1 -ProbeCredential`。

## 连接与执行

**`ecs_find` / `list` 结果为空**
地域不对，或该账号在该地域确实没有实例。逐地域确认；`--region all` 不可用。

**结果数正好等于 limit，怀疑还有下一页**
已知缺陷：CLI `list` 不返回 `NextToken`，插件只能提示、不能自动翻页。用更细的过滤条件（名称/标签/规格）缩小结果集。

**远端命令超时但插件报成功 / 直接调 CLI 报 `exit_code: 0`**
CLI 的已知撒谎点（进程实际 124）。插件 0.7.0+ 已修正为 `exit_code: 124 + timed_out: true`；直接调 CLI 时务必自己看 `duration` 与 `stderr`。

**只连 Linux**
Workbench CLI 只支持 Linux 实例。Windows 实例请走其它通道（如云助手 RunCommand）。

**破坏性命令被拒**
审批守卫 `fail closed` 是特性。无人值守会话里 `rm -rf`、`reboot`、`dd`、`mkfs`、`iptables -F` 一律拒绝。
把这类动作写成 runbook（`.dsh/workbench-ecs/runbooks/*.json`），由用户显式批准一次后按步骤执行。

**上传失败**
报错分段：`本机 → OSS` 失败是网络/凭证问题；`OSS → 实例` 失败是实例侧网络或磁盘问题。按段落排查，别一上来就重装插件。

## 跨平台通道相关（不限于 Workbench）

**`profile configuration failed` / `ConfigurationError`，但凭证看起来没问题**
两个原因，按顺序查：

1. profile 缺 `region_id`。阿里云 CLI 3.6 起缺它会让**每一个** API 调用报这条错，错误信息完全误导人。修：`aliyun configure set --region cn-shenzhen`，或 `ecs_ops.py fix --region cn-shenzhen`。
2. STS 过期。`sts_expiration` 早于现在即失效。修：`ecs_ops.py login --action start`。

判断依据只有 `credential_probe.ok`，`configure list` 的 `Valid` 列不可信。

**`"--InstanceId.1" is not a valid parameter or flag`**
参数风格不统一：`RunCommand` 用 `--InstanceId.1`（数组式），`DescribeInvocationResults` 用 `--InstanceId`（单值）。换成后者。

**RunCommand 返回成功但输出是乱码**
`DescribeInvocationResults` 的 `Output` 是 base64。先 `base64 -d` 再读。Windows 实例同理。

**一直没有执行结果**
`InvocationStatus` 会经历 `Pending → Running → Success/Failed/Timeout`。轮询到终态为止；超时优先级：命令自身 `--Timeout`，客户端再加 45 秒余量。若状态一直是 `Pending`，先确认实例里云助手 Agent 在跑（`systemctl status aliyun.service`），没有就走 `--transport ssh`。

**Windows 实例连不上**
Workbench CLI 只支持 Linux。Windows 实例用 Cloud Assistant（`OSType=windows` 时会自动切 `RunPowerShellScript`）或 SSH。

**POSIX 端报 `需要 python3`**
`connect.sh` / `login.sh` / `doctor.sh` 都是 `ecs_ops.py` 的转发壳。装 `python3`，或用 `brew install python3`；Windows 上可退回 `.ps1` 实现。

**Skill 装好了但 Agent 不调用**
宿主没加载技能：确认目录名与 frontmatter 的 `name` 完全一致（都是 `aliyun-ecs-onboard`），然后**新开一个会话**。多数宿主只在会话启动时扫描技能目录。

## 卸载与回退

```powershell
dsh plugin --profile <name> remove dsh-workbench-ecs
```
锚点文件 `<工作区>/.dsh/workbench-ecs/instances.json` 与快照目录可保留，插件不在时它们只是普通 JSON。
