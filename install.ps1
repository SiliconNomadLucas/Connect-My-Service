# install.ps1 - copy every skill under ./skills into the local WorkBuddy skills directory.
# ASCII-only source (Windows PowerShell 5.1 safe).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -SkillsRoot "D:\my-skills"

[CmdletBinding()]
param(
  [string]$SkillsRoot = (Join-Path $env:USERPROFILE '.workbuddy\skills'),
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$source = Join-Path $PSScriptRoot 'skills'
if (-not (Test-Path -LiteralPath $source)) {
  Write-Error "skills/ directory not found next to this script: $source"
  exit 1
}

if (-not (Test-Path -LiteralPath $SkillsRoot)) {
  New-Item -ItemType Directory -Path $SkillsRoot -Force | Out-Null
}

$installed = @()
$skipped = @()

foreach ($dir in Get-ChildItem -LiteralPath $source -Directory) {
  $manifest = Join-Path $dir.FullName 'SKILL.md'
  if (-not (Test-Path -LiteralPath $manifest)) {
    Write-Warning ("skip '" + $dir.Name + "': no SKILL.md")
    continue
  }

  $target = Join-Path $SkillsRoot $dir.Name
  if ((Test-Path -LiteralPath $target) -and -not $Force) {
    $skipped += $dir.Name
    continue
  }

  if (Test-Path -LiteralPath $target) {
    Remove-Item -LiteralPath $target -Recurse -Force
  }
  Copy-Item -LiteralPath $dir.FullName -Destination $target -Recurse -Force
  $installed += $dir.Name
}

Write-Output ''
foreach ($n in $installed) { Write-Output ("  installed: " + $n) }
foreach ($n in $skipped) { Write-Output ("  skipped (already present, use -Force to replace): " + $n) }
Write-Output ''
Write-Output ("skills root: " + $SkillsRoot)
Write-Output 'start a NEW session for the skill to be picked up.'
