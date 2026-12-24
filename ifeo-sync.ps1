# Keeps one Image File Execution Options (IFEO) entry per Claude Code version downloaded by the Claude desktop app,
# so that Windows starts claude-trap.exe in place of exactly those claude.exe files. The app's files are not touched.
# install.ps1 copies this script to "Program Files\claude-trap" and runs it from there. Writing to HKLM needs admin.
#   (no switch)  add entries for new versions, drop entries for deleted ones
#   -Watch       the same, repeated every -Interval seconds (used by the scheduled task)
#   -Remove      delete all claude-trap entries
# The filter has to be the full path: Windows compares it as plain text (no wildcards), and the desktop app's own
# program is called Claude.exe too. Never put a Debugger value directly on the claude.exe key.
param(
  [string[]]$Roots,
  [string]$Launcher = (Join-Path $PSScriptRoot 'claude-trap.exe'),
  [string]$Key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\claude.exe',
  [string]$Log = (Join-Path $PSScriptRoot 'ifeo.log'),
  [int]$Interval = 10,
  [switch]$Watch,
  [switch]$Remove
)
$ErrorActionPreference = 'Stop'
function L($m) {
  $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m"
  if ((Test-Path -LiteralPath $Log) -and (Get-Item -LiteralPath $Log).Length -gt 1MB) { Move-Item -LiteralPath $Log "$Log.old-1" -Force }
  $line | Out-File -LiteralPath $Log -Append -Encoding utf8
  if (-not $Watch) { Write-Host $line }  # not to the pipeline: it would become part of the return value of Test-Binary
}

function Get-Entries {
  if (Test-Path -LiteralPath $Key) { Get-ChildItem -LiteralPath $Key | Where-Object { $_.PSChildName -like 'claude-trap-*' } }
}

# One root per line; install.ps1 writes this file because the task runs as SYSTEM and cannot see the user's %LOCALAPPDATA%.
if (-not $Roots) {
  $cfg = Join-Path $PSScriptRoot 'roots.txt'
  if (Test-Path -LiteralPath $cfg) { $Roots = Get-Content -LiteralPath $cfg -Encoding UTF8 | Where-Object { $_ } }
}

# <root>\<version>\<first 12 hex digits of sha256>\claude.exe; older app versions: <root>\<version>\claude.exe
$pathPattern = '\\claude-code\\\d+\.\d+\.\d+[^\\]*\\([0-9a-f]{12}\\)?claude\.exe$'
function Get-Binaries {
  foreach ($r in $Roots) {
    foreach ($dir in @(Get-Item -Path $r -ErrorAction SilentlyContinue)) {
      Get-Item -Path (Join-Path $dir.FullName '*\claude.exe'), (Join-Path $dir.FullName '*\*\claude.exe') -ErrorAction SilentlyContinue |
        Where-Object { $_.Length -gt 5MB -and $_.FullName -match $pathPattern }
    }
  }
}

$rejected = @{}
function Test-Binary($file) {
  # A file that is still being downloaded has no valid signature yet: it is looked at again once it changes.
  $stamp = "$($file.Length) $($file.LastWriteTimeUtc.Ticks)"
  if ($rejected[$file.FullName] -eq $stamp) { return $false }
  try { $sig = Get-AuthenticodeSignature -LiteralPath $file.FullName; $status = "$($sig.Status)" } catch { return $false }  # locked: retry
  if ($status -eq 'Valid' -and $sig.SignerCertificate.Subject -match '(^|, )O="Anthropic, PBC"(,|$)') { return $true }
  $rejected[$file.FullName] = $stamp
  L "skipped, not signed by Anthropic (or not complete yet): $($file.FullName) [$status]"
  return $false
}

function Sync-Entries {
  $debugger = "`"$Launcher`" --trap-ifeo"
  $files = @(Get-Binaries)
  $have = @{}
  foreach ($e in @(Get-Entries)) {
    $path = "$($e.GetValue('FilterFullPath'))"
    if ($e.GetValue('Debugger') -ne $debugger -or $have.ContainsKey($path) -or -not (Test-Path -LiteralPath $path)) {
      Remove-Item -LiteralPath $e.PSPath -Recurse -Force
      L "removed entry: $path"
    } else { $have[$path] = $true }
  }
  foreach ($f in $files) {
    if ($have.ContainsKey($f.FullName) -or -not (Test-Binary $f)) { continue }
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    if ((Get-Item -LiteralPath $Key).Property -contains 'Debugger') { throw 'the claude.exe key already has a Debugger value from something else, nothing changed' }
    $sub = "$Key\claude-trap-$([guid]::NewGuid().ToString('N'))"
    New-Item -Path $sub | Out-Null
    # The path goes first: an entry with a Debugger but no path must never exist.
    New-ItemProperty -LiteralPath $sub -Name FilterFullPath -PropertyType String -Value $f.FullName | Out-Null
    New-ItemProperty -LiteralPath $sub -Name Debugger -PropertyType String -Value $debugger | Out-Null
    New-ItemProperty -LiteralPath $Key -Name UseFilter -PropertyType DWord -Value 1 -Force | Out-Null
    L "added entry: $($f.FullName)"
  }
}

if ($Remove) {
  Get-Entries | ForEach-Object { Remove-Item -LiteralPath $_.PSPath -Recurse -Force }
  if ((Test-Path -LiteralPath $Key) -and -not (Get-ChildItem -LiteralPath $Key)) {
    Remove-ItemProperty -LiteralPath $Key -Name UseFilter -ErrorAction SilentlyContinue
    if (-not (Get-Item -LiteralPath $Key).Property) { Remove-Item -LiteralPath $Key -Force }
  }
  L 'removed all claude-trap entries'
  exit 0
}
if (-not (Test-Path -LiteralPath $Launcher)) { L "ERROR missing $Launcher"; exit 1 }
if (-not $Roots) { L 'ERROR no folders to look in (roots.txt)'; exit 1 }
if (-not $Watch) {
  try { Sync-Entries } catch { L "ERROR $($_.Exception.Message)"; exit 1 }
  if (-not @(Get-Entries).Count) { L 'ERROR no Claude Code found: open the Code tab in the app once, then run this again'; exit 2 }
  exit 0
}
$last = ''
while ($true) {
  try { Sync-Entries; $last = '' } catch { if ($_.Exception.Message -ne $last) { $last = $_.Exception.Message; L "ERROR $last" } }
  Start-Sleep -Seconds $Interval
}
