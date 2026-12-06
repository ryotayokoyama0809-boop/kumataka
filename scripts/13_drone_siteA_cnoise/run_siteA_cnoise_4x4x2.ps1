$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcWide = Join-Path $rootDir "drone_void_3d_pockets\run_wide_area_hiomi_pockets.ps1"
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

$siteADir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"
$allLas = Get-ChildItem -Path $siteADir -Filter "*.las"

# _cnoise.las が存在する場合は元ファイルを置き換え、*town*.las / *cut*.las は除外
$cnoiseMap = @{}
foreach ($f in $allLas) {
    if ($f.BaseName -match '_cnoise$') {
        $origBase = $f.BaseName -replace '_cnoise$', ''
        $cnoiseMap[$origBase] = $f.FullName
    }
}

$tiles = @()
$usedCnoise = @()
foreach ($f in $allLas) {
    if ($f.BaseName -match 'town|cut') { continue }
    if ($f.BaseName -match '_cnoise$') {
        $tiles += $f.FullName
        $usedCnoise += $f.Name
    } elseif (-not $cnoiseMap.ContainsKey($f.BaseName)) {
        $tiles += $f.FullName
    }
}

Write-Host "=== HiOmi (サイトA) _cnoise 採用タイル構成 ===" -ForegroundColor Cyan
Write-Host ("  採用タイル総数: {0} 枚 (うち _cnoise 差し替え: {1} 枚)" -f $tiles.Count, $usedCnoise.Count) -ForegroundColor Green
if ($usedCnoise.Count -gt 0) {
    Write-Host ("  _cnoise 採用: {0}" -f ($usedCnoise -join ", ")) -ForegroundColor Yellow
}

$c2 = (Get-Content $srcWide -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$c2 = $c2 -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$c2 = $c2 -replace '<= 2\.5', '<= 2.0'
# エッジ10m(20ボクセル)除外
$c2 = $c2 -replace 'for \(int x = 4; x < nx - 4; x\+\+\) for \(int y = 4; y < ny - 4; y\+\+\)', 'for (int x = 20; x < nx - 20; x++) for (int y = 20; y < ny - 20; y++)'
$c2 = $c2 -replace 'for \(int dx = -4; dx <= 4 && !edge; dx\+\+\) for \(int dy = -4; dy <= 4 && !edge; dy\+\+\)', 'for (int dx = -20; dx <= 20 && !edge; dx++) for (int dy = -20; dy <= 20 && !edge; dy++)'
$c2 = $c2 -replace '\$PSScriptRoot', "'$PSScriptRoot'"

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
