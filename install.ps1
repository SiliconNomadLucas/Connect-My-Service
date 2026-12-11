# install.ps1 - install the aliyun-ecs-onboard skill into every detected agent host.
# ASCII-only source (Windows PowerShell 5.1 safe).
#
# Works in three situations, which is the whole point of this script:
#   1. from a git checkout              : .\install.ps1
#   2. downloaded alone (no checkout)   : .\install.ps1
#   3. piped, where $PSScriptRoot is ""  : irm <raw>/install.ps1 | iex
#
# Usage:
#   .\install.ps1                              # auto-detect hosts, install into all global ones
#   .\install.ps1 -HostList workbuddy,doubao
#   .\install.ps1 -SkillsRoot "D:\my-skills"   # legacy: force one destination
#   .\install.ps1 -FromUrl                     # always re-download the archive

[CmdletBinding()]
param(
  [string]$SkillsRoot = '',
  [string]$HostList = 'auto',
  [switch]$FromUrl,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$RepoZip = 'https://codeload.github.com/SiliconNomadLucas/Connect-My-Service/zip/refs/heads/main'
$SkillName = 'aliyun-ecs-onboard'

function Write-Json($obj) {
  $obj | ConvertTo-Json -Depth 8 -Compress
}

function Find-SkillDir([string]$Root) {
  $hit = Get-ChildItem -LiteralPath $Root -Recurse -Filter 'SKILL.md' -ErrorAction SilentlyContinue |
    Where-Object { $_.Directory.Name -eq $SkillName -and $_.FullName -match '[\\/]skills[\\/]' } |
    Select-Object -First 1
  if ($hit) { return $hit.Directory.FullName }
  return $null
}

function Expand-Zip([string]$Zip, [string]$Dest) {
  # Expand-Archive draws a progress bar that pollutes the one-line JSON contract.
  # ZipFile is silent, faster, and available on PowerShell 5.1.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Dest)
}

function Get-SkillSource {
  if (-not $FromUrl -and $PSScriptRoot) {
    $local = Join-Path $PSScriptRoot 'skills'
    if (Test-Path -LiteralPath $local) {
      $found = Find-SkillDir $local
      if ($found) { return @{ dir = $found; temp = $null } }
    }
  }
  $tmp = Join-Path $env:TEMP ('cms-install-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  $zip = Join-Path $tmp 'repo.zip'
  try {
    Invoke-WebRequest -Uri $RepoZip -OutFile $zip -UseBasicParsing -TimeoutSec 180
    Expand-Zip -Zip $zip -Dest $tmp
  } catch {
    return @{ dir = $null; temp = $tmp; error = [string]$_.Exception.Message }
  }
  $found = Find-SkillDir $tmp
  $err = $null
  if (-not $found) { $err = 'SKILL.md not found in the archive' }
  return @{ dir = $found; temp = $tmp; error = $err }
}

function Find-Python {
  foreach ($name in @('python3', 'python')) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and $cmd.Source -notmatch 'WindowsApps') { return $cmd.Source }
  }
  foreach ($pat in @(
      (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python*\python.exe'),
      (Join-Path $env:ProgramFiles 'Python*\python.exe'),
      (Join-Path $env:USERPROFILE '.workbuddy\binaries\python\versions\*\python.exe')
    )) {
    $hit = Get-ChildItem -Path $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }
  return $null
}

# Legacy path: no host detection, copy into one directory the caller named.
function Copy-Legacy([string]$SourceDir, [string]$Dest) {
  if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
  $target = Join-Path $Dest $SkillName
  if ((Test-Path -LiteralPath $target) -and -not $Force) {
    return @{ ok = $true; status = 'skipped'; path = $target; note = 'already present; use -Force to replace' }
  }
  if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
  Copy-Item -LiteralPath $SourceDir -Destination $target -Recurse -Force
  return @{ ok = $true; status = 'installed'; path = $target }
}

$source = Get-SkillSource
try {
  if (-not $source.dir) {
    Write-Json @{ ok = $false; action = 'install'; error = $source.error; hint = 'check network or proxy, then retry' }
    # Never call `exit` here: under `irm | iex` that closes the user's console.
    return
  }

  if ($SkillsRoot) {
    Write-Json (Copy-Legacy -SourceDir $source.dir -Dest $SkillsRoot)
    return
  }

  $python = Find-Python
  if ($python) {
    $core = Join-Path $source.dir 'scripts\ecs_ops.py'
    & $python $core install-skill --host $HostList --source $source.dir
    return
  }

  # No Python: copy into the global skill roots we know about.
  $targets = @()
  $roots = @(
    @{ host = 'workbuddy'; path = (Join-Path $env:USERPROFILE '.workbuddy\skills') },
    @{ host = 'claude'; path = (Join-Path $env:USERPROFILE '.claude\skills') },
    @{ host = 'codex'; path = (Join-Path $env:USERPROFILE '.codex\skills') }
  )
  if ($env:LOCALAPPDATA) {
    $doubao = Join-Path $env:LOCALAPPDATA 'Doubao\User Data\Default\.doubao\agent_mode\workspace\.skills'
    if (Test-Path -LiteralPath (Split-Path $doubao -Parent)) { $roots += @{ host = 'doubao'; path = $doubao } }
  }
  foreach ($r in $roots) {
    $parent = Split-Path $r.path -Parent
    if (-not (Test-Path -LiteralPath $parent)) { continue }
    $copied = Copy-Legacy -SourceDir $source.dir -Dest $r.path
    $targets += @{ host = $r.host; status = $copied.status; path = $copied.path }
  }
  Write-Json @{ ok = ($targets.Count -gt 0); action = 'install'; targets = $targets; note = 'python not found: copied files only' }
} finally {
  if ($source.temp -and (Test-Path -LiteralPath $source.temp)) {
    Remove-Item -LiteralPath $source.temp -Recurse -Force -ErrorAction SilentlyContinue
  }
}
