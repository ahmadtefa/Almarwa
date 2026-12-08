# أيقونة المروه لايت تحت الساعة: فتح البرنامج، إعادة تعيين كلمة مرور المالك، وفصل الأيقونة.
# بتشتغل مخفية مع بداية ويندوز (شورت كت في مجلد Startup) وما بتعملش أي حاجة لوحدها.
# إعادة التعيين محلية بس: بتغيّر صف المالك وبتسجل سطر في سجل العمليات، ومش بتلمس أي بيانات تانية.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$serverDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$appDir = Split-Path -Parent $serverDir
$iconPath = Join-Path $appDir 'app_icon.ico'
$exe = Join-Path $appDir 'almarwa_lite.exe'
$node = Join-Path $serverDir 'almarwa-node.exe'
$resetMjs = Join-Path $serverDir 'reset-owner.mjs'

$ni = New-Object System.Windows.Forms.NotifyIcon
try {
  if (Test-Path $iconPath) { $ni.Icon = New-Object System.Drawing.Icon $iconPath }
  else { $ni.Icon = [System.Drawing.SystemIcons]::Application }
} catch { $ni.Icon = [System.Drawing.SystemIcons]::Application }
$ni.Text = 'Almarwa Lite - المروه لايت'
$ni.Visible = $true

function Show-Balloon([string]$title, [string]$text, [string]$kind) {
  $ni.BalloonTipTitle = $title
  $ni.BalloonTipText = $text
  $ni.BalloonTipIcon = $kind
  $ni.ShowBalloonTip(8000)
}

function Reset-OwnerPassword {
  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'إعادة تعيين كلمة مرور المالك'
  $form.ClientSize = New-Object System.Drawing.Size(420, 190)
  $form.StartPosition = 'CenterScreen'
  $form.FormBorderStyle = 'FixedDialog'
  $form.MaximizeBox = $false; $form.MinimizeBox = $false
  $form.RightToLeft = 'Yes'; $form.RightToLeftLayout = $true

  $l1 = New-Object System.Windows.Forms.Label
  $l1.Text = 'كلمة المرور الجديدة (6 حروف أو أرقام على الأقل):'
  $l1.SetBounds(15, 18, 390, 20); $form.Controls.Add($l1)
  $p1 = New-Object System.Windows.Forms.TextBox
  $p1.UseSystemPasswordChar = $true; $p1.SetBounds(15, 42, 390, 24); $form.Controls.Add($p1)
  $l2 = New-Object System.Windows.Forms.Label
  $l2.Text = 'اكتبها تاني:'
  $l2.SetBounds(15, 74, 390, 20); $form.Controls.Add($l2)
  $p2 = New-Object System.Windows.Forms.TextBox
  $p2.UseSystemPasswordChar = $true; $p2.SetBounds(15, 98, 390, 24); $form.Controls.Add($p2)
  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = 'غيّر كلمة المرور'; $ok.SetBounds(15, 138, 190, 32); $ok.DialogResult = 'OK'; $form.Controls.Add($ok)
  $no = New-Object System.Windows.Forms.Button
  $no.Text = 'إلغاء'; $no.SetBounds(215, 138, 190, 32); $no.DialogResult = 'Cancel'; $form.Controls.Add($no)
  $form.AcceptButton = $ok; $form.CancelButton = $no

  if ($form.ShowDialog() -ne 'OK') { return }
  if ($p1.Text.Length -lt 6) {
    [System.Windows.Forms.MessageBox]::Show('كلمة المرور لازم 6 حروف أو أرقام على الأقل. مفيش حاجة اتغيرت.', 'المروه لايت') | Out-Null; return
  }
  if ($p1.Text -ne $p2.Text) {
    [System.Windows.Forms.MessageBox]::Show('الكلمتين مش زي بعض. اكتبهم تاني.', 'المروه لايت') | Out-Null; return
  }

  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $node
  $psi.Arguments = '"' + $resetMjs + '" --reset-owner-password'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  try {
    $proc = [System.Diagnostics.Process]::Start($psi)
    # كلمة المرور بتروح على الـ stdin، مش في سطر الأوامر: مش بتظهر في قائمة العمليات
    $proc.StandardInput.WriteLine($p1.Text); $proc.StandardInput.Close()
    $out = $proc.StandardOutput.ReadToEnd().Trim(); $err = $proc.StandardError.ReadToEnd().Trim()
    $proc.WaitForExit()
  } catch {
    [System.Windows.Forms.MessageBox]::Show("مقدرتش أشغّل أمر إعادة التعيين: $($_.Exception.Message)", 'المروه لايت') | Out-Null; return
  }
  $msg = if ($out) { $out } elseif ($err) { $err } else { 'مفيش رد من أمر إعادة التعيين. جرّب من reset-owner.cmd في فولدر التثبيت.' }
  [System.Windows.Forms.MessageBox]::Show($msg, 'المروه لايت') | Out-Null
  if ($proc.ExitCode -eq 0) { Show-Balloon 'المروه لايت' 'اتغيّرت كلمة مرور المالك.' 'Info' }
  else { Show-Balloon 'المروه لايت' 'كلمة المرور ما اتغيرتش. اقرا الرسالة اللي ظهرت.' 'Warning' }
}

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add('فتح المروه لايت')
$miOpen.add_Click({ try { Start-Process -FilePath $exe } catch { Show-Balloon 'المروه لايت' "مقدرتش أفتح البرنامج: $($_.Exception.Message)" 'Error' } })
$miReset = $menu.Items.Add('إعادة تعيين كلمة مرور المالك')
$miReset.add_Click({ Reset-OwnerPassword })
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$miExit = $menu.Items.Add('فصل الأيقونة (السيرفر بيفضل شغال)')
$miExit.add_Click({ $ni.Visible = $false; $script:quit = $true })

$ni.ContextMenuStrip = $menu
$ni.add_DoubleClick({ try { Start-Process -FilePath $exe } catch { } })

$script:quit = $false
while (-not $script:quit) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 400 }
$ni.Dispose()
