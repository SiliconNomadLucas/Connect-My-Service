#!/usr/bin/env python3
"""ecs_ops.py - portable core for the aliyun-ecs-onboard skill.

One implementation, Python 3 standard library only, identical JSON contract on
Windows / macOS / Linux. Every subcommand prints exactly one line of JSON.

Subcommands:
  doctor      probe the machine: CLIs, credential ladder, transports, anchor
  discover    list ECS instances across regions and pick one
  run         run a command on an instance (Cloud Assistant, no Workbench needed)
  connect     discover + write the project anchor + optional read-only health check
  credential  print only the credential block

Transport notes:
  * aliyun  - `aliyun ecs RunCommand` + `DescribeInvocationResults`. Works from any
              OS, reaches Linux and Windows instances, needs no public IP.
  * ssh     - fallback for interactive use; requires keys and reachability.
  * workbench - Windows-only client, handled by connect.ps1, not here.
"""

import argparse
import base64
import json
import os
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import webbrowser
import zipfile
from pathlib import Path

VERSION = "1.2.0"
BUILD = "source"  # tools/build_single.py rewrites this with the source digest

# Payload files normally live next to this script. dist/cms.py embeds their text
# here so a single downloaded file can run with no checkout at all.
_EMBEDDED = {}

SKILL_NAME = "aliyun-ecs-onboard"

ENV_KEYS = (
    "ALIBABA_CLOUD_ACCESS_KEY_ID",
    "ALIBABA_CLOUD_ACCESS_KEY_SECRET",
    "ALIBABA_CLOUD_SECURITY_TOKEN",
    "ALICLOUD_ACCESS_KEY",
    "ALICLOUD_SECRET_KEY",
    "ALIYUN_ACCESS_KEY_ID",
    "ALIYUN_ACCESS_KEY_SECRET",
)

DEFAULT_REGIONS = [
    "cn-hangzhou", "cn-shanghai", "cn-shenzhen", "cn-beijing",
    "cn-zhangjiakou", "cn-chengdu", "cn-guangzhou", "cn-hongkong",
]

FINISHED = {"Success", "Failed", "Timeout", "Stopped"}


# ---------------------------------------------------------------- output -----
def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def fail(msg, **extra):
    out = {"ok": False, "error": msg}
    out.update(extra)
    emit(out)
    return 0


# ------------------------------------------------------------- discovery -----
def find_exe(names, candidates=()):
    for n in names:
        p = shutil.which(n)
        if p:
            return p
    for c in candidates:
        if c and Path(c).is_file():
            return str(c)
    return None


def find_aliyun():
    local = os.environ.get("LOCALAPPDATA", "")
    pf = os.environ.get("ProgramFiles", "")
    cands = [
        os.path.join(local, "Programs", "aliyun", "aliyun.exe") if local else "",
        os.path.join(local, "Programs", "aliyun", "aliyun") if local else "",
        os.path.join(pf, "aliyun", "aliyun.exe") if pf else "",
        "/usr/local/bin/aliyun",
        "/opt/homebrew/bin/aliyun",
        str(Path.home() / "bin" / "aliyun"),
    ]
    return find_exe(["aliyun", "aliyun.exe"], cands)


def find_workbench():
    local = os.environ.get("LOCALAPPDATA", "")
    cands = [
        os.path.join(local, "Programs", "workbench", "workbench.exe") if local else "",
        os.path.join(os.environ.get("ProgramFiles", ""), "workbench", "workbench.exe"),
        r"C:\Program Files\workbench\workbench.exe",
    ]
    return find_exe(["workbench", "workbench.exe"], cands)


def load_payload(name):
    """Return a bundled text payload: embedded copy first, sibling file second."""
    if name in _EMBEDDED:
        return _EMBEDDED[name]
    p = Path(__file__).with_name(name)
    if p.is_file():
        try:
            return p.read_text(encoding="utf-8")
        except OSError:
            return None
    return None


def detect_runtimes():
    """What can actually run things here. Agents must pick by observation, not assumption."""
    names = ("python3", "python", "py", "powershell", "pwsh", "bash", "sh", "curl", "git")
    found = {}
    for n in names:
        found[n] = shutil.which(n)
    found["current"] = {
        "executable": sys.executable,
        "version": platform.python_version(),
        "impl": "single-file" if _EMBEDDED else "source",
    }
    return found


def home_writable():
    """Sandbox probe: a read-only host cannot persist credentials, so tell the user."""
    probe_dir = Path.home() / ".aliyun-ecs-onboard"
    try:
        probe_dir.mkdir(parents=True, exist_ok=True)
        f = probe_dir / ".write-probe"
        f.write_text("ok", encoding="utf-8")
        f.unlink()
        return True, None
    except OSError as exc:
        return False, str(exc)[:200]


