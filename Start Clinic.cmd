@echo off
setlocal
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Start.ps1"
if errorlevel 1 pause
