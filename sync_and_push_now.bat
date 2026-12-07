@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$repo = '%~dp0'.TrimEnd('\');" ^
  "$ws = Split-Path $repo -Parent;" ^
  "$p99Res = Join-Path $repo 'results\19_drone_p99_final';" ^
  "$p99Scr = Join-Path $repo 'scripts\19_drone_p99_final';" ^
  "$edgeRes = Join-Path $repo 'results\20_drone_edge_buffer';" ^
  "$edgeScr = Join-Path $repo 'scripts\20_drone_edge_buffer';" ^
  "New-Item -ItemType Directory -Force -Path $p99Res, $p99Scr | Out-Null;" ^
  "$s1 = Join-Path $ws 'drone_void_4x4x2_final_p99_cleaned';" ^
  "if (Test-Path $s1) { Copy-Item (Join-Path $s1 '*.png'),(Join-Path $s1 '*.csv'),(Join-Path $s1 '*.txt'),(Join-Path $s1 '*.md') $p99Res -Force -EA SilentlyContinue; Copy-Item (Join-Path $s1 '*.ps1'),(Join-Path $s1 '*.bat') $p99Scr -Force -EA SilentlyContinue };" ^
  "$s2 = Join-Path $ws 'drone_void_66_p99_inspector';" ^
  "if (Test-Path $s2) { Copy-Item (Join-Path $s2 '66_p99_classification.csv'),(Join-Path $s2 '66_p99_summary.txt') $p99Res -Force -EA SilentlyContinue; Copy-Item (Join-Path $s2 'inspect_66_p99.ps1') $p99Scr -Force -EA SilentlyContinue };" ^
  "$s3 = Join-Path $ws 'drone_void_4x4x2_edge_buffer_cleaned';" ^
  "if (Test-Path $s3) {" ^
  "  New-Item -ItemType Directory -Force -Path $edgeRes, $edgeScr | Out-Null;" ^
  "  Copy-Item (Join-Path $s3 '*.png'),(Join-Path $s3 '*.csv'),(Join-Path $s3 '*.txt') $edgeRes -Force -EA SilentlyContinue;" ^
  "  Copy-Item (Join-Path $s3 '*.ps1'),(Join-Path $s3 '*.bat') $edgeScr -Force -EA SilentlyContinue;" ^
  "  $f1 = Get-ChildItem (Join-Path $s3 'SiteA_vs_SiteB_edge_cleaned_clean_*.png') | Sort-Object LastWriteTime -Descending | Select-Object -First 1;" ^
  "  $f2 = Get-ChildItem (Join-Path $s3 'SiteA_vs_SiteB_edge_cleaned_annotated_*.png') | Sort-Object LastWriteTime -Descending | Select-Object -First 1;" ^
  "  $f3 = Get-ChildItem (Join-Path $s3 'SiteA_vs_SiteB_edge_cleaned_distribution_*.png') | Sort-Object LastWriteTime -Descending | Select-Object -First 1;" ^
  "  if ($f1) { Copy-Item $f1.FullName (Join-Path $edgeRes 'SiteA_vs_SiteB_edge_cleaned_clean.png') -Force };" ^
  "  if ($f2) { Copy-Item $f2.FullName (Join-Path $edgeRes 'SiteA_vs_SiteB_edge_cleaned_annotated.png') -Force };" ^
  "  if ($f3) { Copy-Item $f3.FullName (Join-Path $edgeRes 'SiteA_vs_SiteB_edge_cleaned_distribution.png') -Force };" ^
  "};" ^
  "Set-Location $repo; git add -A; git commit -m 'Reorganize README with collapsible tabs and P99/Edge-Buffer final maps'; git push origin main"
if errorlevel 1 (
    echo.
    echo [ERROR] Check git output above.
    pause
) else (
    echo.
    echo [DONE] Synced and pushed to GitHub!
    pause
)
