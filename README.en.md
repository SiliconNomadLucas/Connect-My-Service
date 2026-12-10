# Connect My Service

> One sentence, and your agent owns your Alibaba Cloud ECS: install the plugin, install the CLIs, scan a QR code, find the box, run a health check — you scan once, that's it.

[![License: MIT](https://img.shields.io/badge/License-MIT-black.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-blue.svg)](#compatibility)

**English** · [中文](README.md)

---

## What this is

An **agent skill** that collapses "connect to my Alibaba Cloud ECS" from about twenty commands into one request:

> "Connect to my server."

The agent will: install the [`dsh-workbench-ecs`](https://github.com/nishuoyang/dsh-workbench-ecs) plugin → install the official Workbench CLI → install the Alibaba Cloud CLI → **authenticate via QR scan** → bind the credential → discover the instance across regions → write a project anchor → run a read-only health check → hand you a summary table.

The only thing you do is **scan a QR code with the Alibaba Cloud mobile app and tap confirm**. No password, no copy-pasting a link, no access keys, no instance IDs to remember.

If your desktop browser already has an Alibaba Cloud session, you don't even scan.

## Why not just follow the docs

Because the path has seven traps, each capable of burning half an hour:

| Trap | Symptom | Fix in this repo |
|---|---|---|
| Authorize URL shows a password form | You wanted QR login, got a username field | Wrap it: `account.aliyun.com/login/login.htm?oauth_callback=<authorize url>` is the QR page |
| `Start-Process` crashes | "An item with the same key has already been added: HTTPS_PROXY" | Use `ProcessStartInfo` and never touch the environment dictionary |
| Non-ASCII instance names break JSON | PowerShell decodes native output as the OEM codepage | Force `[Console]::OutputEncoding = UTF8` at script start |
| Multi-line scripts never arrive | `workbench exec -c` rejects them with an unknown flag | Ship the script as base64, decode remotely with `base64 -d \| sh` |
| A throwaway profile steals `current` | Your working profile gets switched away | Only ever configure the profile Workbench is already bound to |
| CLI lies about timeouts | JSON says `exit_code: 0`, the process actually exited 124 | Fixed in plugin 0.7.0+; flagged in the docs |
| Plugin silently does not load | Tools vanish, host reports nothing | Documented `peerDependencies` gate — first entry in the troubleshooting table |

None of this is speculation; all of it was hit and fixed on a real machine.

## Quick start

**Requirements**: Windows 10/11, PowerShell 5.1+, an Alibaba Cloud account with the mobile app installed, and a **Linux** instance (Workbench CLI is Linux-only). No admin rights needed.

```powershell
git clone https://github.com/SiliconNomadLucas/Connect-My-Service.git connect-my-service
cd connect-my-service
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

Then start a **new session** so the skill is picked up, and say:

```
connect to my server
what's the state of my box
tail the last 100 lines of nginx
install docker on it
```

## What it does

| Step | Script | Notes |
|---|---|---|
| 1. Probe | `doctor.ps1` | Locates the three binaries, reads plugin versions, proves the credential with a **real API call** |
| 2. Install | `install.ps1` | Installs only what is missing, into every dsh profile |
| 3. Authenticate | `login.ps1` | Starts OAuth, captures the authorize URL, opens the QR page, polls until the token lands |
| 4. Connect | `connect.ps1` | Discovers instances, writes the anchor, runs the read-only health check |
| 5. Hand over | — | Confirms the 11 tools and prints an instance summary |

Every script emits **a single line of JSON**, so the agent parses fields instead of guessing from prose. That is what makes the automation survive.

### The project anchor

```json
{ "prod": { "instance_id": "i-xxxxxxxxxxxxxxxxx", "region": "cn-shenzhen", "name": "my server", "user": "root" } }
```

Written to `<workspace>/.dsh/workbench-ecs/instances.json`. Afterwards the agent can pass `prod` wherever an instance ID is expected and the plugin resolves it — no re-asking in the next session.

## Security posture

- **Never asks for access keys.** Credentials come from an OAuth scan or your existing RAM role.
- **Never echoes credentials.** No token dumps, no config file pasting.
- **Destructive commands fail closed.** `rm -rf`, `reboot`, `mkfs`, `dd` require an explicit approval; in unattended sessions they are simply refused. Put those operations in a runbook.
- **Read-only guard**: `read_only: true` blocks writes before execution; `ecs_diagnose` enables it by default.

⚠️ OAuth grants **the identity you log in with**. On a primary account, the agent inherits console-level power. For long-term production use, narrow it to a RAM user scoped to specific instance ARNs — the policy template is in [`references/credentials.md`](skills/aliyun-ecs-onboard/references/credentials.md).

**To revoke**: RAM console → Integration Management → OAuth apps → `official-cli` → remove identity.

## Compatibility

- **Windows only** — the scripts are PowerShell 5.1 and touch the registry and file ACLs.
- **Linux instances only** — a Workbench CLI limitation.
- Couples to CLI output formats: a Workbench CLI upgrade can invalidate the plugin's workarounds.
- Pagination is capped: when the result count equals the limit you get a hint, not a second page.

## License

[MIT](LICENSE)
