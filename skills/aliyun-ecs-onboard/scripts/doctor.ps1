# doctor.ps1 - read-only environment probe for the aliyun-ecs-onboard skill.
# Emits exactly one JSON object on stdout. ASCII-only source (Windows PowerShell 5.1 safe).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File doctor.ps1 [-ProbeCredential] [-Workspace <dir>]

[CmdletBinding()]
param(
  [switch]$ProbeCredential,
  [string]$Workspace = (Get-Location).Path,
  [string]$Region = 'cn-shenzhen'
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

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

# --- dsh CLI: PATH -> registry install location -> common dirs -----------------
function Find-Dsh {
  $onPath = Find-Exe -Names @('dsh','dsh.cmd') -Candidates @()
  if ($onPath) { return $onPath }

  $keys = @(
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
  )
  $locations = @()
  foreach ($k in $keys) {
    try {
      $items = Get-ItemProperty $k -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'DeepSeek Harness|DSH' }
      foreach ($i in $items) { if ($i.InstallLocation) { $locations += [string]$i.InstallLocation } }
    } catch { }
  }
  $locations += @(
    (Join-Path $env:LOCALAPPDATA 'Programs\dsh'),
    (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness'),
    'C:\Program Files\DeepSeek Harness',
    'D:\DSH'
  )
  foreach ($loc in $locations) {
    if (-not $loc) { continue }
    foreach ($rel in @('resources\runtime\cli\bin\dsh.cmd', 'runtime\cli\bin\dsh.cmd')) {
      $p = Join-Path $loc $rel
      if (Test-Path -LiteralPath $p) { return $p }
    }
  }
  return $null
}

$dsh = Find-Dsh
$workbench = Find-Exe -Names @('workbench') -Candidates @(
  (Join-Path $env:LOCALAPPDATA 'Programs\workbench\workbench.exe'),
  (Join-Path $env:ProgramFiles 'workbench\workbench.exe'),
  'C:\Program Files\workbench\workbench.exe',
  (Join-Path ${env:ProgramFiles(x86)} 'workbench\workbench.exe')
)
$aliyun = Find-Exe -Names @('aliyun') -Candidates @(
  (Join-Path $env:LOCALAPPDATA 'Programs\aliyun\aliyun.exe'),
  (Join-Path $env:ProgramFiles 'aliyun\aliyun.exe'),
  'C:\Program Files\aliyun\aliyun.exe'
)

$dshVersion = $null
if ($dsh) {
  try { $dshVersion = (& $dsh --version 2>&1 | Out-String).Trim() } catch { }
}

# --- dsh profiles + plugin state ----------------------------------------------
$profilesRoot = Join-Path $env:USERPROFILE '.dsh\profiles'
$profiles = @()
if (Test-Path -LiteralPath $profilesRoot) {
  foreach ($d in Get-ChildItem -LiteralPath $profilesRoot -Directory -ErrorAction SilentlyContinue) {
    $entry = [ordered]@{
      name = $d.Name
      plugin_installed = $false
      plugin_version = $null
      bundle_registered = $false
    }
    $pkg = Join-Path $d.FullName 'package.json'
    if (Test-Path -LiteralPath $pkg) {
      try {
        $j = Get-Content -LiteralPath $pkg -Raw | ConvertFrom-Json
        if ($j.dependencies -and $j.dependencies.'dsh-workbench-ecs') {
          $entry.plugin_installed = $true
          $entry.plugin_version = [string]$j.dependencies.'dsh-workbench-ecs'
        }
        if ($j.dsh -and $j.dsh.profile -and $j.dsh.profile.bundles) {
          $entry.bundle_registered = (@($j.dsh.profile.bundles) -contains 'dsh-workbench-ecs')
        }
      } catch { }
    }
    $profiles += $entry
  }
}

# --- credentials (metadata only, never secrets) -------------------------------
$aliyunConfigPath = Join-Path $env:USERPROFILE '.aliyun\config.json'
$aliyunMeta = [ordered]@{ config_path = $aliyunConfigPath; exists = $false; current = $null; profiles = @() }
if (Test-Path -LiteralPath $aliyunConfigPath) {
  $aliyunMeta.exists = $true
  try {
    $ac = Get-Content -LiteralPath $aliyunConfigPath -Raw | ConvertFrom-Json
    $aliyunMeta.current = [string]$ac.current
    foreach ($p in @($ac.profiles)) {
      $hasRefresh = $false
      if ($p.oauth_refresh_token) { $hasRefresh = ([string]$p.oauth_refresh_token).Length -gt 0 }
      $aliyunMeta.profiles += [ordered]@{
        name = [string]$p.name
        mode = [string]$p.mode
        oauth_refresh_token = $hasRefresh
        has_sts = (([string]$p.sts_token).Length -gt 0)
        ram_role_arn = (([string]$p.ram_role_arn).Length -gt 0)
        expires = $(if ($p.sts_expiration) { [long]$p.sts_expiration } else { 0 })
        region_missing = -not (([string]$p.region_id).Length -gt 0)
      }
    }
  } catch { }
}

$wbConfigPath = Join-Path $env:USERPROFILE '.workbench\config.json'
$wbMeta = [ordered]@{ config_path = $wbConfigPath; exists = $false; current = $null; mode = $null; aliyun_profile = $null }
if (Test-Path -LiteralPath $wbConfigPath) {
  $wbMeta.exists = $true
  try {
    $wc = Get-Content -LiteralPath $wbConfigPath -Raw | ConvertFrom-Json
    $wbMeta.current = [string]$wc.current
    if ($wc.profiles -and $wc.current) {
      $active = $wc.profiles.($wc.current)
      if ($active) {
        $wbMeta.mode = [string]$active.mode
        if ($active.aliyun_profile) { $wbMeta.aliyun_profile = [string]$active.aliyun_profile }
      }
    }
  } catch { }
}

# --- live credential probe (ground truth: an actual read-only API call) -------
$probe = [ordered]@{ attempted = $false; ok = $null; region = $Region; error = $null }
if ($ProbeCredential -and $workbench) {
  $probe.attempted = $true
  try {
    $raw = (& $workbench list -r $Region -o json 2>&1 | Out-String)
    if ($LASTEXITCODE -eq 0 -and $raw -match '\{') {
      $null = $raw | ConvertFrom-Json
      $probe.ok = $true
    } else {
      $probe.ok = $false
      $probe.error = $raw.Trim()
    }
  } catch {
    $probe.ok = $false
    $probe.error = $_.Exception.Message
  }
}

$anchorPath = Join-Path $Workspace '.dsh\workbench-ecs\instances.json'

# --- credential verdict (expiry-aware; "has a refresh token" is not "ready") ---
$credSource = 'none'
$credState = 'missing'
$credExpires = $null
$credRegionMissing = $false
$envKeys = @('ALIBABA_CLOUD_ACCESS_KEY_ID', 'ALICLOUD_ACCESS_KEY', 'ALIYUN_ACCESS_KEY_ID') |
  Where-Object { [Environment]::GetEnvironmentVariable($_) }
if ($envKeys.Count -gt 0) {
  $credSource = 'env'
  $credState = 'ready'
} elseif ($aliyunMeta.current) {
  $credSource = 'profile'
  foreach ($p in $aliyunMeta.profiles) {
    if ($p.name -ne $aliyunMeta.current) { continue }
    $credRegionMissing = [bool]$p.region_missing
    if ($p.expires -gt 0) {
      $credExpires = $p.expires
      # NB: Get-Date -UFormat %s is offset by the local timezone bug in PS 5.1.
      $nowEpoch = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
      $credState = $(if ($p.expires - $nowEpoch -gt 60) { 'ready' } else { 'expired' })
    } else {
      $credState = 'ready'
    }
  }
}

$hints = @()
if ($credState -eq 'expired') { $hints += '凭证已过期：运行 login.ps1 -Action start 重新授权' }
if ($credState -eq 'missing' -and $credSource -eq 'none') { $hints += '没有云凭证：运行 login.ps1 -Action start 走 OAuth 扫码' }
if ($credRegionMissing) { $hints += 'profile 缺少 region_id：aliyun CLI 3.6 起缺它会报 profile configuration failed，用 aliyun configure set --region <地域> 补上' }
if (-not $dsh) { $hints += 'dsh 未安装：插件与 11 个 ecs_* 工具不可用，但这不影响走 CLI 通道完成接入' }

$coreOk = [bool](($workbench -or $aliyun) -and $credState -eq 'ready')
$result = [ordered]@{
  ok = $coreOk
  core_ok = $coreOk
  dsh_ok = [bool]($dsh -and ($profiles | Where-Object { $_.plugin_installed }))
  platform = [ordered]@{ os = 'windows'; impl = 'powershell' }
  hint = $hints
  dsh = [ordered]@{ path = $dsh; version = $dshVersion }
  workbench = [ordered]@{ path = $workbench }
  aliyun = [ordered]@{ path = $aliyun }
  profiles = $profiles
  aliyun_credentials = $aliyunMeta
  credential = [ordered]@{
    source = $credSource
    state = $credState
    profile = $aliyunMeta.current
    expires_at = $credExpires
    profile_region_missing = $credRegionMissing
    env_keys_present = @($envKeys)
  }
  transports = @(
    $(if ($workbench) { 'workbench' }),
    $(if ($aliyun) { 'aliyun' }),
    $(if (Get-Command ssh -ErrorAction SilentlyContinue) { 'ssh' })
  ) | Where-Object { $_ }
  workbench_credentials = $wbMeta
  credential_probe = $probe
  anchor = [ordered]@{ path = $anchorPath; exists = (Test-Path -LiteralPath $anchorPath) }
  workspace = $Workspace
}

$result | ConvertTo-Json -Depth 8 -Compress
