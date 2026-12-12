@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
set "SRC=%~dp0.."

echo ================================================================
echo  GitHub update: sync latest images, remove old ones, commit ^& push
echo ================================================================

REM ---- 1. Sync latest images from working folders to github\results ----
if not exist "results\19_drone_p99_final" mkdir "results\19_drone_p99_final"
if not exist "results\21_drone_perches" mkdir "results\21_drone_perches"
if not exist "results\22_drone_horizontal_void" mkdir "results\22_drone_horizontal_void"
if not exist "results\23_chm_515_dbh60" mkdir "results\23_chm_515_dbh60"
if not exist "results\24_perch_vs_species" mkdir "results\24_perch_vs_species"
if not exist "results\25_drone_vs_mapry_v2" mkdir "results\25_drone_vs_mapry_v2"
if not exist "results\26_void_0to10m" mkdir "results\26_void_0to10m"
if not exist "results\27_terrain_slope" mkdir "results\27_terrain_slope"
if not exist "results\28_understory_3d_dtm" mkdir "results\28_understory_3d_dtm"

copy /y "%SRC%\drone_perch_wide_area\maps\Drone_Perches_PointMap_NoEdgeBuffer_P99Full.png" "results\21_drone_perches\" >nul
copy /y "%SRC%\drone_perch_wide_area\maps\Drone_Perches_10m_Density_Map.png" "results\21_drone_perches\" >nul

copy /y "%SRC%\drone_horizontal_void_layers\maps\*.png" "results\22_drone_horizontal_void\" >nul

copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_CHM_Map.png" "results\23_chm_515_dbh60\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_5to15m_Void_Overlay_ColorCoded.png" "results\23_chm_515_dbh60\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_DBH60cm_BigTrees_WithPlots.png" "results\23_chm_515_dbh60\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\Drone_vs_Mapry_4x4x2_Correlation_With_2_1_v2_GroundDTM.png" "results\25_drone_vs_mapry_v2\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_0to10m_Void_Overlay_ColorCoded.png" "results\26_void_0to10m\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_Ridge_Valley_Landform_Map.png" "results\27_terrain_slope\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\SiteA_vs_SiteB_Slope_Angle_Map.png" "results\27_terrain_slope\" >nul
copy /y "%SRC%\drone_chm_5_15m_dbh60\maps\Understory_3D_NormalDist_Density_All8Plots.png" "results\28_understory_3d_dtm\" >nul

copy /y "%SRC%\drone_perch_vs_species\maps\SiteA_vs_SiteB_Perch_on_Species_Overlay.png" "results\24_perch_vs_species\" >nul

REM ---- 2. Remove superseded images ----
del /q "results\22_drone_horizontal_void\SiteA_vs_SiteB_5mStrata_Horizontal_Connectivity.png" 2>nul
del /q "results\22_drone_horizontal_void\SiteA_vs_SiteB_4Strata_Horizontal_Connectivity.png" 2>nul
del /q "results\23_chm_515_dbh60\SiteA_vs_SiteB_DBH60cm_BigTrees_Map.png" 2>nul
del /q "results\23_chm_515_dbh60\SiteA_vs_SiteB_5to15m_Void_Overlay.png" 2>nul

REM ---- 3. Commit and push safely (handles detached HEAD / rebase) ----
git add -A
git commit -m "Update README and results: Spearman correlation, 0-10m void, terrain/slope maps, 3D understory density, collapsible list"
git fetch origin main
git rebase --abort 2>nul
git push origin HEAD:main
if errorlevel 1 (
    git pull --rebase --autostash origin main
    git push origin HEAD:main
)
if errorlevel 1 (
    echo.
    echo [WARN] git push failed. Check network / credentials / branch, then run: git push origin HEAD:main
) else (
    git branch -f main HEAD 2>nul
    git checkout main 2>nul
    echo.
    echo [DONE] GitHub updated.
)
pause
