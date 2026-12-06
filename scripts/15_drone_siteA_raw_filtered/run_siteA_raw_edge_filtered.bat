@echo off
chcp 65001 > nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_siteA_raw_edge_filtered.ps1"
pause
