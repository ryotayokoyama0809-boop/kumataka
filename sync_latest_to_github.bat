@echo off
chcp 65001 >nul
set PYTHONUTF8=1
cd /d "%~dp0"

echo ============================================================================
echo Syncing Latest Validated Results (Phase 1-3, Perch Maps, PPTX) to GitHub...
echo ============================================================================

python -c "import shutil, pathlib; gh=pathlib.Path('.'); root=gh.parent; [shutil.rmtree(p, ignore_errors=True) for p in gh.iterdir() if p.name not in ('.git', '.gitignore', 'README.md', 'sync_latest_to_github.bat')]; targets=[('results/45_n7_1to1_and_phase3_no_stem', 'results/45_n7_1to1'), ('results/48_phase2_perch_v3_30m_validation', 'results/48_phase2_perch_v3'), ('results/50_integrated_v3_phase1_phase2_phase3', 'results/50_integrated_v3_phase1_phase2_phase3'), ('results/51_thesis_presentation_pptx', 'results/51_thesis_presentation_pptx'), ('results/52_perch_maps_and_diagnostics', 'results/52_perch_maps_and_diagnostics')]; [shutil.copytree(root/s, gh/d, dirs_exist_ok=True, ignore=shutil.ignore_patterns('*.las','*.laz','*.tif','*.asc','*.shp','*.dbf','*.shx','*.prj','*.cpg','*cell_metrics*.csv','extended_core_10m_grid.csv')) for s, d in targets if (root/s).exists()]; print('Synced latest folders cleanly.')"

if errorlevel 1 (
    echo [ERROR] Python sync failed.
    pause
    exit /b 1
)

git add -A
git status --short
git commit -m "Update to latest validated Phase 1-3 (perch_v3, n=7, 7-zone, PPTX) and remove deprecated analyses"
git push origin main

if errorlevel 1 (
    echo [ERROR] git push failed. Please check credentials or branch.
    pause
    exit /b 1
)

echo.
echo [DONE] GitHub repository updated successfully!
pause
