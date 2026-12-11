# cms.ps1 - one-file entry for the aliyun-ecs-onboard skill (Connect My Service).
#
# Works even when piped, because it never relies on $PSScriptRoot:
#   irm https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main/dist/cms.ps1 | iex
#   .\cms.ps1 doctor
#   .\cms.ps1 login --action start
#
# With no arguments it runs `doctor`. If Python is missing it falls back to the
# PowerShell implementations shipped in the repo archive, translating the flags.
# stdout is one line of JSON, same contract as cms.py.

[CmdletBinding()]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs = @()
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Base = 'https://raw.githubusercontent.com/SiliconNomadLucas/Connect-My-Service/main'
$RepoZip = 'https://codeload.github.com/SiliconNomadLucas/Connect-My-Service/zip/refs/heads/main'
$Work = Join-Path $env:TEMP 'cms-single'
$Single = Join-Path $Work 'cms.py'

function Ensure-Dir([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) {
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
  }
}

if (-not $CliArgs -or $CliArgs.Count -eq 0) { $CliArgs = @('doctor') }

# --- locate a usable Python ---------------------------------------------------
$python = $null
foreach ($name in @('python3', 'python')) {
  $cmd = Get-Command $name -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source -and $cmd.Source -notmatch 'WindowsApps') { $python = $cmd.Source; break }
}
if (-not $python) {
  $candidates = @()
  foreach ($pat in @(
      (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python*\python.exe'),
      (Join-Path $env:ProgramFiles 'Python*\python.exe'),
      (Join-Path $env:USERPROFILE '.workbuddy\binaries\python\versions\*\python.exe'),
      'C:\Python3*\python.exe'
    )) {
    $candidates += @(Get-ChildItem -Path $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending)
  }
  if ($candidates.Count -gt 0) { $python = $candidates[0].FullName }
}

if ($python) {
  Ensure-Dir $Work
  $need = $true
  if (Test-Path -LiteralPath $Single) {
    $age = (Get-Date) - (Get-Item -LiteralPath $Single).LastWriteTime
    if ($age.TotalHours -lt 24) { $need = $false }
  }
  if ($need) {
    try {
      Invoke-WebRequest -Uri "$Base/dist/cms.py" -OutFile $Single -UseBasicParsing -TimeoutSec 120
    } catch {
      $msg = [string]$_.Exception.Message
      Write-Output ('{"ok":false,"error":"download failed","detail":"' + $msg.Replace('"', "'") + '","hint":"check network or proxy, then retry"}')
      return
    }
  }
  & $python $Single @CliArgs
  return
}

# --- no Python: reduced path using the bundled PowerShell scripts ------------
$verb = $CliArgs[0]
$verbMap = @{ doctor = 'doctor.ps1'; login = 'login.ps1'; connect = 'connect.ps1' }
if (-not $verbMap.ContainsKey($verb)) {
  Write-Output ('{"ok":false,"error":"' + $verb + ' requires python","hint":"install python 3, then rerun; or call the .ps1 script directly from the repo"}')
  return
}

Ensure-Dir $Work
$zip = Join-Path $Work 'repo.zip'
$root = Join-Path $Work 'repo'
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
Ensure-Dir $root
try {
  Invoke-WebRequest -Uri $RepoZip -OutFile $zip -UseBasicParsing -TimeoutSec 180
  # Expand-Archive draws a progress bar that pollutes the one-line JSON contract.
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $root)
} catch {
  $msg = [string]$_.Exception.Message
  Write-Output ('{"ok":false,"error":"download failed","detail":"' + $msg.Replace('"', "'") + '","hint":"check network or proxy, then retry"}')
  return
}

$scriptsDir = Get-ChildItem -LiteralPath $root -Recurse -Directory -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match 'aliyun-ecs-onboard[\\/]scripts$' } | Select-Object -First 1
if (-not $scriptsDir) {
  Write-Output '{"ok":false,"error":"scripts directory not found in the archive"}'
  return
}

# Flags the PowerShell implementations understand (name -> parameter name).
$valueFlags = @{
  '--workspace' = 'Workspace'; '--region' = 'Region'; '--instance' = 'InstanceId'
  '--alias' = 'Alias'; '--action' = 'Action'; '--profile' = 'Profile'; '--site-type' = 'SiteType'
}
$switchFlags = @{
  '--health' = 'Health'; '--no-anchor' = 'NoAnchor'
}

$params = @{}
for ($i = 1; $i -lt $CliArgs.Count; $i++) {
  $arg = $CliArgs[$i]
  if ($valueFlags.ContainsKey($arg) -and ($i + 1) -lt $CliArgs.Count) {
    $params[$valueFlags[$arg]] = $CliArgs[$i + 1]
    $i++
  } elseif ($switchFlags.ContainsKey($arg)) {
    $params[$switchFlags[$arg]] = $true
  }
}
# The Python path probes the credential for real by default; keep that invariant.
if ($verb -eq 'doctor' -and ($CliArgs -notcontains '--no-probe')) { $params['ProbeCredential'] = $true }
if ($verb -eq 'login' -and -not $params.ContainsKey('Action')) { $params['Action'] = 'status' }

$script = Join-Path $scriptsDir.FullName $verbMap[$verb]
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script @params
