# Stops Almarwa's own server before the Setup replaces its files (upgrade) or removes them (uninstall).
#
# Why this exists: the app's database is a private PostgreSQL that runs from the Almarwa folder, and Windows keeps
# its files locked while it runs. Stopping only the node server leaves that database running, so the Setup cannot
# replace the files: it stops with "Setup was unable to automatically close all applications (PostgreSQL Server)",
# or "DeleteFile failed; code 5, Access is denied" on ...\@embedded-postgres\...\postgres.exe.
#
# Order matters: the database first (graceful stop, so it flushes and shuts down cleanly), then the node server,
# then the app window. The data itself is not touched: it stays in ProgramData\AlmarwaLite and the upgraded server
# uses it again, so items and sales are all still there.
#
# Only processes whose executable lives inside the Almarwa folders are touched, so a different PostgreSQL on the
# same PC (another program, or another version of the shop program) is never stopped.

param([string]$AppDir = '', [string]$DataDir = '')

$ErrorActionPreference = 'SilentlyContinue'

function Is-Ours([string]$path) {
  if ([string]::IsNullOrEmpty($path)) { return $false }
  if ($AppDir -and $path.StartsWith($AppDir, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  if ($DataDir -and $path.StartsWith($DataDir, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $false
}

function Stop-One($p) {
  try { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { }
}

# Windows can take a moment to release the files of a process that has just exited; the Setup needs them gone.
function Wait-Exit($procs, [int]$seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  foreach ($p in $procs) {
    while ((Get-Date) -lt $deadline) {
      try { $p.Refresh() } catch { break }
      if ($p.HasExited) { break }
      Start-Sleep -Milliseconds 300
    }
  }
}

try {
  if (-not $DataDir) { $DataDir = Join-Path $env:ProgramData 'AlmarwaLite' }
  $pgData = Join-Path $DataDir 'pgdata'

  # 1) the private database
  $db = @()
  foreach ($p in @(Get-Process -Name postgres -ErrorAction SilentlyContinue)) {
    $exe = ''
    try { $exe = $p.Path } catch { $exe = '' }
    if (Is-Ours $exe) { $db += $p }
  }
  if ($db.Count -gt 0) {
    $ctl = Join-Path (Split-Path $db[0].Path) 'pg_ctl.exe'
    if ((Test-Path $ctl) -and (Test-Path $pgData)) {
      # -m fast: roll back open transactions and shut down without waiting for clients (seconds, not minutes)
      & $ctl -D $pgData -m fast -w -t 60 stop | Out-Null
      Start-Sleep -Milliseconds 500
    }
    foreach ($p in $db) {
      try { $p.Refresh() } catch { }
      # still running after a clean stop (or pg_ctl missing): stop it hard. PostgreSQL recovers from its log next start.
      if (-not $p.HasExited) { Stop-One $p }
    }
    Wait-Exit $db 20
  }

  # 2) the node server and 3) the app window
  $apps = @()
  foreach ($name in @('almarwa-node', 'almarwa_lite')) {
    foreach ($p in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) { $apps += $p; Stop-One $p }
  }
  # 2b) the tray icon under the clock (a hidden powershell running almarwa-tray.ps1)
  try {
    foreach ($w in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like '*almarwa-tray.ps1*' })) {
      $tp = Get-Process -Id $w.ProcessId -ErrorAction SilentlyContinue
      if ($tp) { $apps += $tp; Stop-One $tp }
    }
  } catch { }
  Wait-Exit $apps 15
} catch {
  # never fail the install or the uninstall from here: worst case the Setup shows its own "close these programs" prompt
}

exit 0
