$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

function Filter-EdgeOutliers($inCsv, $outCsv, $siteLabel) {
    if (!(Test-Path $inCsv)) { Write-Host "[Skip] Missing $inCsv" -ForegroundColor Yellow; return $false }
    $rows = Import-Csv $inCsv
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum
    $maxY = ($ys | Measure-Object -Maximum).Maximum

    # 存在する10mセル座標セットを作成
    $cellSet = @{}
    foreach ($r in $rows) {
        $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
        $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
        $cellSet["$cx,$cy"] = $true
    }

    # 外縁 (8近傍のうち2個以上が欠損している外周メッシュ) かつ 高体積外れ値 (>= 1600 m3)、または全体P99.5超の極端外れ値を自動除外
    $vols = @($rows | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Sort-Object)
    $p995 = $vols[[int]($vols.Count * 0.995)]
    $kept = @()
    $removed = @()

    foreach ($r in $rows) {
        $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
        $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
        $missNb = 0
        for ($dx = -1; $dx -le 1; $dx++) {
            for ($dy = -1; $dy -le 1; $dy++) {
                if ($dx -eq 0 -and $dy -eq 0) { continue }
                if (-not $cellSet.ContainsKey("$($cx+$dx),$($cy+$dy)")) { $missNb++ }
            }
        }
        $v = [double]$r.Passable_Void_Vol_m3
        $isEdgeOutlier = ($missNb -ge 1 -and $v -ge 1600.0)
        $isExtreme     = ($v -gt $p995 -and $v -ge 1800.0)
        if ($isEdgeOutlier -or $isExtreme) {
            $removed += $r
        } else {
            $kept += $r
        }
    }

    $kept | Export-Csv -Path $outCsv -NoTypeInformation -Encoding UTF8
    $newMax = ($kept | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Measure-Object -Maximum).Maximum
    Write-Host ("[{0}] 元={1} -> 残={2} (外縁外れ値除外={3}個, 最大体積={4:F1} m3)" -f $siteLabel, $rows.Count, $kept.Count, $removed.Count, $newMax) -ForegroundColor Green
    return $true
}

$csvA_in  = Join-Path $rootDir "drone_void_4x4x2_full_siteA_cnoise\HiOmi_SiteA_10m_grid_map.csv"
$csvB_in  = Join-Path $rootDir "drone_void_4x4x2_full\HiOmi1_SiteB_10m_grid_map.csv"
$csvA_out = Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv"
$csvB_out = Join-Path $PSScriptRoot "HiOmi1_SiteB_10m_grid_map.csv"

Filter-EdgeOutliers $csvA_in $csvA_out "HiOmi (サイトA _cnoise)" | Out-Null
Filter-EdgeOutliers $csvB_in $csvB_out "HiOmi1 (サイトB)" | Out-Null

# 既存描画スクリプトでマップ出力
$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