def detect_hosts(workspace):
    """Which agent hosts are installed, and where each one loads skills from.

    Verified paths (2026-12):
      workbuddy   ~/.workbuddy/skills                      global
      doubao      %LOCALAPPDATA%/Doubao/.../workspace/.skills  global (version-dependent)
      codex       ~/.codex/skills + ~/.agents/skills        global
      claude      ~/.claude/skills                          global
      dsh         <workspace>/.dsh/skills                   project-only
      antigravity <workspace>/.agents/skills                project-only
    """
    home = Path.home()
    ws = Path(workspace).resolve()
    out = []

    def add(host, scope, path, note=None, supported=True):
        p = Path(path)
        out.append({
            "host": host,
            "scope": scope,
            "path": str(p),
            "exists": p.is_dir(),
            "skill_supported": supported,
            "note": note,
        })

    if (home / ".workbuddy").is_dir():
        add("workbuddy", "global", home / ".workbuddy" / "skills")
    local = os.environ.get("LOCALAPPDATA") or ""
    if local and (Path(local) / "Doubao").is_dir():
        add("doubao", "global",
            Path(local) / "Doubao" / "User Data" / "Default" / ".doubao"
            / "agent_mode" / "workspace" / ".skills",
            note="路径随豆包客户端版本变化，未命中时用 --target 指定")
    if (home / ".codex").is_dir():
        add("codex", "global", home / ".codex" / "skills")
        add("codex", "global", home / ".agents" / "skills",
            note="agent-skills 标准路径，Codex 同样扫描")
    if (home / ".claude").is_dir():
        add("claude", "global", home / ".claude" / "skills")
    if (home / ".dsh").is_dir() or (ws / ".dsh").is_dir():
        add("dsh", "project", ws / ".dsh" / "skills",
            note="DSH 技能为工作区级：<workspace>/.dsh/skills/<name>/SKILL.md")
    if (ws / ".agents").is_dir() or (home / ".gemini").is_dir() or (ws / "AGENTS.md").is_file():
        add("antigravity", "project", ws / ".agents" / "skills",
            note="Antigravity 技能仅项目级；全局用法见 ~/.gemini/AGENTS.md 指引")
    return out


def run_cli(argv, timeout=120):
    """Run a CLI, capture text. Returns (returncode, stdout, stderr)."""
    try:
        p = subprocess.run(
            argv, capture_output=True, timeout=timeout,
            encoding="utf-8", errors="replace",
        )
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return 124, "", "timeout after %ss" % timeout
    except OSError as exc:
        return 127, "", str(exc)


def load_json(text):
    text = (text or "").strip()
    if not text:
        return None
    try:
        return json.loads(text)
    except ValueError:
        start = text.find("{")
        end = text.rfind("}")
        if start >= 0 and end > start:
            try:
                return json.loads(text[start:end + 1])
            except ValueError:
                return None
    return None


def aliyun_json(argv, timeout=120):
    code, out, err = run_cli(argv, timeout=timeout)
    data = load_json(out)
    if code != 0 or data is None:
        detail = (out or err or "").strip()
        if detail:
            parsed = load_json(detail)
            if isinstance(parsed, dict):
                detail = parsed.get("message") or parsed.get("Code") or detail
        return None, (detail[:400] or "exit code %s" % code)
    return data, None


# ------------------------------------------------------------ credentials -----
def config_path():
    return Path.home() / ".aliyun" / "config.json"


def read_aliyun_config():
    p = config_path()
    if not p.is_file():
        return None
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def active_profile(cfg):
    if not cfg:
        return None
    cur = cfg.get("current")
    for pr in cfg.get("profiles") or []:
        if pr.get("name") == cur:
            return pr
    return None


def env_credential():
    ak = os.environ.get("ALIBABA_CLOUD_ACCESS_KEY_ID") or os.environ.get("ALICLOUD_ACCESS_KEY")
    sk = os.environ.get("ALIBABA_CLOUD_ACCESS_KEY_SECRET") or os.environ.get("ALICLOUD_SECRET_KEY")
    tok = os.environ.get("ALIBABA_CLOUD_SECURITY_TOKEN") or os.environ.get("ALICLOUD_SECURITY_TOKEN")
    if ak and sk:
        return {"present": True, "sts": bool(tok)}
    return {"present": False, "sts": False}


def instance_role_credential():
    """Only meaningful when the agent itself runs on an ECS instance."""
    if not shutil.which("curl"):
        return {"present": False}
    code, out, _ = run_cli([
        "curl", "-s", "-m", "1",
        "http://100.100.100.200/latest/meta-data/ram/security-credentials/",
    ], timeout=3)
    if code != 0 or not out.strip():
        return {"present": False}
    role = out.strip().splitlines()[0].strip()
    if not role:
        return {"present": False}
    return {"present": True, "role": role}


def credential_state():
    cfg = read_aliyun_config()
    prof = active_profile(cfg)
    env = env_credential()
    now = int(time.time())

    source, state, expires = "none", "missing", None
    refreshable = False
    region_missing = False
    profile_name = None

    if env["present"]:
        source, state = "env", "ready"
    elif prof:
        source = "profile"
        profile_name = prof.get("name")
        mode = (prof.get("mode") or "").strip()
        refreshable = bool((prof.get("oauth_refresh_token") or "").strip()) and mode.lower() == "oauth"
        expires = prof.get("sts_expiration") or prof.get("oauth_access_token_expire") or None
        has_material = bool(
            (prof.get("access_key_id") or "").strip()
            or (prof.get("sts_token") or "").strip()
            or (prof.get("ram_role_arn") or "").strip()
            or refreshable
        )
        region_missing = not (prof.get("region_id") or "").strip()
        if not has_material:
            state = "missing"
        elif expires:
            state = "ready" if int(expires) - now > 60 else "expired"
        else:
            state = "ready"
    else:
        role = instance_role_credential()
        if role["present"]:
            source, state = "instance-role", "ready"

    remaining = (int(expires) - now) if expires else None
    return {
        "source": source,
        "state": state,
        "profile": profile_name,
        "expires_at": int(expires) if expires else None,
        "expires_in_sec": remaining,
        "refreshable": refreshable,
        "profile_region_missing": region_missing,
        "env_keys_present": [k for k in ENV_KEYS if os.environ.get(k)],
    }


