#define AppName "المروه لايت"
#define AppVer GetEnv("APP_VERSION")

; ملفات تشغيل Visual C++ اللي البرنامج وقاعدة البيانات محتاجينها جنبهم. البرنامج بيحطها في مجلد البناء
; (app/windows/CMakeLists.txt) وبتتنسخ من نسخة الأداة اللي بنت البرنامج، مش من System32.
; جهاز ويندوز نضيف من غير الـredistributable بيفتح البرنامج ويقول VCRUNTIME140_1.dll مش موجود من غير الملفات دي.
#define VCRuntimeDir "..\app\build\windows\x64\runner\Release"

; حزمة من غير الملفات دي = برنامج مش بيفتح عند الناس. البناء بيقف هنا وبيقول السبب.
#if !FileExists(VCRuntimeDir + "\msvcp140.dll")
  #error "msvcp140.dll مش في مجلد بناء الويندوز (app\build\windows\x64\runner\Release). ملفات تشغيل Visual C++ لازم تكون جنب البرنامج قبل ما يتعمل الـSetup."
#endif
#if !FileExists(VCRuntimeDir + "\vcruntime140.dll")
  #error "vcruntime140.dll مش في مجلد بناء الويندوز. ملفات تشغيل Visual C++ لازم تكون جنب البرنامج قبل ما يتعمل الـSetup."
#endif
#if !FileExists(VCRuntimeDir + "\vcruntime140_1.dll")
  #error "vcruntime140_1.dll مش في مجلد بناء الويندوز. ملفات تشغيل Visual C++ لازم تكون جنب البرنامج قبل ما يتعمل الـSetup."
