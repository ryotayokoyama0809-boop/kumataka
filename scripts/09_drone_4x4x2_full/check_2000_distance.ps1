$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$sb = New-Object System.Text.StringBuilder

function Check-Dist($csvPath, $label) {
    $rows = Import-Csv $csvPath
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

    [void]$sb.AppendLine("=== $label (2000 m3以上のピクセルの外縁からの距離) ===")
    Write-Host "=== $label (2000 m3以上) ===" -ForegroundColor Cyan

    $high = @($rows | Where-Object { [double]$_.Passable_Void_Vol_m3 -ge 2000.0 } | Sort-Object { [double]$_.Passable_Void_Vol_m3 } -Descending)
    foreach ($r in $high) {
        $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
        $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
        $minDistM = 999.0
        for ($ring = 1; $ring -le 15; $ring++) {
            $foundMiss = $false
            for ($dx = -$ring; $dx -le $ring; $dx++) {
                for ($dy = -$ring; $dy -le $ring; $dy++) {
                    if (-not $cellSet.ContainsKey("$($cx+$dx),$($cy+$dy)")) {
                        $d = [Math]::Sqrt($dx*$dx + $dy*$dy) * 10.0
                        if ($d -lt $minDistM) { $minDistM = $d }
                        $foundMiss = $true
                    }
                }
            }
            if ($foundMiss) { break }
        }
        $line = "  UTM=({0}, {1}) Vol={2:F1}m3 | 外縁からの距離 = {3:F1} m" -f $r.Grid10m_Center_UTM_X, $r.Grid10m_Center_UTM_Y, [double]$r.Passable_Void_Vol_m3, $minDistM
        Write-Host $line -ForegroundColor Yellow
        [void]$sb.AppendLine($line)
    }
    [void]$sb.AppendLine("")
}

Check-Dist (Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv")  "HiOmi (サイトA)"
Check-Dist (Join-Path $PSScriptRoot "HiOmi1_SiteB_10m_grid_map.csv") "HiOmi1 (サイトB)"

$outTxt = Join-Path $PSScriptRoot "dist_2000_report.txt"
[System.IO.File]::WriteAllText($outTxt, $sb.ToString(), [System.Text.Encoding]::UTF8)
Write-Host "保存完了: $outTxt" -ForegroundColor Green
