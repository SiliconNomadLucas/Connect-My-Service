# connect.ps1 - discover ECS instances, write the project instance anchor, and run a
# read-only health check. Emits one JSON object on stdout. ASCII-only source.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File connect.ps1 -Health
#   powershell -NoProfile -ExecutionPolicy Bypass -File connect.ps1 -InstanceId i-xxx -Region cn-shenzhen -Alias prod -Health
#
# Anchor file written (plugin-defined format):
#   <Workspace>\.dsh\workbench-ecs\instances.json
#   { "prod": { "instance_id": "i-...", "region": "cn-shenzhen", ... } }

[CmdletBinding()]
param(
  [string]$Workspace = (Get-Location).Path,
  [string[]]$Regions = @('cn-hangzhou', 'cn-shanghai', 'cn-shenzhen', 'cn-beijing', 'cn-zhangjiakou', 'cn-chengdu'),
  [string]$Alias = 'prod',
  [string]$InstanceId = '',
  [string]$Region = '',
  [switch]$Health,
  [switch]$NoAnchor
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Find-Workbench {
  $c = Get-Command workbench -ErrorAction SilentlyContinue
  if ($c -and $c.Source) { return [string]$c.Source }
  foreach ($p in @(
      (Join-Path $env:LOCALAPPDATA 'Programs\workbench\workbench.exe'),
      'C:\Program Files\workbench\workbench.exe')) {
    if ($p -and (Test-Path -LiteralPath $p)) { return [string]$p }
  }
  return $null
}

$wb = Find-Workbench
$result = [ordered]@{
  ok = $false
  workbench = $wb
  scanned_regions = @()
  instances = @()
  chosen = $null
  anchor = [ordered]@{ path = $null; written = $false; key = $Alias }
  health = $null
  errors = @()
}

if (-not $wb) {
  $result.errors += 'workbench CLI not found; run install.ps1'
  $result | ConvertTo-Json -Depth 8 -Compress
  return
}

function Invoke-WbList {
  param([string]$R)
  $raw = ''
  try {
    $raw = (& $wb list -r $R -o json 2>&1 | Out-String)
    $code = $LASTEXITCODE
  } catch {
    return @{ error = $_.Exception.Message }
  }
  if ($code -ne 0) {
    return @{ error = ($raw -replace '\s+', ' ').Trim() }
  }
  try {
    $parsed = $raw | ConvertFrom-Json
    return @{ data = $parsed }
  } catch {
    return @{ error = 'unparsable list output' }
  }
}

# --- discovery ---------------------------------------------------------------
$collected = @{}
if ($InstanceId) {
  # Single known instance: keep it, and try to enrich from the region list.
  $collected[$InstanceId] = [ordered]@{
    instance_id = $InstanceId
    region_id = $Region
    instance_name = $null
    status = $null
    private_ip = $null
    public_ip = $null
  }
  if ($Region) {
    $r = Invoke-WbList -R $Region
    if ($r.data) {
      foreach ($i in @($r.data.instances)) {
        if ([string]$i.instance_id -eq $InstanceId) {
          $collected[$InstanceId] = [ordered]@{
            instance_id = [string]$i.instance_id
            region_id = [string]$i.region_id
            instance_name = [string]$i.instance_name
            status = [string]$i.status
            private_ip = [string]$i.private_ip
            public_ip = [string]$i.public_ip
            instance_type = [string]$i.instance_type
            os_type = [string]$i.os_type
          }
        }
      }
    }
  }
} else {
  $scanRegions = $Regions
  if ($Region) { $scanRegions = @($Region) }
  foreach ($r in $scanRegions) {
    $result.scanned_regions += $r
    $res = Invoke-WbList -R $r
    if ($res.error) { $result.errors += ($r + ': ' + $res.error); continue }
    foreach ($i in @($res.data.instances)) {
      $id = [string]$i.instance_id
      if (-not $id) { continue }
      $collected[$id] = [ordered]@{
        instance_id = $id
        region_id = [string]$i.region_id
        instance_name = [string]$i.instance_name
        status = [string]$i.status
        private_ip = [string]$i.private_ip
        public_ip = [string]$i.public_ip
        instance_type = [string]$i.instance_type
        os_type = [string]$i.os_type
      }
    }
  }
}

$result.instances = @($collected.Values)

$chosen = $null
if ($collected.Count -eq 1) {
  $chosen = @($collected.Values)[0]
} elseif ($InstanceId -and $collected[$InstanceId]) {
  $chosen = $collected[$InstanceId]
} elseif ($collected.Count -gt 1) {
  $result.errors += ('multiple instances found (' + $collected.Count + '); re-run with -InstanceId to pick one')
}
$result.chosen = $chosen
$result.ok = [bool]($chosen -ne $null)

# --- anchor ------------------------------------------------------------------
if ($chosen -and -not $NoAnchor) {
  $anchorPath = Join-Path $Workspace '.dsh\workbench-ecs\instances.json'
  $result.anchor.path = $anchorPath
  $dir = Split-Path -Parent $anchorPath
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $merged = [ordered]@{}
  if (Test-Path -LiteralPath $anchorPath) {
    try {
      $existing = Get-Content -LiteralPath $anchorPath -Raw | ConvertFrom-Json
      foreach ($k in $existing.PSObject.Properties.Name) { $merged[$k] = $existing.$k }
    } catch { $result.errors += 'existing anchor file was not valid JSON; it will be replaced' }
  }
  $entry = [ordered]@{
    instance_id = [string]$chosen.instance_id
    region = [string]$chosen.region_id
    name = [string]$chosen.instance_name
    user = 'root'
    note = 'written by aliyun-ecs-onboard skill'
  }
  $merged[$Alias] = $entry
  try {
    ($merged | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $anchorPath -Encoding UTF8
    $result.anchor.written = $true
  } catch {
    $result.errors += ('anchor write failed: ' + $_.Exception.Message)
  }
}

# --- health check (read-only) -------------------------------------------------
if ($Health -and $chosen) {
  $scriptPath = Join-Path $PSScriptRoot 'remote-health.sh'
  if (-not (Test-Path -LiteralPath $scriptPath)) {
    $result.errors += 'remote-health.sh missing'
  } else {
    $body = (Get-Content -LiteralPath $scriptPath -Raw) -replace "`r`n", "`n"
    # Ship the script as base64 and decode it on the remote side: single-line command,
    # zero quoting/escaping surface (same trick the plugin itself uses).
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($body))
    $remoteCmd = 'echo ' + $b64 + ' | base64 -d | sh'
    $execArgs = @('exec', '-i', [string]$chosen.instance_id, '-o', 'json', '--timeout', '60', '-c', $remoteCmd)
    if ($chosen.region_id) { $execArgs += @('-r', [string]$chosen.region_id) }
    try {
      $rawOut = (& $wb $execArgs 2>&1 | Out-String)
      $code = $LASTEXITCODE
      $parsed = $null
      try { $parsed = $rawOut | ConvertFrom-Json } catch { }
      if ($parsed) {
        $facts = [ordered]@{}
        foreach ($line in ($parsed.stdout -split "`n")) {
          if ($line -match '^\s*([A-Z_]+)=(.*)$') { $facts[$Matches[1]] = $Matches[2].Trim() }
        }
        $result.health = [ordered]@{
          exit_code = $parsed.exit_code
          duration = [string]$parsed.duration
          facts = $facts
          stderr = [string]$parsed.stderr
        }
      } else {
        $result.health = [ordered]@{ exit_code = $code; raw = ($rawOut -replace '\s+', ' ').Trim() }
      }
    } catch {
      $result.errors += ('health check failed: ' + $_.Exception.Message)
    }
  }
}

$result | ConvertTo-Json -Depth 8 -Compress
