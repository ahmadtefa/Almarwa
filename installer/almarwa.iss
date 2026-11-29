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
Compression=lzma2
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
[Dirs]
Name: "{commonappdata}\AlmarwaLite"; Permissions: users-modify
[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "stage\server\*"; DestDir: "{app}\server"; Flags: recursesubdirs ignoreversion
[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"
Name: "{commonstartup}\Almarwa Server"; Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""
[Run]
Filename: "wscript.exe"; Parameters: """{app}\server\start-server.vbs"""; Flags: nowait runhidden
Filename: "{app}\almarwa_lite.exe"; Description: "تشغيل البرنامج"; Flags: nowait postinstall skipifsilent
[UninstallRun]
Filename: "taskkill"; Parameters: "/F /IM node.exe /FI ""MODULES eq node.exe"""; Flags: runhidden; RunOnceId: "stopnode"
