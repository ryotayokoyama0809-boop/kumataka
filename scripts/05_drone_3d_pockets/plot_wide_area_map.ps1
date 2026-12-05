Add-Type -AssemblyName System.Drawing

function Get-HeatColor([double]$t) {
    $t = [Math]::Max(0.0, [Math]::Min(1.0, $t))
    if ($t -lt 0.25) {
        $u = $t / 0.25
        return [System.Drawing.Color]::FromArgb(15, [int](50 + 160 * $u), [int](130 + 125 * $u))
    } elseif ($t -lt 0.50) {
        $u = ($t - 0.25) / 0.25
        return [System.Drawing.Color]::FromArgb([int](15 + 45 * $u), [int](210 + 30 * $u), [int](255 - 175 * $u))
    } elseif ($t -lt 0.75) {
        $u = ($t - 0.50) / 0.25
        return [System.Drawing.Color]::FromArgb([int](60 + 190 * $u), [int](240 - 20 * $u), [int](80 - 60 * $u))
    } else {
        $u = ($t - 0.75) / 0.25
        return [System.Drawing.Color]::FromArgb(250, [int](220 - 180 * $u), 20)
    }
}

function Get-ImpactColor([double]$t) {
    # 濃紺/黒 (0.0) -> 青 (0.25) -> 鮮やか緑 (0.5) -> 輝黄 (0.75) -> 鮮赤 (1.0)
    $t = [Math]::Max(0.0, [Math]::Min(1.0, $t))
    if ($t -lt 0.25) {
        $u = $t / 0.25
        return [System.Drawing.Color]::FromArgb(10, [int](15 + 90 * $u), [int](40 + 180 * $u))
    } elseif ($t -lt 0.50) {
        $u = ($t - 0.25) / 0.25
        return [System.Drawing.Color]::FromArgb([int](10 + 20 * $u), [int](105 + 140 * $u), [int](220 - 140 * $u))
    } elseif ($t -lt 0.75) {
        $u = ($t - 0.50) / 0.25
        return [System.Drawing.Color]::FromArgb([int](30 + 225 * $u), [int](245 - 10 * $u), [int](80 - 60 * $u))
    } else {
        $u = ($t - 0.75) / 0.25
        return [System.Drawing.Color]::FromArgb(255, [int](235 - 215 * $u), 15)
    }
}

