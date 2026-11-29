' Runs start-server.cmd with no console window; does nothing if the server already answers.
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dataDir = sh.ExpandEnvironmentStrings("%ProgramData%") & "\AlmarwaLite"
If Not fso.FolderExists(dataDir) Then fso.CreateFolder(dataDir)
sh.Run """" & fso.GetParentFolderName(WScript.ScriptFullName) & "\start-server.cmd""", 0, False
