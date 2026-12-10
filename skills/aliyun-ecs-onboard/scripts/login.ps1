# login.ps1 - drive Alibaba Cloud OAuth so the credential lands in ~/.aliyun/config.json,
# then bind Workbench CLI to that profile. Emits one JSON object on stdout. ASCII-only.
#
# Actions:
#   status  -> is there a usable OAuth credential already?
#   start   -> launch the official OAuth flow, capture the authorize URL, render a QR
#   check   -> poll once for completion of a running flow
#   cancel  -> stop a running flow
#   bind    -> point Workbench CLI at the aliyun profile (mode AliyunCLI, no secrets copied)
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File login.ps1 -Action start -Profile dsh
#   powershell -NoProfile -ExecutionPolicy Bypass -File login.ps1 -Action check
#   powershell -NoProfile -ExecutionPolicy Bypass -File login.ps1 -Action bind -Profile dsh

[CmdletBinding()]
param(
  [ValidateSet('status', 'start', 'check', 'cancel', 'bind')]
  [string]$Action = 'status',
  [string]$Profile = '',
  [string]$SiteType = 'CN',
  [int]$UrlTimeoutSec = 30,
  [switch]$WithQr
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

# --- helpers -----------------------------------------------------------------
function Find-Exe {
  param([string[]]$Names, [string[]]$Candidates)
  foreach ($n in $Names) {
    $c = Get-Command $n -ErrorAction SilentlyContinue
    if ($c -and $c.Source) { return [string]$c.Source }
  }
  foreach ($p in $Candidates) {
    if ($p -and (Test-Path -LiteralPath $p)) { return [string]$p }
  }
  return $null
}

$AliyunExe = Find-Exe -Names @('aliyun') -Candidates @(
  (Join-Path $env:LOCALAPPDATA 'Programs\aliyun\aliyun.exe'),
  (Join-Path $env:ProgramFiles 'aliyun\aliyun.exe'),
  'C:\Program Files\aliyun\aliyun.exe'
)
$WorkbenchExe = Find-Exe -Names @('workbench') -Candidates @(
  (Join-Path $env:LOCALAPPDATA 'Programs\workbench\workbench.exe'),
  'C:\Program Files\workbench\workbench.exe'
)
$PythonExe = Find-Exe -Names @('python') -Candidates @(
  (Get-ChildItem (Join-Path $env:USERPROFILE '.workbuddy\binaries\python\versions') -Directory -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName 'python.exe' })
)

$StateDir = Join-Path $env:USERPROFILE '.dsh\workbench-ecs\onboarding'
if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
$StateFile = Join-Path $StateDir 'login-state.json'
$OutFile = Join-Path $StateDir 'login-stdout.log'
$ErrFile = Join-Path $StateDir 'login-stderr.log'
$QrFile = Join-Path $StateDir 'oauth-qr.png'

$AliyunConfig = Join-Path $env:USERPROFILE '.aliyun\config.json'
$WorkbenchConfig = Join-Path $env:USERPROFILE '.workbench\config.json'

function Get-AliyunConfig {
  if (-not (Test-Path -LiteralPath $AliyunConfig)) { return $null }
  try { return (Get-Content -LiteralPath $AliyunConfig -Raw | ConvertFrom-Json) } catch { return $null }
}

function Get-ProfileName {
  if ($Profile) { return $Profile }
  if (Test-Path -LiteralPath $WorkbenchConfig) {
    try {
      $wc = Get-Content -LiteralPath $WorkbenchConfig -Raw | ConvertFrom-Json
      $active = $wc.profiles.($wc.current)
      if ($active -and $active.aliyun_profile) { return [string]$active.aliyun_profile }
    } catch { }
  }
  $ac = Get-AliyunConfig
  if ($ac -and $ac.current) { return [string]$ac.current }
  return 'dsh'
}

