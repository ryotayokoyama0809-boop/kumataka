@echo off
chcp 65001 >nul
cd /d "%~dp0"
python build_1m_species_and_reanalyze.py
pause
