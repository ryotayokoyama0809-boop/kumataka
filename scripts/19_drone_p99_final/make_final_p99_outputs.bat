@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$p='%~dp0make_final_p99_outputs.ps1'; $b=[IO.File]::ReadAllBytes($p); if($b.Length -lt 3 -or $b[0]-ne 0xEF -or $b[1]-ne 0xBB -or $b[2]-ne 0xBF){ $u=New-Object Text.UTF8Encoding($true); [IO.File]::WriteAllText($p, [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8), $u) }"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0make_final_p99_outputs.ps1"
if errorlevel 1 (
    echo.
    echo [ERROR] Script exited with error code %errorlevel%.
    pause
) else (
    echo.
    echo [DONE] All P99 final cleaned CSVs, annotated/clean maps, distribution plot, and report are ready!
    pause
)
