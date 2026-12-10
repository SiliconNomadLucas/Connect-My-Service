# remote-health.ps1 - read-only inventory of a Windows ECS instance.
# Shipped base64 through Cloud Assistant (RunPowerShellScript). Nothing writes.
# ASCII-only source, Windows PowerShell 5.1 safe. Emits one KEY=VALUE per line.

$ErrorActionPreference = 'SilentlyContinue'

Write-Output ("HOST=" + $env:COMPUTERNAME)
Write-Output ("USER=" + (whoami 2>$null))

$os = Get-CimInstance Win32_OperatingSystem
if ($os) {
  Write-Output ("OS=" + $os.Caption)
  Write-Output ("KERNEL=" + $os.Version)
  $total = [int]($os.TotalVisibleMemorySize / 1024)
  $used = [int](($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1024)
  Write-Output ("MEM_TOTAL_MB=" + $total)
  Write-Output ("MEM_USED_MB=" + $used)
  $boot = $os.LastBootUpTime
  if ($boot) {
    $d = (Get-Date) - $boot
    Write-Output ("UPTIME=" + ("{0} days, {1} hours, {2} minutes" -f $d.Days, $d.Hours, $d.Minutes))
  }
}

$cpu = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
if ($cpu) { Write-Output ("CPU=" + $cpu) }

$sys = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
if ($sys -and $sys.Size -gt 0) {
  $usedGb = [math]::Round(($sys.Size - $sys.FreeSpace) / 1GB, 1)
  $totalGb = [math]::Round($sys.Size / 1GB, 1)
  $pct = [int](100 * ($sys.Size - $sys.FreeSpace) / $sys.Size)
  Write-Output ("DISK_ROOT=" + ($usedGb.ToString() + "G/" + $totalGb.ToString() + "G (" + $pct + "%)"))
}

$ports = Get-NetTCPConnection -State Listen |
  Select-Object -ExpandProperty LocalPort -Unique |
  Sort-Object
if ($ports) { Write-Output ("LISTEN_PORTS=" + (($ports -join ','))) }

$dockersvc = Get-Service -Name docker -ErrorAction SilentlyContinue
if ($dockersvc) {
  $running = @(Get-Process -Name docker -ErrorAction SilentlyContinue).Count
  Write-Output ("DOCKER_RUNNING=" + $running)
} else {
  Write-Output "DOCKER_RUNNING=none"
}
