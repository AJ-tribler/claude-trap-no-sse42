# Installs claude-trap for the Code tab of the Claude desktop app. Run it as your normal user; Windows asks for
# administrator rights once.
#   powershell -ExecutionPolicy Bypass -File install.ps1              install / update
#   powershell -ExecutionPolicy Bypass -File install.ps1 -NoTask      no background task; run install.ps1 again after
#                                                                     every Claude Code update
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Uninstall   remove everything
# What it does: builds claude-trap.exe, puts it in "Program Files\claude-trap" (only administrators can write there)
# and registers the task "claude-trap" (SYSTEM), which keeps the registry entries up to date, see ifeo-sync.ps1.
param([switch]$NoTask, [switch]$Uninstall, [switch]$Elevated, [string]$LocalApp = $env:LOCALAPPDATA, [string]$RoamApp = $env:APPDATA)
$ErrorActionPreference = 'Stop'
$task = 'claude-trap'
$dest = Join-Path $env:ProgramFiles 'claude-trap'
$roots = "$LocalApp\Claude-Data\claude_*\claude-code", "$RoamApp\Claude\claude-code", "$LocalApp\Packages\Claude_*\LocalCache\Roaming\Claude\claude-code"

if (-not $Elevated) {
  # Clean up after the old method (patch-claude-app.ps1 / autopatch.ps1), which replaced claude.exe with the launcher.
  # The app now restores the file by itself, so all that is left to do is put the originals back.
  if (Get-ScheduledTask -TaskName 'Claude autopatch' -ErrorAction SilentlyContinue) {
    try {
      Stop-ScheduledTask -TaskName 'Claude autopatch' -ErrorAction SilentlyContinue
      Disable-ScheduledTask -TaskName 'Claude autopatch' | Out-Null
      'Old task "Claude autopatch" disabled.'
    } catch { Write-Warning "Could not disable the old task 'Claude autopatch': $($_.Exception.Message)" }
  }
  foreach ($real in @(Get-Item -Path $roots -ErrorAction SilentlyContinue | Get-ChildItem -Recurse -Filter claude-real.exe -File)) {
    $exe = Join-Path $real.DirectoryName 'claude.exe'
    try {
      if ((Test-Path -LiteralPath $exe) -and (Get-Item -LiteralPath $exe).Length -gt 5MB) { Remove-Item -LiteralPath $real.FullName -Force }
      else {
        if (Test-Path -LiteralPath $exe) { Rename-Item -LiteralPath $exe "claude.exe.old-$(Get-Date -Format yyyyMMddHHmmss)" }
        Rename-Item -LiteralPath $real.FullName 'claude.exe'
      }
      "Original restored: $exe"
    } catch { Write-Warning "$exe : $($_.Exception.Message)" }
  }

  $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Elevated -LocalApp `"$LocalApp`" -RoamApp `"$RoamApp`""
  if ($NoTask) { $a += ' -NoTask' }
  if ($Uninstall) { $a += ' -Uninstall' }
  try { $p = Start-Process powershell -Verb RunAs -Wait -PassThru -ArgumentList $a } catch { Write-Warning "Administrator step was not started: $($_.Exception.Message)"; exit 1 }
  if ($p.ExitCode -ne 0) { Write-Warning "Administrator step failed (code $($p.ExitCode)). Details: $dest\install.log"; exit 1 }
  if ($Uninstall) { 'Removed.' } else { "Installed in $dest. Check it with: powershell -ExecutionPolicy Bypass -File test.ps1" }
  exit 0
}

$transcript = $null
try {
  if (-not (Test-Path -LiteralPath $dest)) { New-Item -ItemType Directory $dest | Out-Null }
  Start-Transcript -Path (Join-Path $dest 'install.log') -Force | Out-Null; $transcript = $true

  if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $task
    Unregister-ScheduledTask -TaskName $task -Confirm:$false
  }

  if ($Uninstall) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'ifeo-sync.ps1') -Remove -Log (Join-Path $dest 'ifeo.log')
    if ($LASTEXITCODE -ne 0) { throw 'removing the registry entries failed' }
    Stop-Transcript | Out-Null; $transcript = $null
    # The launcher of an open Code session is still in use; it goes away with the folder next time.
    Get-ChildItem -LiteralPath $dest | Remove-Item -Force -ErrorAction SilentlyContinue
    if (-not (Get-ChildItem -LiteralPath $dest)) { Remove-Item -LiteralPath $dest -Force }
    exit 0
  }

  $csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
  $exe = Join-Path $dest 'claude-trap.exe'
  $new = Join-Path $dest 'claude-trap-new.exe'
  & $csc /nologo /O+ /platform:x64 "/out:$new" (Join-Path $PSScriptRoot 'claude_trap.cs')
  if ($LASTEXITCODE -ne 0) { throw 'build failed' }
  Get-ChildItem -LiteralPath $dest -Filter '*.old-*' | Remove-Item -Force -ErrorAction SilentlyContinue
  # An exe in use cannot be overwritten, but it can be renamed; open sessions keep running on the old one.
  if (Test-Path -LiteralPath $exe) { Rename-Item -LiteralPath $exe "claude-trap.exe.old-$(Get-Date -Format yyyyMMddHHmmss)" }
  Rename-Item -LiteralPath $new 'claude-trap.exe'
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ifeo-sync.ps1') $dest -Force
  $roots | Out-File -LiteralPath (Join-Path $dest 'roots.txt') -Encoding utf8

  $sync = Join-Path $dest 'ifeo-sync.ps1'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $sync
  $code = $LASTEXITCODE
  if ($code -eq 1 -or ($code -ne 0 -and $NoTask)) { throw "ifeo-sync.ps1 failed ($code)" }

  if (-not $NoTask) {
    $ps = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    $action = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$sync`" -Watch"
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $task -Action $action -Trigger (New-ScheduledTaskTrigger -AtStartup) -Settings $settings `
      -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest) `
      -Description 'Registers claude-trap for new Claude Code versions downloaded by the Claude app (CPUs without SSE4.2).' | Out-Null
    Start-ScheduledTask -TaskName $task
  }
  "Installed in $dest"
  exit 0
} catch { "ERROR $($_.Exception.Message)"; exit 1 }
finally { if ($transcript) { Stop-Transcript | Out-Null } }
