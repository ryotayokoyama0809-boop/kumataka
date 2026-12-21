@echo off
chcp 65001 >nul
cd /d "%~dp0"
python overlay_perch_on_1m_species.py
pause
