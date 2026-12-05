$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcWide = Join-Path $rootDir "drone_void_3d_pockets\run_wide_area_hiomi_pockets.ps1"
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

# 1. cloud0_cut.las を自動検出して cloud0.las と差し替え (サイトAのみ)
$siteADir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"
$cutCandidates = @(
    (Join-Path $siteADir "cloud0_cut.las"),
    (Join-Path $rootDir "cloud0_cut.las")
)
$cutFile = $cutCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

$tiles = @(Get-ChildItem -Path $siteADir -Filter "*.las" | Where-Object { $_.Name -ne "cloud0_cut.las" } | Select-Object -ExpandProperty FullName)
if ($cutFile) {
    Write-Host "[OK] トリミング済みタイルを検出: $cutFile (cloud0.las を除外して差し替えます)" -ForegroundColor Green
    $tiles = @($tiles | Where-Object { [System.IO.Path]::GetFileName($_) -ne "cloud0.las" })
    $tiles += $cutFile
} else {
    Write-Host "[!] cloud0_cut.las が見つかりませんでした。HiOmi\lidars\terra_las_1_4 の全LASを使用します。" -ForegroundColor Yellow
}

# 2. run_wide_area_hiomi_pockets.ps1 を 4x4x2 full + 10m(20ボクセル)エッジ除外 + サイトAのみ に変換して実行
$c2 = (Get-Content $srcWide -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$c2 = $c2 -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$c2 = $c2 -replace '<= 2\.5', '<= 2.0'
# エッジ効果を完全に防ぐため、外周バッファを 4セル(2m) -> 20セル(10m) に拡大
$c2 = $c2 -replace 'for \(int x = 4; x < nx - 4; x\+\+\) for \(int y = 4; y < ny - 4; y\+\+\)', 'for (int x = 20; x < nx - 20; x++) for (int y = 20; y < ny - 20; y++)'
$c2 = $c2 -replace 'for \(int dx = -4; dx <= 4 && !edge; dx\+\+\) for \(int dy = -4; dy <= 4 && !edge; dy\+\+\)', 'for (int dx = -20; dx <= 20 && !edge; dx++) for (int dy = -20; dy <= 20 && !edge; dy++)'
$c2 = $c2 -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# サイトBをスキップし、サイトAのタイル一覧を直接渡す
$c2 = $c2 -replace '\$sites = @\([\s\S]*?\$sumSw\.Close\(\)', @'
$tilesSiteA = $tiles
$msg = [WideAreaVoidAnalyzer]::ProcessSite("HiOmi_SiteA", [uint16]1, $tilesSiteA, `
    $VOXEL_SIZE, $WIN_XY, $WIN_Z, $NEIGHBOR_MODE, $MIN_HAG, $MIN_SAVE_VOL, $PSScriptRoot, $sumSw)
Write-Host "`n$msg`n" -ForegroundColor Green
[System.GC]::Collect()
$sumSw.Close()
'@

Invoke-Expression $c2

Write-Host "`n=== マップ描画 (空隙率% / 体積標準 / 体積強調) ===" -ForegroundColor Cyan
$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
