' Starts the Almarwa server with a normal user token.
' PostgreSQL refuses to run inside an elevated process ("Execution of PostgreSQL by a user with
' administrative permissions is not permitted"), so when this script is called from an elevated
' process - the Setup's own "Run" line, or a PC where UAC is turned off - it re-launches itself
' with a basic-user token and starts the server from there.
Option Explicit
Dim sh, fso, here, dataDir, q, inner, rc
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
here = fso.GetParentFolderName(WScript.ScriptFullName)
dataDir = sh.ExpandEnvironmentStrings("%ProgramData%") & "\AlmarwaLite"
If Not fso.FolderExists(dataDir) Then fso.CreateFolder(dataDir)

' the re-launched copy runs with the basic-user token: this is the real start
If WScript.Arguments.Named.Exists("basic") Then
  sh.Run """" & here & "\start-server.cmd""", 0, False
  WScript.Quit 0
End If

If IsElevated() Then
  q = Chr(34)
  inner = q & "wscript.exe " & q & q & WScript.ScriptFullName & q & q & " /basic" & q
  On Error Resume Next
  sh.Run "runas.exe /trustlevel:0x20000 " & inner, 0, False
  rc = Err.Number
  On Error GoTo 0
  ' the basic-user copy has 60 seconds to bring the server up; if it does not, try a plain start
  If rc = 0 Then
    If WaitPing(60) Then WScript.Quit 0
  End If
End If

sh.Run """" & here & "\start-server.cmd""", 0, False

Function IsElevated()
  Dim code
  IsElevated = False
  On Error Resume Next
  code = sh.Run("cmd.exe /c whoami /groups | find ""S-1-16-12288"" >nul 2>&1", 0, True)
  On Error GoTo 0
  If code = 0 Then IsElevated = True
End Function

' True when something answers /ping on the server ports.
Function WaitPing(seconds)
  Dim http, i, port
  WaitPing = False
  For i = 1 To seconds
    For port = 3100 To 3109
      On Error Resume Next
      Set http = CreateObject("MSXML2.ServerXMLHTTP.6.0")
      http.setTimeouts 500, 500, 500, 500
      http.open "GET", "http://127.0.0.1:" & port & "/ping", False
      http.send
      If Err.Number = 0 Then
        If http.status = 200 Then
          If InStr(http.responseText, "almarwa") > 0 Then
            On Error GoTo 0
            WaitPing = True
            Exit Function
          End If
        End If
      End If
      Err.Clear
      On Error GoTo 0
    Next
    WScript.Sleep 1000
  Next
End Function
