#define AppName "المروه لايت"
#define AppVer GetEnv("APP_VERSION")
[Setup]
AppId={{7B1E6C0A-3C58-4E55-9A4E-A1A2A3A4A5A6}
AppName={#AppName}
AppVersion={#AppVer}
DefaultDirName={autopf}\AlmarwaLite
DefaultGroupName={#AppName}
OutputDir=..\dist
OutputBaseFilename=Almarwa-Lite-Setup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\app_icon.ico
Compression=lzma2
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
[Tasks]
Name: "server"; Description: "تثبيت السيرفر على هذا الجهاز (اتركه مفعّل على جهاز المحل الرئيسي فقط)"; GroupDescription: "نوع التثبيت"

[Dirs]
Name: "{commonappdata}\AlmarwaLite"; Permissions: users-modify; Tasks: server
[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "..\app\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "stage\server\*"; DestDir: "{app}\server"; Excludes: "public-key.pem"; Flags: recursesubdirs ignoreversion; Tasks: server
; the vendor public key is always rewritten, also on an upgrade, so an older key can never stay behind
Source: "stage\server\backend\public-key.pem"; DestDir: "{app}\server\backend"; Flags: ignoreversion; Tasks: server
; used from [Code] before the old server is stopped (never installed from here; the copy under server\ is the installed one)
Source: "server\stop-almarwa.ps1"; Flags: dontcopy
[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"; IconFilename: "{app}\app_icon.ico"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"; IconFilename: "{app}\app_icon.ico"
Name: "{commonstartup}\Almarwa Server"; Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""; Tasks: server
[Run]
Filename: "{sys}\ie4uinit.exe"; Parameters: "-show"; Flags: runhidden skipifdoesntexist; StatusMsg: "تحديث أيقونات ويندوز..."
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Almarwa Lite"" dir=in action=allow protocol=TCP localport=3100-3109 profile=private"; Flags: runhidden; Tasks: server
Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""; Flags: nowait runhidden runasoriginaluser; Tasks: server
Filename: "{app}\almarwa_lite.exe"; Description: "تشغيل البرنامج"; Flags: nowait postinstall skipifsilent
[UninstallRun]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Almarwa Lite"""; Flags: runhidden; RunOnceId: "delfw"
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\server\stop-almarwa.ps1"" ""{app}"" ""{commonappdata}\AlmarwaLite"""; Flags: runhidden; RunOnceId: "stopsrv"
Filename: "taskkill"; Parameters: "/F /T /IM almarwa-node.exe"; Flags: runhidden; RunOnceId: "stopnode"

[Code]
// An upgrade must not fail because the old Almarwa server still holds its files. The app's private PostgreSQL keeps
// postgres.exe running from {app}\server, and Windows will not replace a running exe: the Setup then stops with
// "Setup was unable to automatically close all applications (PostgreSQL Server)".
// stop-almarwa.ps1 stops that database (cleanly) and then the node server and the app; it only touches processes
// inside the Almarwa folders, so another PostgreSQL on the same PC is left alone. The data in ProgramData stays.
function StopAlmarwaProcesses(): Boolean;
var
  ps: String;
  psArgs: String;
  rc: Integer;
begin
  ExtractTemporaryFile('stop-almarwa.ps1');
  ps := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  if not FileExists(ps) then
    ps := 'powershell.exe';
  psArgs := '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{tmp}\stop-almarwa.ps1') + '" "' +
            ExpandConstant('{app}') + '" "' + ExpandConstant('{commonappdata}\AlmarwaLite') + '"';
  Result := Exec(ps, psArgs, '', SW_HIDE, ewWaitUntilTerminated, rc);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var rc: Integer;
begin
  StopAlmarwaProcesses();
  // belt and braces, in case PowerShell is blocked by policy: the node server by name, then let Windows release the files
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM almarwa-node.exe', '', SW_HIDE, ewWaitUntilTerminated, rc);
  Sleep(1500);
  Result := '';
end;
