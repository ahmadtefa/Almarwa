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
Filename: "taskkill"; Parameters: "/F /T /IM almarwa-node.exe"; Flags: runhidden; RunOnceId: "stopnode"

[Code]
// An upgrade must not fail because the old Almarwa server still holds its files; only Almarwa's own process is stopped.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var rc: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM almarwa-node.exe', '', SW_HIDE, ewWaitUntilTerminated, rc);
  Result := '';
end;