function Draw-MapGeneric($rows, $valSelector, $minV, $maxV, $gamma, $useImpact, $title, $unitLabel, $outPng) {
    if ($rows.Count -eq 0) { return }
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum
    $maxX = ($xs | Measure-Object -Maximum).Maximum
    $minY = ($ys | Measure-Object -Minimum).Minimum
    $maxY = ($ys | Measure-Object -Maximum).Maximum

    $spanX = [Math]::Max(20.0, $maxX - $minX + 20.0)
    $spanY = [Math]::Max(20.0, $maxY - $minY + 20.0)
    $padL = 90; $padR = 160; $padT = 70; $padB = 70
    $mapW = 800
    $mapH = [int]([Math]::Max(400, [Math]::Min(1000, $mapW * ($spanY / $spanX))))
    $scale = [Math]::Min($mapW / $spanX, $mapH / $spanY)
    $cellPx = [Math]::Max(3.0, 10.0 * $scale)

    $bmp = New-Object System.Drawing.Bitmap(($padL + $mapW + $padR), ($padT + $mapH + $padB))
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)
    $fontTitle = New-Object System.Drawing.Font("Yu Gothic UI", 14, [System.Drawing.FontStyle]::Bold)
    $fontLbl   = New-Object System.Drawing.Font("Yu Gothic UI", 9.5)
    $penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1.5)

    $g.DrawString($title, $fontTitle, [System.Drawing.Brushes]::Black, $padL, 20)
    $g.FillRectangle([System.Drawing.Brushes]::WhiteSmoke, $padL, $padT, $mapW, $mapH)

    $rng = [Math]::Max(1e-6, $maxV - $minV)
    foreach ($r in $rows) {
        $ux = [double]$r.Grid10m_Center_UTM_X
        $uy = [double]$r.Grid10m_Center_UTM_Y
        $v  = & $valSelector $r
        $t  = [Math]::Pow([Math]::Max(0.0, [Math]::Min(1.0, ($v - $minV) / $rng)), $gamma)
        $col = if ($useImpact) { Get-ImpactColor $t } else { Get-HeatColor $t }
        $br = New-Object System.Drawing.SolidBrush($col)
        $px = $padL + ($ux - $minX + 5.0) * $scale
        $py = $padT + $mapH - ($uy - $minY + 15.0) * $scale
        $g.FillRectangle($br, [float]$px, [float]$py, [float]$cellPx, [float]$cellPx)
        $br.Dispose()
    }

    $g.DrawRectangle($penBorder, $padL, $padT, $mapW, $mapH)
    $g.DrawString(("UTM Easting: {0:F0} ~ {1:F0} m" -f $minX, $maxX), $fontLbl, [System.Drawing.Brushes]::Black, $padL, $padT + $mapH + 15)
    $g.DrawString(("UTM Northing: {0:F0} ~ {1:F0} m" -f $minY, $maxY), $fontLbl, [System.Drawing.Brushes]::Black, $padL + 350, $padT + $mapH + 15)

    $cbX = $padL + $mapW + 30; $cbY = $padT + 20; $cbW = 24; $cbH = 260
    $g.DrawString($unitLabel, $fontLbl, [System.Drawing.Brushes]::Black, $cbX - 10, $cbY - 22)
    for ($i = 0; $i -lt $cbH; $i++) {
        $tBar = 1.0 - $i / [double]$cbH
        $col = if ($useImpact) { Get-ImpactColor $tBar } else { Get-HeatColor $tBar }
        $penC = New-Object System.Drawing.Pen($col, 1)
        $g.DrawLine($penC, $cbX, $cbY + $i, $cbX + $cbW, $cbY + $i)
        $penC.Dispose()
    }
    $g.DrawRectangle($penBorder, $cbX, $cbY, $cbW, $cbH)
    foreach ($frac in @(1.0, 0.75, 0.5, 0.25, 0.0)) {
        $lblVal = $minV + $rng * [Math]::Pow($frac, 1.0 / $gamma)
        $ty = $cbY + $cbH * (1.0 - $frac) - 7
        $g.DrawString(("{0:F0}" -f $lblVal), $fontLbl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, [float]$ty)
    }

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved: $outPng" -ForegroundColor Green
}

function Process-SiteMaps($csvPath, $siteLabel, $prefix) {
    if (!(Test-Path $csvPath)) { return }
    $rows = Import-Csv $csvPath
    $vols = @($rows | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Sort-Object)
    $maxVol = $vols[$vols.Count - 1]
    $p05 = $vols[[int]($vols.Count * 0.05)]
    $p95 = $vols[[int]($vols.Count * 0.95)]

    # 1. 空隙率 (%) マップ
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Pct } 0.0 100.0 1.0 $false "$siteLabel 10mメッシュ 3D通過可能空隙率 (%)" "空隙率 (%)" (Join-Path $PSScriptRoot "${prefix}_void_map.png")
    # 2. 空隙体積 (m^3) 標準評価マップ
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Vol_m3 } 0.0 $maxVol 1.0 $false "$siteLabel 10mメッシュ 空隙体積 (m³: 標準)" "体積 (m³)" (Join-Path $PSScriptRoot "${prefix}_void_vol_standard_map.png")
    # 3. 空隙体積 (m^3) 強調インパクトマップ (P05~P95ストレッチ + ガンマ強調)
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Vol_m3 } $p05 $p95 0.65 $true "$siteLabel 10mメッシュ 空隙体積 (m³: メリハリ強調版)" "体積 (m³)" (Join-Path $PSScriptRoot "${prefix}_void_vol_impact_map.png")
}

Process-SiteMaps (Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv")  "HiOmi (サイトA全域)"  "HiOmi_SiteA"
Process-SiteMaps (Join-Path $PSScriptRoot "HiOmi1_SiteB_10m_grid_map.csv") "HiOmi1 (サイトB全域)" "HiOmi1_SiteB"
