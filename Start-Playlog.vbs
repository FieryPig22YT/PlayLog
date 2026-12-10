Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
root = fso.GetParentFolderName(WScript.ScriptFullName)
exe = root & "\Playlog.exe"
If fso.FileExists(exe) Then
  shell.Run """" & exe & """ --background", 0, False
Else
  shell.Run "powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & root & "\Start-Playlog.ps1""", 0, False
End If