function Get-ProfileState {
  # ready | expired | missing. A refresh token alone is not "ready": the STS token
  # still expires, and an expired token fails every API call.
  param([string]$Name)
  $ac = Get-AliyunConfig
  if (-not $ac) { return 'missing' }
  foreach ($p in @($ac.profiles)) {
    if ([string]$p.name -ne $Name) { continue }
    $hasRefresh = ([string]$p.oauth_refresh_token).Length -gt 0
    $hasSts = ([string]$p.sts_token).Length -gt 0
    $hasAk = ([string]$p.access_key_id).Length -gt 0
    if (-not ($hasRefresh -or $hasSts -or $hasAk)) { return 'missing' }
    $exp = 0
    if ($p.sts_expiration) { $exp = [long]$p.sts_expiration }
    if ($exp -le 0 -and $p.oauth_access_token_expire) { $exp = [long]$p.oauth_access_token_expire }
    if ($exp -gt 0) {
      # NB: Get-Date -UFormat %s is offset by the local timezone bug in PS 5.1.
      $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
      if ($exp - $now -le 60) { return 'expired' }
    }
    return 'ready'
  }
  return 'missing'
}

function Test-OauthProfile {
  param([string]$Name)
  return (Get-ProfileState -Name $Name) -eq 'ready'
}

function Get-RunningState {
  if (-not (Test-Path -LiteralPath $StateFile)) { return $null }
  try { return (Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json) } catch { return $null }
}

function Stop-Flow {
  param($State)
  if ($State -and $State.pid) {
    try { Stop-Process -Id ([int]$State.pid) -Force -ErrorAction SilentlyContinue } catch { }
  }
  Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
}

function New-Qr {
  param([string]$Url)
  if (-not $WithQr -or -not $PythonExe) { return $null }
  $script = Join-Path $PSScriptRoot 'make_qr.py'
  if (-not (Test-Path -LiteralPath $script)) { return $null }
  try {
    $null = & $PythonExe $script $Url $QrFile 8 2>&1
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $QrFile)) { return $QrFile }
    # one attempt to self-heal the dependency
    & $PythonExe -m pip install segno --quiet --disable-pip-version-check 2>&1 | Out-Null
    $null = & $PythonExe $script $Url $QrFile 8 2>&1
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $QrFile)) { return $QrFile }
  } catch { }
  return $null
}

$profileName = Get-ProfileName
$result = [ordered]@{
  ok = $false
  action = $Action
  profile = $profileName
  state = 'unknown'
  url = $null
  login_url = $null
  qr_path = $null
  pid = $null
  hint = $null
  error = $null
}

# --- status ------------------------------------------------------------------
if ($Action -eq 'status') {
  $result.state = Get-ProfileState -Name $profileName
  $result.ok = $result.state -eq 'ready'
  if ($result.state -eq 'expired') { $result.hint = 'credential expired; run -Action start to re-authorize' }
  $running = Get-RunningState
  if ($running -and $running.url) {
    $result.url = $running.url
    if ($running.login_url) { $result.login_url = $running.login_url }
    if ($running.qr_path -and (Test-Path -LiteralPath $running.qr_path)) { $result.qr_path = $running.qr_path }
    $result.pid = $running.pid
    if (-not $result.ok) { $result.state = 'pending' }
  }
  if (-not $AliyunExe) { $result.error = 'aliyun CLI not found'; $result.state = 'missing-cli' }
  $result | ConvertTo-Json -Depth 6 -Compress
  return
}

# --- cancel ------------------------------------------------------------------
if ($Action -eq 'cancel') {
  $running = Get-RunningState
  Stop-Flow -State $running
  $result.state = 'cancelled'
  $result.ok = $true
  $result | ConvertTo-Json -Depth 6 -Compress
  return
}

