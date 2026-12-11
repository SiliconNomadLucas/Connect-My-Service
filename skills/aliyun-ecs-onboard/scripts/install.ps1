# install.ps1 - install the three moving parts the skill needs:
#   1. Workbench CLI (official installer)
#   2. Alibaba Cloud CLI (official zip, local user scope, no admin needed)
#   3. dsh-workbench-ecs plugin into every dsh profile
# Emits one JSON object on stdout. ASCII-only source.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 [-Components workbench,aliyun,plugin] [-PluginVersion 0.11.1]

[CmdletBinding()]
param(
  [string[]]$Components = @(),
  [string]$PluginVersion = '0.11.1',
  [string]$WorkbenchInstaller = 'https://workbench-cli.oss-cn-hangzhou.aliyuncs.com/install.ps1',
  [string]$AliyunZip = 'https://aliyuncli.alicdn.com/aliyun-cli-windows-latest-amd64.zip'
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$log = @()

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

function Find-Workbench {
  return (Find-Exe -Names @('workbench') -Candidates @(
    (Join-Path $env:LOCALAPPDATA 'Programs\workbench\workbench.exe'),
    (Join-Path $env:ProgramFiles 'workbench\workbench.exe'),
    'C:\Program Files\workbench\workbench.exe'
  ))
}

function Find-Aliyun {
  return (Find-Exe -Names @('aliyun') -Candidates @(
    (Join-Path $env:LOCALAPPDATA 'Programs\aliyun\aliyun.exe'),
    (Join-Path $env:ProgramFiles 'aliyun\aliyun.exe'),
    'C:\Program Files\aliyun\aliyun.exe'
  ))
}

function Find-Dsh {
  $onPath = Find-Exe -Names @('dsh','dsh.cmd') -Candidates @()
  if ($onPath) { return $onPath }
  $locations = @((Join-Path $env:LOCALAPPDATA 'Programs\dsh'), 'D:\DSH', 'C:\Program Files\DeepSeek Harness')
  try {
    $items = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
      Where-Object { $_.DisplayName -match 'DeepSeek Harness|DSH' }
    foreach ($i in $items) { if ($i.InstallLocation) { $locations += [string]$i.InstallLocation } }
  } catch { }
  try {
    $items = Get-ItemProperty 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
      Where-Object { $_.DisplayName -match 'DeepSeek Harness|DSH' }
    foreach ($i in $items) { if ($i.InstallLocation) { $locations += [string]$i.InstallLocation } }
  } catch { }
  foreach ($loc in $locations) {
    if (-not $loc) { continue }
    $p = Join-Path $loc 'resources\runtime\cli\bin\dsh.cmd'
    if (Test-Path -LiteralPath $p) { return $p }
  }
  return $null
}

$result = [ordered]@{
  ok = $false
  required = [ordered]@{}
  optional = [ordered]@{}
  workbench = $null
  aliyun = $null
  plugin = @()
  steps = @()
  errors = @()
  optional_errors = @()
}

# Decide which parts to install from evidence, never from assumption. The plugin only
# exists for dsh hosts; Workbench is a Windows-only client that the Cloud Assistant
# channel does not need. Defaulting to all three made every non-dsh host report
# ok:false, which agents then retried forever.
if ($Components.Count -eq 0) {
  $Components = @('aliyun')
  if (Find-Dsh) { $Components += 'plugin' }
  if (Find-Workbench) { $Components += 'workbench' }
  $log += [ordered]@{ step = 'plan'; status = 'auto'; components = ($Components -join ',') }
}

# --- 1. Workbench CLI ---------------------------------------------------------
if ($Components -contains 'workbench') {
  $wb = Find-Workbench
  if ($wb) {
    $log += [ordered]@{ step = 'workbench'; status = 'present'; path = $wb }
  } else {
    try {
      $tmp = Join-Path $env:TEMP ('wb-install-' + [guid]::NewGuid().ToString('N') + '.ps1')
      Invoke-WebRequest -Uri $WorkbenchInstaller -OutFile $tmp -UseBasicParsing -TimeoutSec 120
      & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmp 2>&1 | ForEach-Object { $log += [ordered]@{ step = 'workbench'; status = 'installer-output'; line = [string]$_ } }
      Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    } catch {
      $result.optional_errors += ('workbench: ' + $_.Exception.Message)
    }
    $wb = Find-Workbench
    if (-not $wb) {
      $wb = Find-Exe -Names @('workbench') -Candidates @()
    }
    if ($wb) { $log += [ordered]@{ step = 'workbench'; status = 'installed'; path = $wb } }
    else { $log += [ordered]@{ step = 'workbench'; status = 'failed' } }
  }
  $result.workbench = $wb
}

# --- 2. Alibaba Cloud CLI -----------------------------------------------------
if ($Components -contains 'aliyun') {
  $ali = Find-Aliyun
  if ($ali) {
    $log += [ordered]@{ step = 'aliyun'; status = 'present'; path = $ali }
  } else {
    $target = Join-Path $env:LOCALAPPDATA 'Programs\aliyun'
    $zip = Join-Path $env:TEMP ('aliyun-cli-' + [guid]::NewGuid().ToString('N') + '.zip')
    try {
      if (-not (Test-Path -LiteralPath $target)) { New-Item -ItemType Directory -Path $target -Force | Out-Null }
      Invoke-WebRequest -Uri $AliyunZip -OutFile $zip -UseBasicParsing -TimeoutSec 300
      Expand-Archive -LiteralPath $zip -DestinationPath $target -Force
      Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
      $log += [ordered]@{ step = 'aliyun'; status = 'downloaded'; path = $target }
    } catch {
      $result.errors += ('aliyun: ' + $_.Exception.Message)
    }
    $ali = Find-Aliyun
    if (-not $ali) {
      $found = Get-ChildItem -LiteralPath $target -Recurse -Filter 'aliyun.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($found) { $ali = $found.FullName }
    }
    if ($ali) { $log += [ordered]@{ step = 'aliyun'; status = 'installed'; path = $ali } }
    else { $log += [ordered]@{ step = 'aliyun'; status = 'failed' } }
  }
  $result.aliyun = $ali
}

# --- 3. dsh-workbench-ecs plugin into every profile ---------------------------
if ($Components -contains 'plugin') {
  $dsh = Find-Dsh
  $profilesRoot = Join-Path $env:USERPROFILE '.dsh\profiles'
  $names = @()
  if (Test-Path -LiteralPath $profilesRoot) {
    $names = @(Get-ChildItem -LiteralPath $profilesRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
  }
  if ($names.Count -eq 0) { $names = @('desktop') }

  foreach ($p in $names) {
    if (-not $dsh) {
      $result.plugin += [ordered]@{ profile = $p; ok = $false; error = 'dsh CLI not found' }
      continue
    }
    $spec = 'dsh-workbench-ecs@' + $PluginVersion
    $out = ''
    try {
      $out = (& $dsh plugin --profile $p add $spec 2>&1 | Out-String)
      $code = $LASTEXITCODE
    } catch {
      $code = 1
      $out = $_.Exception.Message
    }
    $pkg = Join-Path $profilesRoot (Join-Path $p 'package.json')
    $version = $null
    if (Test-Path -LiteralPath $pkg) {
      try {
        $j = Get-Content -LiteralPath $pkg -Raw | ConvertFrom-Json
        $version = [string]$j.dependencies.'dsh-workbench-ecs'
      } catch { }
    }
    $ok = ($code -eq 0 -and $version)
    $result.plugin += [ordered]@{
      profile = $p
      ok = [bool]$ok
      version = $version
      exit_code = $code
      tail = ($out.Trim() -split "`n" | Select-Object -Last 6) -join ' | '
    }
  }
}

$result.steps = $log
$result.required = [ordered]@{ aliyun = [bool]$result.aliyun }
$result.optional = [ordered]@{
  workbench = [bool]$result.workbench
  plugin = [bool](@($result.plugin | Where-Object { $_.ok }).Count -gt 0)
}
$result.optional_ok = [bool]($result.optional.workbench -or $result.optional.plugin)
# Only the required part decides success. `aliyun` is what every transport needs;
# Workbench and the dsh plugin are enhancements, so their failure must not turn a
# usable environment into ok:false.
$result.ok = [bool]($result.aliyun -and $result.errors.Count -eq 0)
$result | ConvertTo-Json -Depth 8 -Compress
