Add-Type -AssemblyName System.Drawing
$csvPath = Join-Path $PSScriptRoot "HiOmi_SiteA_passable_area_10m.csv"
if (!(Test-Path $csvPath)) { Write-Host "CSVが見つかりません: $csvPath" -ForegroundColor Red; exit 1 }
$rows = Import-Csv $csvPath

# 0-50% 濃紺->青->水色 / 50-80% 緑->黄 / 80-95% 橙 / 95-100% 深紅 (赤の階調を細分化)
function Get-FinePassableColor([double]$pct) {
    $pct = [Math]::Max(0.0, [Math]::Min(100.0, $pct))
    if ($pct -lt 25.0) {
        $u = $pct / 25.0
        return [System.Drawing.Color]::FromArgb(12, [int](25 + 85 * $u), [int](70 + 135 * $u))
    } elseif ($pct -lt 55.0) {
        $u = ($pct - 25.0) / 30.0
        return [System.Drawing.Color]::FromArgb([int](12 + 45 * $u), [int](110 + 115 * $u), [int](205 - 95 * $u))
    } elseif ($pct -lt 78.0) {
        $u = ($pct - 55.0) / 23.0
        return [System.Drawing.Color]::FromArgb([int](57 + 185 * $u), [int](225 + 15 * $u), [int](110 - 80 * $u))
    } elseif ($pct -lt 92.0) {
        $u = ($pct - 78.0) / 14.0
        return [System.Drawing.Color]::FromArgb([int](242 + 13 * $u), [int](240 - 110 * $u), [int](30 - 15 * $u))
    } else {
        $u = ($pct - 92.0) / 8.0
        return [System.Drawing.Color]::FromArgb([int](255 - 75 * $u), [int](130 - 120 * $u), [int](15 + 10 * $u))
    }
}

$xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
$ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
$minX = ($xs | Measure-Object -Minimum).Minimum; $maxX = ($xs | Measure-Object -Maximum).Maximum
$minY = ($ys | Measure-Object -Minimum).Minimum; $maxY = ($ys | Measure-Object -Maximum).Maximum
$cols = [int][Math]::Round(($maxX - $minX) / 10.0) + 1
$rowsN = [int][Math]::Round(($maxY - $minY) / 10.0) + 1
$cellPx = 10; $padL = 80; $padR = 175; $padT = 70; $padB = 70

$bmp = New-Object System.Drawing.Bitmap(($padL + $cols * $cellPx + $padR), ($padT + $rowsN * $cellPx + $padB))
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::White)
$bgBr = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245,245,245))
$g.FillRectangle($bgBr, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx); $bgBr.Dispose()

foreach ($r in $rows) {
    $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
    $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
    $col = Get-FinePassableColor ([double]$r.Passable_Footprint_Pct)
    $br = New-Object System.Drawing.SolidBrush($col)
    $g.FillRectangle($br, $padL + $cx * $cellPx, $padT + $cy * $cellPx, $cellPx, $cellPx); $br.Dispose()
}

$pen = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1)
$g.DrawRectangle($pen, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
$ft = New-Object System.Drawing.Font("Meiryo UI", 13, [System.Drawing.FontStyle]::Bold)
$fl = New-Object System.Drawing.Font("Meiryo UI", 9)
$g.DrawString("HiOmi (サイトA) 通過可能エリア 水平投影カバー率 (%・細分化版)", $ft, [System.Drawing.Brushes]::Black, $padL, 22)
$g.DrawString(("UTM Easting: {0:F0}~{1:F0}m   Northing: {2:F0}~{3:F0}m" -f $minX, $maxX, $minY, $maxY), $fl, [System.Drawing.Brushes]::Black, $padL, ($padT + $rowsN * $cellPx + 22))

# カラーバー
$cbX = $padL + $cols * $cellPx + 24; $cbY = $padT; $cbW = 22; $cbH = 260
$g.DrawString("カバー率 (%)", $fl, [System.Drawing.Brushes]::Black, $cbX - 10, $cbY - 22)
for ($i = 0; $i -lt $cbH; $i++) {
    $pct = 100.0 * (1.0 - ($i / [double]$cbH))
    $pC = New-Object System.Drawing.Pen((Get-FinePassableColor $pct))
    $g.DrawLine($pC, $cbX, $cbY + $i, $cbX + $cbW, $cbY + $i); $pC.Dispose()
}
$g.DrawRectangle($pen, $cbX, $cbY, $cbW, $cbH)
foreach ($tick in @(100, 92, 78, 55, 25, 0)) {
    $ty = $cbY + $cbH * (1.0 - $tick / 100.0) - 7
    $g.DrawString(("{0}%" -f $tick), $fl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, [float]$ty)
}

$outPng = Join-Path $PSScriptRoot "HiOmi_SiteA_passable_area_map_fine.png"
$bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
Write-Host "Saved: $outPng" -ForegroundColor Green
