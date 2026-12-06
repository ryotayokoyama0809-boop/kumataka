$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

$inCsv  = Join-Path $rootDir "drone_void_4x4x2_full\HiOmi_SiteA_10m_grid_map.csv"
$outCsv = Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv"

if (!(Test-Path $inCsv)) { Write-Host "[ERROR] Missing $inCsv" -ForegroundColor Red; exit 1 }
$rows = Import-Csv $inCsv
$xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
$ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
$minX = ($xs | Measure-Object -Minimum).Minimum
$maxY = ($ys | Measure-Object -Maximum).Maximum

$cellSet = @{}
foreach ($r in $rows) {
    $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
    $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
    $cellSet["$cx,$cy"] = $true
}

$vols = @($rows | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Sort-Object)
$p995 = $vols[[int]($vols.Count * 0.995)]
$kept = @(); $removed = @()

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
    if (($missNb -ge 1 -and $v -ge 1600.0) -or ($v -gt $p995 -and $v -ge 1800.0)) {
        $removed += $r
    } else {
        $kept += $r
    }
}

$kept | Export-Csv -Path $outCsv -NoTypeInformation -Encoding UTF8
$newMax = ($kept | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Measure-Object -Maximum).Maximum
Write-Host ("[HiOmi サイトA 元データ版] 元={0} -> 残={1} (外れ値除外={2}個, 最大体積={3:F1} m3)" -f $rows.Count, $kept.Count, $removed.Count, $newMax) -ForegroundColor Green

$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
