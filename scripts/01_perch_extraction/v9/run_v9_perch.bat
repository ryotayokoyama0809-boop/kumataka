@echo off
chcp 65001 > nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_v9_perch.ps1"
explorer.exe "%~dp0las_cloudcompare"
pause