def profile_region():
    prof = active_profile(read_aliyun_config())
    if prof and (prof.get("region_id") or "").strip():
        return prof["region_id"].strip()
    return os.environ.get("ALIBABA_CLOUD_REGION_ID") or None


# -------------------------------------------------------------- transports -----
def transports(aliyun, wb, ssh):
    out = []
    if wb:
        out.append("workbench")
    if aliyun:
        out.append("aliyun")
    if ssh:
        out.append("ssh")
    return out


def preferred_transport(ali, cred=None):
    """Pick the channel the agent should use first.

    Workbench is normally the nicer channel on Windows, but its login step needs
    `ecs-workbench:LoginECSInstance`, an action that does NOT support resource-level
    authorisation (verified: instance-scoped ARN is still denied, only "*" works).
    A scoped RAM user therefore cannot use it, and a long-lived AK with no expiry is
    a strong signal that the credential is exactly that. Prefer Cloud Assistant there.
    """
    long_lived_ak = bool(cred) and cred.get("source") == "profile" and cred.get("expires_at") is None
    if ali.get("workbench") and not long_lived_ak:
        return "workbench"
    if ali.get("aliyun"):
        return "aliyun"
    if ali.get("workbench"):
        return "workbench"
    if ali.get("ssh"):
        return "ssh"
    return None


# ------------------------------------------------------------------- doctor -----
def cmd_doctor(args):
    ali_bin = find_aliyun()
    wb_bin = find_workbench()
    ssh_bin = shutil.which("ssh")

    ali_version = None
    if ali_bin:
        code, out, _ = run_cli([ali_bin, "version"], timeout=20)
        if code == 0 and out.strip():
            ali_version = out.strip().splitlines()[-1].strip()[:40]

    cred = credential_state()
    hints = []
    errors = []

    if cred["state"] == "expired":
        hints.append("凭证已过期：运行 login 重新授权（浏览器通常已有登录态，一次点击即可）")
    elif cred["state"] == "missing" and cred["source"] == "none":
        hints.append("没有任何云凭证：运行 login 走 OAuth 扫码授权")
    if cred["profile_region_missing"]:
        hints.append("profile 缺少 region_id：aliyun CLI 3.6 起缺它会报 profile configuration failed；用 doctor --fix 补上")
    if not ali_bin:
        errors.append("aliyun CLI 未安装：拿不到凭证也跑不了 runcommand 通道")
    if not ssh_bin and not ali_bin:
        errors.append("没有任何可执行通道")

    probe = {"attempted": False, "ok": None, "region": None, "error": None}
    probe_region = args.region or profile_region()
    if ali_bin and not args.no_probe and cred["state"] == "ready":
        probe["attempted"] = True
        probe["region"] = probe_region or "cn-hangzhou"
        data, err = aliyun_json([
            ali_bin, "ecs", "DescribeInstances",
            "--RegionId", probe["region"], "--PageSize", "1",
        ])
        probe["ok"] = data is not None
        probe["error"] = err
        if data is None and probe_region is None:
            hints.append("探针失败且 profile 没地域：先 doctor --fix --region <地域> 再试")

    anchor = anchor_path(args.workspace, args.anchor)
    transports_list = transports(ali_bin, wb_bin, ssh_bin)
    core_ok = bool(ali_bin and cred["state"] == "ready" and probe.get("ok") is not False)
    if core_ok and cred["profile_region_missing"]:
        core_ok = False

    hosts = detect_hosts(args.workspace)
    runtimes = detect_runtimes()
    writable, write_err = home_writable()
    if not writable:
        hints.append("宿主沙箱禁止写入用户目录：凭证存不下来，下次仍需重新授权（Codex 请放宽 sandbox 或用环境变量 AK）")
    if hosts and not any(h["exists"] for h in hosts):
        hints.append("检测到宿主但没有技能目录：运行 install-skill 装进去，或改用单文件路径（不需要安装）")

    emit({
        "ok": core_ok,
        "version": {"skill": VERSION, "build": BUILD},
        "platform": {
            "os": platform.system().lower(),
            "release": platform.release(),
            "python": platform.python_version(),
            "impl": "portable",
            "home_writable": writable,
            "home_write_error": write_err,
        },
        "runtimes": runtimes,
        "hosts": hosts,
        "clients": {
            "aliyun": {"path": ali_bin, "version": ali_version},
            "workbench": {"path": wb_bin},
            "ssh": {"path": ssh_bin},
        },
        "credential": cred,
        "transports": transports_list,
        "preferred_transport": preferred_transport(
            {"workbench": wb_bin, "aliyun": ali_bin, "ssh": ssh_bin}, cred),
        "credential_probe": probe,
        "anchor": {"path": str(anchor), "exists": anchor.is_file()},
        "workspace": str(Path(args.workspace).resolve()),
        "hints": hints,
        "errors": errors,
    })
    return 0



