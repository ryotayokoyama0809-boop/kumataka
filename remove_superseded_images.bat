@echo off
chcp 65001 >nul
cd /d "%~dp0"
if exist "results\22_drone_horizontal_void\SiteA_vs_SiteB_5mStrata_Horizontal_Connectivity.png" (
    del /q "results\22_drone_horizontal_void\SiteA_vs_SiteB_5mStrata_Horizontal_Connectivity.png"
    echo Deleted old: results\22_drone_horizontal_void\SiteA_vs_SiteB_5mStrata_Horizontal_Connectivity.png
)
if exist "results\23_chm_515_dbh60\SiteA_vs_SiteB_DBH60cm_BigTrees_Map.png" (
    del /q "results\23_chm_515_dbh60\SiteA_vs_SiteB_DBH60cm_BigTrees_Map.png"
    echo Deleted old: results\23_chm_515_dbh60\SiteA_vs_SiteB_DBH60cm_BigTrees_Map.png
)
echo Done! Only the latest images remain in github\results\.
pause
