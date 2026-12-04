# Saves a PNG of the running Almarwa Lite window, as the person in front of the PC sees it.
# PrintWindow works for a composited (D3D) Flutter window; when it comes back black the
# screen region of the window is copied instead. Nothing here touches the app itself.
param(
  [string]$Name = 'shot',
  [string]$Out = '.',
  [string]$Proc = 'almarwa_lite'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class ShotWin {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@

$p = Get-Process -Name $Proc -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) { Write-Error "no visible window for process '$Proc'"; exit 1 }
$h = $p.MainWindowHandle
[ShotWin]::ShowWindow($h, 9) | Out-Null          # SW_RESTORE
[ShotWin]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 500

$r = New-Object ShotWin+RECT
[ShotWin]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.Right - $r.Left
$hh = $r.Bottom - $r.Top
if ($w -le 0 -or $hh -le 0) { Write-Error "window has no size ($w x $hh)"; exit 1 }

$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
$printed = [ShotWin]::PrintWindow($h, $hdc, 2)   # PW_RENDERFULLCONTENT
$g.ReleaseHdc($hdc)

# A black frame means the compositor did not hand over its surface: take the screen instead.
$bright = 0
for ($x = 5; $x -lt $w; $x += [Math]::Max(1, [int]($w / 12))) {
  for ($y = 5; $y -lt $hh; $y += [Math]::Max(1, [int]($hh / 12))) {
    $c = $bmp.GetPixel($x, $y)
    if (($c.R + $c.G + $c.B) -gt 24) { $bright++ }
  }
}
if (-not $printed -or $bright -lt 3) {
  $g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size($w, $hh)))
  Write-Host "captured from the screen ($w x $hh)"
} else {
  Write-Host "captured with PrintWindow ($w x $hh)"
}

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$path = Join-Path $Out "$Name.png"
$bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host "saved $path"
exit 0
