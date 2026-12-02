import { Injectable } from '@nestjs/common';
import { spawn } from 'node:child_process';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { audit } from '../common/audit';

/** The standard ESC/POS drawer pulse: ESC p 0 25 250. */
export const DRAWER_PULSE_HEX = '1B700019FA';

/** PowerShell that sends the pulse bytes RAW to a Windows printer by its name (the drawer is plugged into the receipt printer). */
export function pulseScript(printer: string): string {
  const safe = printer.replace(/'/g, "''");
  return `$ErrorActionPreference='Stop'
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public class RawP {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)] public class DOCINFO { [MarshalAs(UnmanagedType.LPStr)] public string pDocName; [MarshalAs(UnmanagedType.LPStr)] public string pOutputFile; [MarshalAs(UnmanagedType.LPStr)] public string pDataType; }
  [DllImport("winspool.Drv", EntryPoint="OpenPrinterA", SetLastError=true, CharSet=CharSet.Ansi)] public static extern bool OpenPrinter(string n, out IntPtr h, IntPtr d);
  [DllImport("winspool.Drv", SetLastError=true)] public static extern bool ClosePrinter(IntPtr h);
  [DllImport("winspool.Drv", EntryPoint="StartDocPrinterA", SetLastError=true, CharSet=CharSet.Ansi)] public static extern bool StartDocPrinter(IntPtr h, int l, [In, MarshalAs(UnmanagedType.LPStruct)] DOCINFO di);
  [DllImport("winspool.Drv", SetLastError=true)] public static extern bool EndDocPrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)] public static extern bool StartPagePrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)] public static extern bool EndPagePrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)] public static extern bool WritePrinter(IntPtr h, byte[] b, int c, out int w);
}
'@
$h=[IntPtr]::Zero
if (-not [RawP]::OpenPrinter('${safe}', [ref]$h, [IntPtr]::Zero)) { throw 'OPEN' }
$d = New-Object RawP+DOCINFO; $d.pDocName='drawer'; $d.pDataType='RAW'
[void][RawP]::StartDocPrinter($h,1,$d); [void][RawP]::StartPagePrinter($h)
$b=[byte[]](0x1B,0x70,0x00,0x19,0xFA); $w=0
$ok=[RawP]::WritePrinter($h,$b,$b.Length,[ref]$w)
[void][RawP]::EndPagePrinter($h); [void][RawP]::EndDocPrinter($h); [void][RawP]::ClosePrinter($h)
if (-not $ok) { throw 'WRITE' }`;
}

type Runner = (printer: string) => Promise<void>;

/** Runs the script on Windows only. Never throws into a sale: the caller decides what to show. */
const windowsRunner: Runner = printer => new Promise((resolve, reject) => {
  const ps = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', '-'], { windowsHide: true });
  let err = '';
  ps.stderr.on('data', d => { err += d; });
  ps.on('error', reject);
  ps.on('close', code => (code === 0 ? resolve() : reject(new Error(err.trim() || `exit ${code}`))));
  ps.stdin.end(pulseScript(printer));
});

@Injectable()
export class DrawerService {
  constructor(private db: PrismaService) {}
  /** For tests: replace what really talks to the printer. */
  runner: Runner = windowsRunner;
  platform: string = process.platform;

  async open(auto: boolean) {
    const rows = await this.db.setting.findMany({ where: { key: { in: ['drawerAutoOpen', 'drawerPrinter'] } } });
    const m = new Map(rows.map(r => [r.key, r.value]));
    if (auto && m.get('drawerAutoOpen') !== '1') return { opened: false, reason: 'OFF' };
    const printer = (m.get('drawerPrinter') ?? '').trim();
    if (!printer) fail('اسم طابعة الدرج مش متسجل.', 'اكتب اسم الطابعة اللي الدرج متوصل بيها في الإعدادات (زي ما هو ظاهر في ويندوز).', 409);
    if (this.platform !== 'win32') fail('فتح الدرج بيشتغل على جهاز المحل (ويندوز) بس.', 'شغّل الأمر من البرنامج المثبت على جهاز المحل.', 409);
    try { await this.runner(printer); } catch {
      fail('الدرج ما اتفتحش.', 'اتأكد إن الدرج متوصل بالطابعة وإن اسم الطابعة في الإعدادات مطابق للي في ويندوز، وإن الطابعة شغالة. البيع نفسه اتسجل عادي.', 502);
    }
    await audit(this.db, { action: 'drawer_open', detail: auto ? 'فتح تلقائي مع البيع' : 'فتح يدوي' });
    return { opened: true };
  }
}
