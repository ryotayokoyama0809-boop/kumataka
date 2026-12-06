@echo off
chcp 65001 > nul
echo ==========================================================
echo  GitHub 30分ごと自動Push タスク登録
echo ==========================================================
schtasks /Create /F /SC MINUTE /MO 30 /TN "KumatakaGitHubAutoPush" /TR "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%~dp0init_and_push_github.ps1\""
if %errorlevel%==0 (
    echo [OK] 30分おきの自動GitHub更新を登録しました！
    echo      (解除したい場合は disable_auto_push.bat を実行してください)
) else (
    echo [ERROR] 登録に失敗しました。管理者権限で実行してみてください。
)
pause
