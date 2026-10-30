@echo off
setlocal DisableDelayedExpansion
color 07
set "IRC_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "IRC_PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%~dp0game_chat_diagnostics.ps1" (
  echo game_chat_diagnostics.ps1 is missing. Extract the complete ZIP first.
  pause
  exit /b 1
)
"%IRC_PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0game_chat_diagnostics.ps1"
if errorlevel 1 pause
endlocal
