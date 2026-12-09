@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
set "SRC=%~dp0.."

echo ================================================================
echo  GitHub update: sync latest images, remove old ones, commit ^& push
echo ================================================================

REM ---- 1. Sync latest images from working folders to github\results ----
if not exist "results\21_drone_perches" mkdir "results\21_drone_perches"
if not exist "results\22_drone_horizontal_void" mkdir "results\22_drone_horizontal_void"
if not exist "results\23_chm_515_dbh60" mkdir "results\23_chm_515_dbh60"
if not exist "results\24_perch_vs_species" mkdir "results\24_perch_vs_species"

copy /y "%SRC%\drone_perch_wide_area\maps\Drone_Perches_PointMap_NoEdgeBuffer_P99Full.png" "results\21_drone_perches\" >nul
copy /y "%SRC%\drone_perch_wide_area\maps\Drone_Perches_10m_Density_Map.png" "results\21_drone_perches\" >nul

copy /y "%SRC%\drone_horizontal_void_layers\maps\*.png" "results\22_drone_horizontal_void\" >nul

copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_CHM_Map.png" "results\23_chm_515_dbh60\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_5to15m_Void_Overlay.png" "results\23_chm_515_dbh60\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_DBH60cm_BigTrees_WithPlots.png" "results\23_chm_515_dbh60\" >nul

copy /y "%SRC%\drone_perch_vs_species\maps\SiteA_vs_SiteB_Perch_on_Species_Overlay.png" "results\24_perch_vs_species\" >nul

REM ---- 2. Remove superseded images ----
del /q "results\22_drone_horizontal_void\SiteA_vs_SiteB_5mStrata_Horizontal_Connectivity.png" 2>nul
del /q "results\22_drone_horizontal_void\SiteA_vs_SiteB_4Strata_Horizontal_Connectivity.png" 2>nul
del /q "results\23_chm_515_dbh60\SiteA_vs_SiteB_DBH60cm_BigTrees_Map.png" 2>nul

REM ---- 3. Pull remote changes, commit and push ----
git add -A
git commit -m "Update README and results: perch maps, horizontal void strata (5-color), CHM/5-15m overlay, DBH60cm trees with plots, perch vs species"
git pull --rebase --autostash origin main
git push -u origin main
if errorlevel 1 (
    echo.
    echo [WARN] git push failed. Check network / credentials / branch, then run: git push
) else (
    echo.
    echo [DONE] GitHub updated.
)
pause