# --- bind (Workbench CLI -> aliyun profile) ----------------------------------
if ($Action -eq 'bind') {
  if (-not $WorkbenchExe) { $result.error = 'workbench CLI not found'; $result | ConvertTo-Json -Depth 6 -Compress; return }
  $cfg = [ordered]@{ current = 'default'; profiles = [ordered]@{ default = [ordered]@{} }; language = 'zh' }
  if (Test-Path -LiteralPath $WorkbenchConfig) {
    try {
      $existing = Get-Content -LiteralPath $WorkbenchConfig -Raw | ConvertFrom-Json
      if ($existing.current) { $cfg.current = [string]$existing.current }
      if ($existing.language) { $cfg.language = [string]$existing.language }
      if ($existing.profiles) {
        $cfg.profiles = [ordered]@{}
        foreach ($k in $existing.profiles.PSObject.Properties.Name) {
          $src = $existing.profiles.$k
          $keep = [ordered]@{}
          foreach ($prop in $src.PSObject.Properties) {
            if ($prop.Name -eq 'mode' -or $prop.Name -eq 'aliyun_profile') { continue }
            $keep[$prop.Name] = $prop.Value
          }
          $keep['mode'] = [string]$src.mode
          $keep['aliyun_profile'] = [string]$src.aliyun_profile
          $cfg.profiles[$k] = $keep
        }
      }
      $backup = $WorkbenchConfig + '.bak-' + (Get-Date -Format 'yyyyMMddHHmmss')
      Copy-Item -LiteralPath $WorkbenchConfig -Destination $backup -Force -ErrorAction SilentlyContinue
    } catch { }
  }
  if (-not $cfg.profiles[$cfg.current]) { $cfg.profiles[$cfg.current] = [ordered]@{} }
  $cfg.profiles[$cfg.current].mode = 'AliyunCLI'
  $cfg.profiles[$cfg.current].aliyun_profile = $profileName

  $dir = Split-Path -Parent $WorkbenchConfig
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  ($cfg | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $WorkbenchConfig -Encoding Ascii
  try {
    $acl = Get-Acl -LiteralPath $WorkbenchConfig
    $acl.SetAccessRuleProtection($true, $false)
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $WorkbenchConfig -AclObject $acl
  } catch { }

  $verified = $false
  try {
    $out = (& $WorkbenchExe config list 2>&1 | Out-String)
    if ($out -match [regex]::Escape('aliyun:' + $profileName)) { $verified = $true }
  } catch { }
  $result.ok = $verified
  $result.state = if ($verified) { 'bound' } else { 'bind-unverified' }
  if (-not $verified) { $result.hint = 'config written; re-run doctor with -ProbeCredential to confirm' }
  $result | ConvertTo-Json -Depth 6 -Compress
  return
}

# --- start -------------------------------------------------------------------
if ($Action -eq 'start') {
  if (Test-OauthProfile -Name $profileName) {
    $result.ok = $true
    $result.state = 'ready'
    $result.hint = 'existing OAuth credential found; run doctor -ProbeCredential to confirm it still works'
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }
  if (-not $AliyunExe) {
    $result.state = 'missing-cli'
    $result.error = 'aliyun CLI not found; run install.ps1 -Components aliyun'
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }

  $previous = Get-RunningState
  Stop-Flow -State $previous
  Remove-Item -LiteralPath $OutFile, $ErrFile -Force -ErrorAction SilentlyContinue

  # Launch through ProcessStartInfo instead of Start-Process: Start-Process fails when the
  # parent environment block carries one variable in two casings (http_proxy + HTTP_PROXY),
  # which is common on managed machines. stdin is answered with one blank line (site type
  # default) and then closed, which is exactly how the CLI behaves when /dev/null is stdin.
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $AliyunExe
  $psi.Arguments = 'configure --mode OAuth --profile "' + $profileName + '" --oauth-site-type ' + $SiteType
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true

  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  try {
    $null = $proc.Start()
  } catch {
    $result.state = 'failed'
    $result.error = ('could not launch aliyun CLI: ' + $_.Exception.Message)
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }

  $buffer = New-Object System.Text.StringBuilder
  $sub = Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -MessageData $buffer -Action {
    if ($Event.SourceEventArgs.Data) { [void]$Event.MessageData.AppendLine($Event.SourceEventArgs.Data) }
  }
  $proc.BeginOutputReadLine()
  try { $proc.StandardInput.WriteLine(''); $proc.StandardInput.Close() } catch { }

  $url = $null
  $deadline = (Get-Date).AddSeconds($UrlTimeoutSec)
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $text = $buffer.ToString()
    if ($text -match 'https://signin\.aliyun\.com/oauth2/v1/auth\?\S+') { $url = $Matches[0].Trim(); break }
    if ($proc.HasExited) { break }
  }
  try { Unregister-Event -SourceIdentifier $sub.Name -ErrorAction SilentlyContinue } catch { }

  if (-not $url) {
    $result.state = 'failed'
    $result.error = ('no authorize URL captured. ' + ($buffer.ToString() -replace '\s+', ' ')).Trim()
    try { if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } } catch { }
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }

  # The raw authorize URL lands on the account/password form. Wrap it in the account
  # login page instead: that one opens on the QR (scan-to-login) tab, and after the scan
  # it walks oauth_callback back through the authorize URL to the CLI's local callback.
  $loginUrl = 'https://account.aliyun.com/login/login.htm?oauth_callback=' + [System.Uri]::EscapeDataString($url)
  $qr = $null
  if ($WithQr) { $qr = New-Qr -Url $url }

  # Open the scan page in the default browser (best effort; the agent can present login_url
  # in-app if this fails).
  try {
    $bpsi = New-Object System.Diagnostics.ProcessStartInfo
    $bpsi.FileName = $loginUrl
    $bpsi.UseShellExecute = $true
    $null = [System.Diagnostics.Process]::Start($bpsi)
  } catch { }

  $state = [ordered]@{
    pid = $proc.Id
    url = $url
    login_url = $loginUrl
    qr_path = $qr
    profile = $profileName
    started_at = (Get-Date).ToString('o')
  }
  ($state | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $StateFile -Encoding Ascii

  $result.ok = $true
  $result.state = 'pending'
  $result.url = $url
  $result.login_url = $loginUrl
  $result.qr_path = $qr
  $result.pid = $proc.Id
  $result.hint = 'scan-to-login page opened in the browser; the CLI is listening on 127.0.0.1:12345 for the callback'
  $result | ConvertTo-Json -Depth 6 -Compress
  return
}

