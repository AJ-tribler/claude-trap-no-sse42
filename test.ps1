# Runs every Claude Code version the desktop app has downloaded with --version and checks that it answered
# AND that it really went through claude-trap (new lines in the launcher's log).
$log = Join-Path $env:TEMP 'claude-trap.log'
$roots = "$env:LOCALAPPDATA\Claude-Data\claude_*\claude-code", "$env:APPDATA\Claude\claude-code", "$env:LOCALAPPDATA\Packages\Claude_*\LocalCache\Roaming\Claude\claude-code"
$files = @(Get-Item -Path $roots -ErrorAction SilentlyContinue | Get-ChildItem -Recurse -Filter claude.exe -File)
if (-not $files) { 'No Claude Code found: open the Code tab in the app once.'; exit 1 }
$bad = 0
foreach ($f in $files) {
  $before = if (Test-Path $log) { (Get-Item $log).Length } else { 0 }
  $r = (& $f.FullName --version 2>&1 | Out-String).Trim(); $code = $LASTEXITCODE
  $via = $false
  if (Test-Path $log) {
    $s = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    try { if ($s.Length -lt $before) { $before = 0 }; $s.Position = $before; $via = (New-Object IO.StreamReader($s)).ReadToEnd().Contains($f.FullName) } finally { $s.Close() }
  }
  $ok = $code -eq 0 -and $r -match '^\d+\.\d+\.\d+' -and $via
  if (-not $ok) { $bad++ }
  "$(if ($ok) { 'OK  ' } else { 'FAIL' }) $r (exit code $code, through claude-trap: $via) $($f.FullName)"
}
exit $bad
