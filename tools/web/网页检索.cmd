@echo off
setlocal
chcp 65001 >nul
set "PY=%LOCALAPPDATA%\GeminiBridge\install\venv\Scripts\python.exe"
if defined GEMINI_BRIDGE_INSTALL_DIR set "PY=%GEMINI_BRIDGE_INSTALL_DIR%\venv\Scripts\python.exe"
if not exist "%PY%" set "PY=python"
"%PY%" -B -X utf8 "%~dp0net.py"
pause
