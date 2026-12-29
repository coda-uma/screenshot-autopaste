@echo off
rem Starts the clipboard watcher hidden in the background (single instance).
start "" wscript.exe //B //Nologo "%~dp0run-hidden.vbs"
