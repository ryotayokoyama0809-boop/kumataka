@echo off
chcp 65001 > nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0plot_wide_area_map.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0plot_3d_and_cross_section.ps1"
pause
