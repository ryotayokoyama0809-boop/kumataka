Add-Type -AssemblyName System.Drawing

$csvPath = Join-Path $PSScriptRoot "drone_vs_mapry_void_comparison.csv"
$rows = Import-Csv $csvPath

$bmp = New-Object System.Drawing.Bitmap(1400, 650)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.Clear([System.Drawing.Color]::White)

$fontTitle = New-Object System.Drawing.Font("Yu Gothic UI", 14, [System.Drawing.FontStyle]::Bold)
$fontAxis  = New-Object System.Drawing.Font("Yu Gothic UI", 11, [System.Drawing.FontStyle]::Bold)
$fontTick  = New-Object System.Drawing.Font("Yu Gothic UI", 9)
$fontLbl   = New-Object System.Drawing.Font("Yu Gothic UI", 10, [System.Drawing.FontStyle]::Bold)
$penAxis   = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 2)
$penGrid   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(230,230,230), 1)
$pen1to1   = New-Object System.Drawing.Pen([System.Drawing.Color]::Gray, 1.5)
$pen1to1.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
$penReg    = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(220, 60, 60), 2)
$brushBlack = [System.Drawing.Brushes]::Black
$brushRec   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220, 50, 50))
$brushNoRec = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(30, 120, 210))

$recPlots = @("1-1", "1-4", "2-1", "2-4")

function Draw-ScatterPanel($xOff, $title, $xLabel, $yLabel, $xs, $ys, $labels, $maxVal, $step) {
    $px = $xOff + 85; $py = 70; $pw = 540; $ph = 490
    $g.DrawString($title, $fontTitle, $brushBlack, $xOff + 70, 20)

    # Grid & Ticks
    for ($v = 0; $v -le $maxVal; $v += $step) {
        $gx = $px + ($v / $maxVal) * $pw
        $gy = $py + $ph - ($v / $maxVal) * $ph
        $g.DrawLine($penGrid, [float]$gx, [float]$py, [float]$gx, [float]($py + $ph))
        $g.DrawLine($penGrid, [float]$px, [float]$gy, [float]($px + $pw), [float]$gy)
        $g.DrawString("$v", $fontTick, $brushBlack, [float]($gx - 12), [float]($py + $ph + 6))
        $g.DrawString("$v", $fontTick, $brushBlack, [float]($px - 42), [float]($gy - 8))
    }

    # Axes
    $g.DrawRectangle($penAxis, $px, $py, $pw, $ph)
    $g.DrawString($xLabel, $fontAxis, $brushBlack, $px + 130, $py + $ph + 35)
    $sf = New-Object System.Drawing.StringFormat
    $sf.FormatFlags = [System.Drawing.StringFormatFlags]::DirectionVertical
    $g.DrawString($yLabel, $fontAxis, $brushBlack, $xOff + 12, $py + 140, $sf)

    # 1:1 Line
    $g.DrawLine($pen1to1, [float]$px, [float]($py + $ph), [float]($px + $pw), [float]$py)

    # Linear Regression & r
    $n = $xs.Count
    $mx = ($xs | Measure-Object -Average).Average
    $my = ($ys | Measure-Object -Average).Average
    $sxy = 0; $sxx = 0; $syy = 0
    for ($i = 0; $i -lt $n; $i++) {
        $dx = $xs[$i] - $mx; $dy = $ys[$i] - $my
        $sxy += $dx * $dy; $sxx += $dx * $dx; $syy += $dy * $dy
    }
    $r = $sxy / [Math]::Sqrt($sxx * $syy)
    $r2 = $r * $r
    $slope = $sxy / $sxx
    $inter = $my - $slope * $mx

    $y0 = $inter; $y1 = $slope * $maxVal + $inter
    $g.DrawLine($penReg,
        [float]$px, [float]($py + $ph - ($y0 / $maxVal) * $ph),
        [float]($px + $pw), [float]($py + $ph - ($y1 / $maxVal) * $ph))

    $g.DrawString(("r = {0:F3}  (R² = {1:F3})" -f $r, $r2), $fontAxis, [System.Drawing.Brushes]::DarkRed, $px + 20, $py + 15)
    $g.DrawString("破線: 1:1線  |  赤線: 回帰直線", $fontTick, [System.Drawing.Brushes]::DimGray, $px + 20, $py + 40)

    # Points
    for ($i = 0; $i -lt $n; $i++) {
        $cx = $px + ($xs[$i] / $maxVal) * $pw
        $cy = $py + $ph - ($ys[$i] / $maxVal) * $ph
        $br = $brushNoRec
        $g.FillEllipse($br, [float]($cx - 7), [float]($cy - 7), 14, 14)
        $g.DrawEllipse($penAxis, [float]($cx - 7), [float]($cy - 7), 14, 14)
        $g.DrawString($labels[$i], $fontLbl, $brushBlack, [float]($cx + 10), [float]($cy - 8))
    }
}

$labels = @($rows | ForEach-Object { $_.Plot })
$dVol = @($rows | ForEach-Object { [double]$_.Drone_VoidVol_m3 })
$mVol = @($rows | ForEach-Object { [double]$_.Mapry_VoidVol_m3 })
$dPct = @($rows | ForEach-Object { [double]$_.Drone_VoidPct })
$mPct = @($rows | ForEach-Object { [double]$_.Mapry_VoidPct })

Draw-ScatterPanel 0   "① 連続空隙 体積比較 (m³)" "ドローン 連続空隙体積 (m³)" "mapry 連続空隙体積 (m³)" $dVol $mVol $labels 1000 200
Draw-ScatterPanel 700 "② 連続空隙 割合比較 (%)"   "ドローン 連続空隙割合 (%)"   "mapry 連続空隙割合 (%)"   $dPct $mPct $labels 100  20

# Legend removed per user request

$outPng = Join-Path $PSScriptRoot "drone_vs_mapry_scatter.png"
$bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host "Saved scatter plot to: $outPng" -ForegroundColor Green