def cmd_fix(args):
    """Write the missing region_id into the active aliyun profile."""
    ali_bin = find_aliyun()
    region = args.region or "cn-hangzhou"
    if not ali_bin:
        return fail("aliyun CLI 未安装，无法修复 profile", credential=credential_state())
    code, out, err = run_cli([ali_bin, "configure", "set", "--region", region], timeout=30)
    ok = code == 0
    emit({
        "ok": ok,
        "action": "fix",
        "region": region,
        "credential": credential_state(),
        "error": None if ok else (out or err).strip()[:400],
    })
    return 0


# ------------------------------------------------------------------ anchor -----
def anchor_path(workspace, explicit=None):
    if explicit:
        return Path(explicit).expanduser()
    ws = Path(workspace).resolve()
    if (Path.home() / ".dsh").is_dir():
        return ws / ".dsh" / "workbench-ecs" / "instances.json"
    return ws / ".agent" / "ecs-anchors.json"


def write_anchor(path, alias, chosen):
    merged = {}
    if path.is_file():
        try:
            existing = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(existing, dict):
                merged = existing
        except (OSError, ValueError):
            pass
    merged[alias] = {
        "instance_id": chosen.get("instance_id"),
        "region": chosen.get("region_id"),
        "name": chosen.get("instance_name"),
        "os_type": chosen.get("os_type"),
        "user": "root" if (chosen.get("os_type") or "linux") == "linux" else "Administrator",
        "note": "written by aliyun-ecs-onboard skill",
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(merged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return merged


# ---------------------------------------------------------------- discover -----
def describe_instances(ali_bin, region, instance_id=None):
    argv = [ali_bin, "ecs", "DescribeInstances", "--RegionId", region, "--PageSize", "50"]
    if instance_id:
        argv += ["--InstanceIds", json.dumps([instance_id])]
    data, err = aliyun_json(argv)
    if data is None:
        return None, err
    items = ((data.get("Instances") or {}).get("Instance")) or []
    out = []
    for i in items:
        priv = ((i.get("VpcAttributes") or {}).get("PrivateIpAddress") or {}).get("IpAddress") or []
        pub = (i.get("PublicIpAddress") or {}).get("IpAddress") or []
        out.append({
            "instance_id": i.get("InstanceId"),
            "region_id": i.get("RegionId") or region,
            "instance_name": i.get("InstanceName"),
            "status": i.get("Status"),
            "instance_type": i.get("InstanceType"),
            "os_type": (i.get("OSType") or "").lower() or None,
            "private_ip": priv[0] if priv else None,
            "public_ip": pub[0] if pub else None,
        })
    return out, None


def cmd_discover(args):
    ali_bin = find_aliyun()
    if not ali_bin:
        return fail("aliyun CLI 未安装", error_code="no-cli")
    regions = [args.region] if args.region else args.regions
    if args.instance:
        regions = [args.region] if args.region else (regions or DEFAULT_REGIONS[:1])

    found, scanned, errors = [], [], []
    for r in regions:
        scanned.append(r)
        items, err = describe_instances(ali_bin, r, args.instance)
        if err:
            errors.append("%s: %s" % (r, err))
            continue
        for it in items:
            if args.instance and it["instance_id"] != args.instance:
                continue
            found.append(it)
            if args.instance:
                break
        if args.instance and found:
            break

    chosen = None
    if len(found) == 1:
        chosen = found[0]
    elif args.instance:
        chosen = next((x for x in found if x["instance_id"] == args.instance), None)
    elif len(found) > 1:
        errors.append("发现 %d 台实例，请用 --instance 指定一台" % len(found))

    emit({
        "ok": chosen is not None,
        "transport": "aliyun",
        "scanned_regions": scanned,
        "instances": found,
        "chosen": chosen,
        "errors": errors,
    })
    return 0


# --------------------------------------------------------------------- run -----
def run_command(ali_bin, region, instance, script, os_type="linux", timeout=60, profile=None):
    """Cloud Assistant: submit, poll, decode. Returns a dict, never raises."""
    script_type = "RunPowerShellScript" if (os_type or "linux").lower().startswith("win") else "RunShellScript"
    payload = base64.b64encode(script.encode("utf-8")).decode("ascii")
    argv = [
        ali_bin, "ecs", "RunCommand",
        "--RegionId", region,
        "--InstanceId.1", instance,
        "--Type", script_type,
        "--CommandContent", payload,
        "--ContentEncoding", "Base64",
        "--Timeout", str(int(timeout)),
        "--Name", "aliyun-ecs-onboard",
    ]
    if profile:
        argv += ["--profile", profile]
    data, err = aliyun_json(argv)
    if data is None:
        return {"ok": False, "error": "RunCommand 失败: %s" % err}
    invoke_id = data.get("InvokeId")
    if not invoke_id:
        return {"ok": False, "error": "RunCommand 没有返回 InvokeId"}

    deadline = time.time() + int(timeout) + 45
    status, exit_code, output, errinfo = None, None, "", None
    last_error = None
    while time.time() < deadline:
        # NB: RunCommand takes --InstanceId.1 (array), DescribeInvocationResults takes --InstanceId.
        argv = [
            ali_bin, "ecs", "DescribeInvocationResults",
            "--RegionId", region,
            "--InvokeId", invoke_id,
            "--InstanceId", instance,
        ]
        if profile:
            argv += ["--profile", profile]
        res, rerr = aliyun_json(argv)
        if res is None:
            errinfo = rerr
            last_error = rerr
            if rerr and "not a valid parameter" in rerr:
                break
            time.sleep(2)
            continue
        results = ((res.get("Invocation") or {}).get("InvocationResults") or {}).get("InvocationResult") or []
        if results:
            cur = results[0]
            status = cur.get("InvocationStatus")
            exit_code = cur.get("ExitCode")
            output = cur.get("Output") or ""
            errinfo = cur.get("ErrorInfo")
            if status in FINISHED:
                break
        time.sleep(1.5)
    else:
        return {"ok": False, "error": "等待执行结果超时", "invoke_id": invoke_id,
                "status": status, "last_error": last_error}

    try:
        decoded = base64.b64decode(output, validate=False).decode("utf-8", "replace")
        if decoded.strip():
            output = decoded
    except (ValueError, TypeError):
        pass

    ok = status == "Success" and exit_code in (0, "0", None)
    return {
        "ok": ok,
        "transport": "aliyun",
        "invoke_id": invoke_id,
        "status": status,
        "exit_code": exit_code,
        "stdout": output,
        "error": errinfo,
    }


def run_ssh(ssh_bin, target, script, timeout=60):
    code, out, err = run_cli([
        ssh_bin, "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ConnectTimeout=8", target, "bash -s",
    ], timeout=timeout + 15)
    return {"ok": code == 0, "transport": "ssh", "exit_code": code, "stdout": out, "error": err.strip() or None}


def cmd_run(args):
    ali_bin = find_aliyun()
    if not ali_bin:
        return fail("aliyun CLI 未安装", error_code="no-cli")
    if args.script_file:
        script = Path(args.script_file).read_text(encoding="utf-8")
    elif args.command:
        script = args.command
    else:
        return fail("需要 --command 或 --script-file")
    region = args.region or profile_region()
    if not region:
        return fail("没有地域：用 --region 指定", error_code="no-region")
    emit(run_command(ali_bin, region, args.instance, script,
                     os_type=args.os_type, timeout=args.timeout, profile=args.profile))
    return 0


# ------------------------------------------------------------------- login -----
AUTHORIZE_RE = re.compile(r"https://signin\.aliyun\.com/oauth2/v1/auth\S+")
QR_ENTRY = "https://account.aliyun.com/login/login.htm?oauth_callback="
OAUTH_PORT = 12345  # fixed by the aliyun CLI callback listener


def state_dir():
    d = Path.home() / ".aliyun-ecs-onboard"
    d.mkdir(parents=True, exist_ok=True)
    return d


def state_file():
    return state_dir() / "login-state.json"


def load_state():
    p = state_file()
    if not p.is_file():
        return None
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def save_state(obj):
    state_file().write_text(json.dumps(obj, ensure_ascii=False, indent=2), encoding="utf-8")


def clear_state():
    try:
        state_file().unlink()
    except OSError:
        pass


def pid_alive(pid):
    if not pid:
        return False
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError):
        return False


def render_qr(text, name="oauth-qr.png"):
    """Draw a QR PNG. Returns the path, or None when segno is unavailable."""
    try:
        import segno
    except ImportError:
        return None
    out = state_dir() / name
    try:
        segno.make(text, error="m").save(str(out), scale=7, border=4,
                                         dark="#111111", light="#ffffff")
        return str(out)
    except (OSError, ValueError):
        return None


def port_busy(port):
    s = socket.socket()
    try:
        s.settimeout(0.4)
        return s.connect_ex(("127.0.0.1", int(port))) == 0
    except OSError:
        return False
    finally:
        s.close()


def _launch_oauth(ali_bin, prof, site_type, url_timeout):
    """Start `aliyun configure --mode OAuth` and grab the authorize URL from its output."""
    argv = [ali_bin, "configure", "--mode", "OAuth", "--profile", prof,
            "--oauth-site-type", site_type]
    lines = []
    proc = subprocess.Popen(
        argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
    )

    def pump():
        for line in proc.stdout:
            lines.append(line.rstrip())

    threading.Thread(target=pump, daemon=True).start()

    url = None
    deadline = time.time() + url_timeout
    while time.time() < deadline:
        for line in list(lines):
            m = AUTHORIZE_RE.search(line)
            if m:
                url = m.group(0).strip()
                break
        if url or proc.poll() is not None:
            break
        time.sleep(0.5)
    return proc, url, lines


def cmd_login(args):
    cred = credential_state()
    action = args.action

    if action == "status":
        state = cred["state"]
        out = {
            "ok": state == "ready",
            "action": "status",
            "state": state,
            "credential": cred,
            "hint": None,
        }
        if state == "expired":
            out["hint"] = "凭证已过期，运行 login start 重新授权"
        elif state == "missing":
            out["hint"] = "没有可用凭证，运行 login start 走 OAuth 扫码"
        emit(out)
        return 0

    if action == "cancel":
        running = load_state()
        killed = False
        if running and pid_alive(running.get("pid")):
            try:
                os.kill(int(running["pid"]), 15)
                killed = True
            except OSError:
                pass
        clear_state()
        emit({"ok": True, "action": "cancel", "killed": killed})
        return 0

    if action == "check":
        running = load_state()
        alive = bool(running) and pid_alive(running.get("pid"))
        # Judge the flow first, the credential second. A still-running flow can coexist
        # with a still-valid credential (that happens on `start --force`), and reporting
        # "ready" then would orphan the process and leave 127.0.0.1:12345 occupied.
        if alive:
            emit({
                "ok": False,
                "action": "check",
                "state": "pending",
                "credential": cred,
                "url": running.get("url"),
                "login_url": running.get("login_url"),
                "qr_path": running.get("qr_path"),
                "pid": running.get("pid"),
                "hint": "等待扫码确认",
            })
            return 0
        if running:
            clear_state()
        if cred["state"] == "ready":
            emit({"ok": True, "action": "check", "state": "ready", "credential": cred,
                  "hint": "凭证已就绪"})
            return 0
        emit({
            "ok": False,
            "action": "check",
            "state": "failed" if running else "idle",
            "credential": cred,
            "hint": "授权进程已退出且凭证不可用，重跑 login start" if running
                    else "没有进行中的授权流程，运行 login start",
        })
        return 0

    # action == "start"
    if cred["state"] == "ready" and not args.force:
        emit({"ok": True, "action": "start", "state": "ready", "credential": cred,
              "hint": "已有可用凭证；确需重新授权时加 --force"})
        return 0

    ali_bin = find_aliyun()
    if not ali_bin:
        return fail("aliyun CLI 未安装，无法发起授权", error_code="no-cli")

    prof = args.profile or (cred.get("profile") or "default")

    # A previous attempt may still be sitting on the OAuth callback port. Kill it
    # before launching, otherwise the new flow fails to bind 127.0.0.1:12345.
    stale = load_state()
    if stale and pid_alive(stale.get("pid")):
        try:
            os.kill(int(stale["pid"]), 15)
        except OSError:
            pass
        for _ in range(30):
            if not pid_alive(stale["pid"]):
                break
            time.sleep(0.1)
    clear_state()

    for _ in range(30):
        if not port_busy(OAUTH_PORT):
            break
        time.sleep(0.1)
    else:
        return fail(
            "127.0.0.1:%d 被其它进程占用，OAuth 回调无法建立；先结束占用该端口的进程再试" % OAUTH_PORT,
            action="start", state="failed", error_code="port-busy")

    proc, url, lines = _launch_oauth(ali_bin, prof, args.site_type, args.url_timeout)
    tail_lower = " ".join(lines[-4:]).lower()
    if not url and any(k in tail_lower for k in ("in use", "bind", "already")):
        # One retry: the port can still be draining from the previous process.
        proc, url, lines = _launch_oauth(ali_bin, prof, args.site_type, args.url_timeout)
        tail_lower = " ".join(lines[-4:]).lower()

    if not url:
        try:
            proc.terminate()
        except OSError:
            pass
        tail = " ".join(lines[-4:])[:400]
        return fail("没有捕获到授权链接", action="start", state="failed", detail=tail)

    login_url = QR_ENTRY + urllib.parse.quote(url, safe="")
    qr_path = None if args.no_qr else render_qr(login_url)

    opened = False
    if not args.no_open:
        try:
            opened = webbrowser.open(login_url)
        except Exception:
            opened = False

    save_state({
        "pid": proc.pid,
        "url": url,
        "login_url": login_url,
        "qr_path": qr_path,
        "profile": prof,
        "started_at": int(time.time()),
    })

    emit({
        "ok": True,
        "action": "start",
        "state": "pending",
        "profile": prof,
        "url": url,
        "login_url": login_url,
        "qr_path": qr_path,
        "pid": proc.pid,
        "browser_opened": opened,
        "hint": "打开 login_url 扫码（或扫 qr_path），然后轮询 login check",
    })
    return 0


# ------------------------------------------------------------------ connect -----
def cmd_connect(args):
    ali_bin = find_aliyun()
    ssh_bin = shutil.which("ssh")
    transport = args.transport
    if transport == "auto":
        transport = "aliyun" if ali_bin else ("ssh" if ssh_bin else None)

    result = {
        "ok": False,
        "platform": {"os": platform.system().lower(), "impl": "portable"},
        "transport": transport,
        "scanned_regions": [],
        "instances": [],
        "chosen": None,
        "anchor": {"path": None, "written": False, "key": args.alias},
        "health": None,
        "errors": [],
    }

    if transport == "ssh":
        if not ssh_bin:
            result["errors"].append("ssh 不可用")
            emit(result)
            return 0
        target = args.ssh_target or (("root@" + args.ssh_host) if args.ssh_host else None)
        if not target:
            result["errors"].append("ssh 通道需要 --ssh-host 或 --ssh-target")
            emit(result)
            return 0
        result["chosen"] = {"instance_id": args.instance, "public_ip": args.ssh_host, "os_type": args.os_type}
        result["ok"] = True
    else:
        if not ali_bin:
            result["errors"].append("aliyun CLI 未安装；装好或改用 ssh 通道")
            emit(result)
            return 0
        regions = [args.region] if args.region else args.regions
        found = []
        for r in regions:
            result["scanned_regions"].append(r)
            items, err = describe_instances(ali_bin, r, args.instance)
            if err:
                result["errors"].append("%s: %s" % (r, err))
                continue
            for it in items:
                if args.instance and it["instance_id"] != args.instance:
                    continue
                found.append(it)
            if args.instance and found:
                break
        result["instances"] = found
        if len(found) == 1:
            result["chosen"] = found[0]
        elif args.instance:
            result["chosen"] = next((x for x in found if x["instance_id"] == args.instance), None)
        elif len(found) > 1:
            result["errors"].append("发现 %d 台实例，用 --instance 指定一台" % len(found))
        result["ok"] = result["chosen"] is not None

    chosen = result["chosen"]
    if chosen and not args.no_anchor:
        path = anchor_path(args.workspace, args.anchor)
        try:
            write_anchor(path, args.alias, chosen)
            result["anchor"] = {"path": str(path), "written": True, "key": args.alias}
        except OSError as exc:
            result["errors"].append("写入锚点失败: %s" % exc)

    if args.health and chosen:
        family = (chosen.get("os_type") or "linux").lower()
        script_name = "remote-health.ps1" if family.startswith("win") else "remote-health.sh"
        script = load_payload(script_name)
        if not script:
            result["errors"].append("%s 缺失" % script_name)
        else:
            region = chosen.get("region_id") or profile_region()
            if transport == "ssh":
                target = args.ssh_target or ("root@" + str(chosen.get("public_ip")))
                health = run_ssh(ssh_bin, target, script, args.timeout)
            else:
                health = run_command(ali_bin, region, chosen["instance_id"], script,
                                     os_type=family, timeout=args.timeout)
            facts = {}
            for line in (health.get("stdout") or "").splitlines():
                line = line.strip()
                if "=" not in line:
                    continue
                key, _, value = line.partition("=")
                key = key.strip()
                if key and key.replace("_", "").isalnum() and key == key.upper():
                    facts[key] = value.strip()
            health["facts"] = facts
            if transport != "ssh":
                health["stdout"] = (health.get("stdout") or "")[-1500:]
            result["health"] = health

    emit(result)
    return 0


# ------------------------------------------------------- hosts / install -----
REPO_ZIP = "https://codeload.github.com/SiliconNomadLucas/Connect-My-Service/zip/refs/heads/main"


def cmd_hosts(args):
    hosts = detect_hosts(args.workspace)
    emit({
        "ok": True,
        "workspace": str(Path(args.workspace).resolve()),
        "detected": sorted({h["host"] for h in hosts}),
        "hosts": hosts,
        "hint": "install-skill --host auto 写入以上全部目录；不想安装可直接用单文件 dist/cms.py",
    })
    return 0


def _skill_source(args):
    """Return (skill_dir, temp_dir, error). Temp dir is always cleaned by the caller."""
    if args.source:
        return Path(args.source).expanduser().resolve(), None, None
    tmp = Path(tempfile.mkdtemp(prefix="cms-zip-"))
    zpath = tmp / "repo.zip"
    try:
        urllib.request.urlretrieve(args.zip_url, zpath)
    except Exception as exc:  # noqa: BLE001 - network errors vary by platform
        return None, tmp, "下载失败: %s" % exc
    try:
        with zipfile.ZipFile(zpath) as z:
            z.extractall(tmp)
    except (zipfile.BadZipFile, OSError) as exc:
        return None, tmp, "解压失败: %s" % exc
    # The archive's inner folder name changes with branch/tag/repo name. Never hardcode it.
    for pattern in ("*/skills/%s/SKILL.md" % SKILL_NAME, "skills/%s/SKILL.md" % SKILL_NAME):
        hits = sorted(tmp.glob(pattern))
        if hits:
            return hits[0].parent, tmp, None
    return None, tmp, "压缩包里没有 skills/%s" % SKILL_NAME


def _copy_skill(src, dest):
    files = []
    if (src / "SKILL.md").is_file():
        files.append(src / "SKILL.md")
    for sub in ("scripts", "references"):
        d = src / sub
        if d.is_dir():
            files.extend(f for f in d.rglob("*") if f.is_file())
    changed = 0
    for f in files:
        rel = f.relative_to(src)
        target = dest / rel
        data = f.read_bytes()
        if target.is_file() and target.read_bytes() == data:
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        if rel.suffix in (".sh", ".py"):
            try:
                os.chmod(target, 0o755)
            except OSError:
                pass
        changed += 1
    return changed, len(files)


def cmd_install_skill(args):
    src, tmp, err = _skill_source(args)
    try:
        if err:
            return fail(err, error_code="source-failed")
        if not (src / "SKILL.md").is_file():
            return fail("source 目录里没有 SKILL.md: %s" % src, error_code="bad-source")

        project_only = []
        if args.target:
            target = Path(args.target).expanduser()
            selected = [{"host": "custom", "scope": "custom", "path": str(target)}]
        elif args.host and args.host.strip().lower() != "auto":
            want = {h.strip() for h in args.host.split(",") if h.strip()}
            detected = detect_hosts(args.workspace)
            selected = [h for h in detected if h["host"] in want]
            if not selected:
                return fail(
                    "没有检测到这些宿主的技能目录: %s" % ", ".join(sorted(want)),
                    error_code="host-missing",
                    detected=sorted({h["host"] for h in detected}),
                    hint="用 --target <目录> 手动指定，或直接用单文件 dist/cms.py")
        else:
            # Auto mode installs into global skill roots only. Project-scoped roots
            # (dsh, antigravity) would otherwise land inside whatever directory the user
            # happens to run from — including this repo, which is never what you want.
            detected = detect_hosts(args.workspace)
            selected = [h for h in detected if h["scope"] == "global"]
            project_only = sorted({h["host"] for h in detected if h["scope"] != "global"})
            if not selected:
                return fail(
                    "没有检测到全局技能目录；用 --target 指定，或直接用单文件（无需安装）",
                    error_code="no-host", project_hosts=project_only)

        targets = []
        for h in selected:
            dest = Path(h["path"]) / SKILL_NAME
            changed, total = _copy_skill(src, dest)
            status = "installed" if changed == total else ("updated" if changed else "unchanged")
            targets.append({
                "host": h["host"],
                "scope": h["scope"],
                "path": str(dest),
                "status": status,
                "files_changed": changed,
                "files_total": total,
                "restart_required": h["host"] in ("workbuddy", "doubao", "codex", "claude"),
            })

        emit({
            "ok": True,
            "action": "install-skill",
            "source": str(src),
            "targets": targets,
            "project_hosts_skipped": project_only if not args.target and args.host.strip().lower() == "auto" else [],
            "hint": "技能清单在会话开始时注入：装完必须新开一个会话才会出现",
        })
        return 0
    finally:
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)


