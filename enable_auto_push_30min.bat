@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "schtasks /Create /F /SC MINUTE /MO 30 /TN 'KumatakaGitHubAutoPush' /TR ('powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"' + '%~dp0init_and_push_github.ps1\"')"
echo [OK] Registered 30-min GitHub auto-push task: KumatakaGitHubAutoPush
pause
