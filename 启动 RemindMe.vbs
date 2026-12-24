' RemindMe launcher - starts the app window without a console
Option Explicit
Dim sh, fso, baseDir, cmd
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
baseDir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & baseDir & "\launch.ps1"""
sh.Run cmd, 0, False