# -------------------------------------------------------------------- main -----
def build_parser():
    p = argparse.ArgumentParser(prog="ecs_ops.py", description="portable ECS ops for the onboarding skill")
    p.add_argument("--version", action="version", version="cms %s (%s)" % (VERSION, BUILD))
    sub = p.add_subparsers(dest="cmd", required=True)

    d = sub.add_parser("doctor")
    d.add_argument("--workspace", default=os.getcwd())
    d.add_argument("--region", default=None)
    d.add_argument("--anchor", default=None)
    d.add_argument("--no-probe", action="store_true")
    d.set_defaults(func=cmd_doctor)

    fx = sub.add_parser("fix")
    fx.add_argument("--region", default=None)
    fx.set_defaults(func=cmd_fix)

    dis = sub.add_parser("discover")
    dis.add_argument("--region", default=None)
    dis.add_argument("--regions", nargs="*", default=DEFAULT_REGIONS)
    dis.add_argument("--instance", default=None)
    dis.set_defaults(func=cmd_discover)

    r = sub.add_parser("run")
    r.add_argument("--instance", required=True)
    r.add_argument("--region", default=None)
    r.add_argument("--command", default=None)
    r.add_argument("--script-file", default=None)
    r.add_argument("--os-type", default="linux")
    r.add_argument("--timeout", type=int, default=60)
    r.add_argument("--profile", default=None)
    r.set_defaults(func=cmd_run)

    c = sub.add_parser("connect")
    c.add_argument("--workspace", default=os.getcwd())
    c.add_argument("--region", default=None)
    c.add_argument("--regions", nargs="*", default=DEFAULT_REGIONS)
    c.add_argument("--instance", default=None)
    c.add_argument("--alias", default="prod")
    c.add_argument("--anchor", default=None)
    c.add_argument("--transport", default="auto", choices=["auto", "aliyun", "ssh"])
    c.add_argument("--ssh-host", default=None)
    c.add_argument("--ssh-target", default=None)
    c.add_argument("--os-type", default="linux")
    c.add_argument("--health", action="store_true")
    c.add_argument("--no-anchor", action="store_true")
    c.add_argument("--timeout", type=int, default=60)
    c.set_defaults(func=cmd_connect)

    cr = sub.add_parser("credential")
    cr.set_defaults(func=lambda a: emit({"ok": True, "credential": credential_state()}) or 0)

    lg = sub.add_parser("login")
    lg.add_argument("--action", default="status", choices=["status", "start", "check", "cancel"])
    lg.add_argument("--profile", default=None)
    lg.add_argument("--site-type", default="CN")
    lg.add_argument("--url-timeout", type=int, default=30)
    lg.add_argument("--no-qr", action="store_true")
    lg.add_argument("--no-open", action="store_true")
    lg.add_argument("--force", action="store_true")
    lg.set_defaults(func=cmd_login)

    h = sub.add_parser("hosts")
    h.add_argument("--workspace", default=os.getcwd())
    h.set_defaults(func=cmd_hosts)

    ins = sub.add_parser("install-skill")
    ins.add_argument("--workspace", default=os.getcwd())
    ins.add_argument("--host", default="auto")
    ins.add_argument("--target", default=None)
    ins.add_argument("--source", default=None)
    ins.add_argument("--zip-url", default=REPO_ZIP)
    ins.set_defaults(func=cmd_install_skill)

    return p


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        return args.func(args) or 0
    except SystemExit:
        raise
    except Exception as exc:  # keep the one-line JSON contract even on bugs
        return fail("%s: %s" % (type(exc).__name__, exc))


if __name__ == "__main__":
    sys.exit(main())
