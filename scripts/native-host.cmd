@echo off
@chcp 65001 >nul
setlocal DisableDelayedExpansion
if not defined GB_STATE_DIR set "GB_STATE_DIR=%~dp0."
set "GEMINI_BRIDGE_STATE_DIR=%GB_STATE_DIR%"
"%LOCALAPPDATA%\GeminiBridge\install\venv\Scripts\python.exe" -I -m gemini_bridge.native_host
