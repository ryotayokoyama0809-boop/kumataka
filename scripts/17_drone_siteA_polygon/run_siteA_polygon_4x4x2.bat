@echo off
chcp 65001 > nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_siteA_polygon_4x4x2.ps1"
pause
