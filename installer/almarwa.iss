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
[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\almarwa_lite.exe"
[Run]
Filename: "{app}\almarwa_lite.exe"; Description: "تشغيل البرنامج"; Flags: nowait postinstall skipifsilent