# --- check -------------------------------------------------------------------
if ($Action -eq 'check') {
  $running = Get-RunningState
  if (Test-OauthProfile -Name $profileName) {
    if ($running) { Stop-Flow -State $running }
    $result.ok = $true
    $result.state = 'ready'
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }
  if (-not $running) {
    $result.state = 'idle'
    $result.hint = 'no running flow; call -Action start'
    $result | ConvertTo-Json -Depth 6 -Compress
    return
  }
  $alive = $false
  try { $null = Get-Process -Id ([int]$running.pid) -ErrorAction Stop; $alive = $true } catch { }
  $result.url = $running.url
  if ($running.login_url) { $result.login_url = $running.login_url }
  $result.pid = $running.pid
  if ($running.qr_path -and (Test-Path -LiteralPath $running.qr_path)) { $result.qr_path = $running.qr_path }
  if (-not $alive) {
    $errText = ''
    if (Test-Path -LiteralPath $ErrFile) { $errText = (Get-Content -LiteralPath $ErrFile -Raw -ErrorAction SilentlyContinue) }
    $result.state = 'failed'
    $result.error = ('flow exited without a credential. ' + ($errText -replace '\s+', ' ')).Trim()
    Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue
  } else {
    $result.ok = $true
    $result.state = 'pending'
  }
  $result | ConvertTo-Json -Depth 6 -Compress
  return
}
