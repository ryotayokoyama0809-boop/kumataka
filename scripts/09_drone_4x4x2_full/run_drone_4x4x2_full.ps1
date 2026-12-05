$root = Split-Path -Parent $PSScriptRoot
$srcPlot = Join-Path $root "drone_void_3d_pockets\run_drone_3d_pockets.ps1"
$srcWide = Join-Path $root "drone_void_3d_pockets\run_wide_area_hiomi_pockets.ps1"
$srcMap  = Join-Path $root "drone_void_3d_pockets\plot_wide_area_map.ps1"

Write-Host "=== [1/3] ドローン プロット別 4x4x2 full (0.2m~樹冠, <=2.0m接続) ===" -ForegroundColor Cyan
$c1 = (Get-Content $srcPlot -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$c1 = $c1 -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$c1 = $c1 -replace '<= 2\.5', '<= 2.0'
$c1 = $c1 -replace 'chm\[x, y\] = c > 0 \? s / c : dtm\[x, y\];', 'chm[x, y] = dtm[x, y];'
$c1 = $c1 -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c1

Write-Host "`n=== [2/3] ドローン 広域全域 (HiOmi / HiOmi1) 4x4x2 full ===" -ForegroundColor Cyan
$c2 = (Get-Content $srcWide -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$c2 = $c2 -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$c2 = $c2 -replace '<= 2\.5', '<= 2.0'
$c2 = $c2 -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c2

Write-Host "`n=== [3/3] 広域マップ (空隙率% / 体積標準 / 体積強調) 生成 ===" -ForegroundColor Cyan
$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