#endif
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
; ملفات التشغيل جنب سيرفر البرنامج وجنب برامج قاعدة البيانات: جهاز نضيف من غير الـredistributable بيقف هنا كمان.
; سطر لكل ملف: Inno بيقرا الـSource كمسار واحد لو مفيش wildcard، فالقوايم المفصولة بفاصلة مش بتنفع هنا.
Source: "{#VCRuntimeDir}\msvcp140.dll"; DestDir: "{app}\server"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\vcruntime140.dll"; DestDir: "{app}\server"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\vcruntime140_1.dll"; DestDir: "{app}\server"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\concrt140.dll"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_1.dll"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_2.dll"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_atomic_wait.dll"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_codecvt_ids.dll"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\vcruntime140.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\vcruntime140_1.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion; Tasks: server
Source: "{#VCRuntimeDir}\concrt140.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_1.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_2.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_atomic_wait.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
Source: "{#VCRuntimeDir}\msvcp140_codecvt_ids.dll"; DestDir: "{app}\server\backend\node_modules\@embedded-postgres\windows-x64\native\bin"; Flags: ignoreversion skipifsourcedoesntexist; Tasks: server
; used from [Code] before the old server is stopped (never installed from here; the copy under server\ is the installed one)
Source: "server\stop-almarwa.ps1"; Flags: dontcopy
; أمر إعادة تعيين كلمة مرور المالك في فولدر التثبيت (محلي بس، بيسأل عن كلمة المرور وهي مستخبية)
Source: "server\reset-owner.cmd"; DestDir: "{app}"; Flags: ignoreversion; Tasks: server
[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"; IconFilename: "{app}\app_icon.ico"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"; IconFilename: "{app}\app_icon.ico"
Name: "{commonstartup}\Almarwa Server"; Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""; Tasks: server
; الأيقونة تحت الساعة: نفس أمر إعادة التعيين من غير ما تفتح البرنامج
Name: "{commonstartup}\Almarwa Server Tray"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\server\almarwa-tray.ps1"""; Tasks: server
[Run]
Filename: "{sys}\ie4uinit.exe"; Parameters: "-show"; Flags: runhidden skipifdoesntexist; StatusMsg: "تحديث أيقونات ويندوز..."
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Almarwa Lite"" dir=in action=allow protocol=TCP localport=3100-3109 profile=private"; Flags: runhidden; Tasks: server
Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""; Flags: nowait runhidden runasoriginaluser; Tasks: server
Filename: "{app}\almarwa_lite.exe"; Description: "تشغيل البرنامج"; Flags: nowait postinstall skipifsilent
[UninstallRun]
; The uninstall removes the program completely. Same order as an upgrade: the firewall rule, then the app's own
; server (its database first), so nothing is left running and no file is held when Windows starts deleting.
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Almarwa Lite"""; Flags: runhidden; RunOnceId: "delfw"
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\server\stop-almarwa.ps1"" ""{app}"" ""{commonappdata}\AlmarwaLite"""; Flags: runhidden; RunOnceId: "stopsrv"
Filename: "taskkill"; Parameters: "/F /T /IM almarwa-node.exe"; Flags: runhidden; RunOnceId: "stopnode"

[UninstallDelete]
; Everything the installer put in the program folder goes, including files an update left behind (logs, an old
; server build). The shop's data is not here: it lives in ProgramData\AlmarwaLite and is removed only when the
; owner answers «نعم» to the question in [Code] below.
Type: filesandordirs; Name: "{app}"

[Code]
// كل ملفات التشغيل اللي البرنامج محتاجها. اللستة دي صريحة عن قصد: أي ملف ناقص معناه برنامج مش بيفتح.
function MissingRuntimeFiles(): String;
var
  names: array of String;
  dirs: array of String;
  i, j: Integer;
begin
  Result := '';
  names := ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'];
  SetArrayLength(dirs, 1);
  dirs[0] := ExpandConstant('{app}');
  if IsTaskSelected('server') then
  begin
    SetArrayLength(dirs, 2);
    dirs[1] := ExpandConstant('{app}\server');
  end;
  for i := 0 to GetArrayLength(dirs) - 1 do
    for j := 0 to GetArrayLength(names) - 1 do
      if not FileExists(AddBackslash(dirs[i]) + names[j]) then
        Result := Result + #13#10 + AddBackslash(dirs[i]) + names[j];
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    if MissingRuntimeFiles() <> '' then
      MsgBox('التثبيت خلص بس البرنامج ناقصه ملفات تشغيل من ويندوز، ومش هيفتح من غيرها:' + #13#10 +
        MissingRuntimeFiles() + #13#10 + #13#10 +
        'شغّل مثبت المروه لايت تاني «Run as administrator». لو الرسالة رجعت تاني، ابعت الصورة دي للدعم الفني.',
        mbError, MB_OK);
end;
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

// ---- Removing the program completely ---------------------------------------------------------------
// The uninstall asks one question in Arabic: keep the shop's data or delete it with the program. The default is
// keep, because deleting items and invoices can never be undone. A silent uninstall (an administrator script)
// never deletes data: it has nobody to ask, so it takes the safe answer.
var
  DeleteShopData: Boolean;

function InitializeUninstall(): Boolean;
begin
  Result := True;
  DeleteShopData := False;
  if UninstallSilent then exit;
  if MsgBox('هتحذف المروه لايت من الجهاز دلوقتي.' + #13#10#13#10 +
            'تحب تحذف معاه بيانات المحل كمان (الأصناف، الفواتير، العملاء، الورديات، النسخ الاحتياطية)؟' + #13#10#13#10 +
            '«لا» = البيانات هتفضل زي ما هي في C:\ProgramData\AlmarwaLite. لو ثبّت البرنامج تاني هتلاقي كل حاجة زي ما هي. (ده الاختيار الافتراضي)' + #13#10 +
            '«نعم» = البيانات هتتمسح خالص ومش هينفع ترجعها.' + #13#10#13#10 +
            'لو مش متأكد: اختار «لا»، ولو عايز تحذفها بعدين اعمل نسخة احتياطية الأول من داخل البرنامج.',
          mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
    DeleteShopData := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var p: String;
begin
  if CurUninstallStep = usPostUninstall then begin
    if DeleteShopData then begin
      // the shop's data: database, backups, log and the saved secret
      p := ExpandConstant('{commonappdata}\AlmarwaLite');
      if DirExists(p) then DelTree(p, True, True, True);
      // the app's own saved settings on this Windows account (server address, light/dark, text size)
      p := ExpandConstant('{userappdata}\AlmarwaLite');
      if DirExists(p) then DelTree(p, True, True, True);
      p := ExpandConstant('{localappdata}\AlmarwaLite');
      if DirExists(p) then DelTree(p, True, True, True);
    end;
  end;
end;
