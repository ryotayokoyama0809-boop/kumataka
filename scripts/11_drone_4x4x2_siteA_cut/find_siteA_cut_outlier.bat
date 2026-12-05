@echo off
chcp 65001 > nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0find_siteA_cut_outlier.ps1"
pause
