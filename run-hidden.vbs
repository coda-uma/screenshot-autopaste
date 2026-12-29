' Launches the clipboard watcher with no console window.
' wscript.exe is a GUI-subsystem host, so PowerShell's console is never created.
Option Explicit
Dim shell, scriptDir, ps1, cmd
Set shell = CreateObject("WScript.Shell")
scriptDir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\"))
ps1 = scriptDir & "screenshot-autopaste.ps1"
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """ -VerboseLog"
shell.Run cmd, 0, False
