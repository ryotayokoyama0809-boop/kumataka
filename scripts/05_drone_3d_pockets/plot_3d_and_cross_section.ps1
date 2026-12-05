Add-Type -AssemblyName System.Drawing
Start-Transcript -Path (Join-Path $PSScriptRoot "plot_3d_log.txt") -Force | Out-Null

$lasDir = Join-Path $PSScriptRoot "las_cloudcompare"
$compLasDir = Join-Path (Split-Path -Parent $PSScriptRoot) "drone_comparison\las_cloudcompare"

function Read-LasSimple($path, $maxPts) {
    $pts = New-Object 'System.Collections.Generic.List[double[]]'
    if (!(Test-Path $path)) { return $pts }
    $fs = [System.IO.File]::OpenRead($path)
    $br = New-Object System.IO.BinaryReader($fs)
    $fs.Seek(24, 0) | Out-Null; $vm = $br.ReadByte(); $vn = $br.ReadByte()
    $fs.Seek(96, 0) | Out-Null; $off = $br.ReadUInt32()
    $fs.Seek(104, 0) | Out-Null; $fmt = $br.ReadByte(); $rlen = $br.ReadUInt16()
    [uint64]$npts = $br.ReadUInt32()
    $fs.Seek(131, 0) | Out-Null
    $xs = $br.ReadDouble(); $ys = $br.ReadDouble(); $zs = $br.ReadDouble()
    $xo = $br.ReadDouble(); $yo = $br.ReadDouble(); $zo = $br.ReadDouble()
    $step = [Math]::Max(1, [int]($npts / $maxPts))
    $buf = New-Object byte[] $rlen
    $hasRgb = ($fmt -eq 2 -or $fmt -eq 3 -or $fmt -eq 7 -or $fmt -eq 8)
    $rgbOff = if ($fmt -eq 2) { 20 } elseif ($fmt -eq 3) { 28 } elseif ($fmt -eq 7) { 30 } else { 36 }
    for ($i = 0; $i -lt $npts; $i += $step) {
        $fs.Seek($off + $i * $rlen, 0) | Out-Null
        if ($fs.Read($buf, 0, $rlen) -lt 12) { break }
        $px = [BitConverter]::ToInt32($buf, 0) * $xs + $xo
        $py = [BitConverter]::ToInt32($buf, 4) * $ys + $ys * 0 + $yo
        $pz = [BitConverter]::ToInt32($buf, 8) * $zs + $zo
        $r = 120; $g = 120; $b = 120
        if ($hasRgb -and $rlen -ge ($rgbOff + 6)) {
            $r = [int]([BitConverter]::ToUInt16($buf, $rgbOff) / 257)
            $g = [int]([BitConverter]::ToUInt16($buf, $rgbOff + 2) / 257)
            $b = [int]([BitConverter]::ToUInt16($buf, $rgbOff + 4) / 257)
        }
        $pts.Add(@($px, $py, $pz, $r, $g, $b))
    }
    $br.Close(); $fs.Close()
    return $pts
}

function Render-CrossAnd3D($plotTag, $outPng) {
    $treePath = Join-Path $compLasDir "${plotTag}_Drone_Cropped_JPR6.las"
    $voidPath = Join-Path $lasDir "${plotTag}_Dilated_Labeled_JPR6.las"
    $trees = Read-LasSimple $treePath 40000
    $voids = Read-LasSimple $voidPath 40000
    if ($trees.Count -eq 0 -or $voids.Count -eq 0) { Write-Host "Missing LAS for $plotTag"; return }

    $minX = 1e9; $maxX = -1e9; $minY = 1e9; $maxY = -1e9; $minZ = 1e9; $maxZ = -1e9
    foreach ($p in $trees) {
        if ($p[0] -lt $minX) { $minX = $p[0] }; if ($p[0] -gt $maxX) { $maxX = $p[0] }
        if ($p[1] -lt $minY) { $minY = $p[1] }; if ($p[1] -gt $maxY) { $maxY = $p[1] }
        if ($p[2] -lt $minZ) { $minZ = $p[2] }; if ($p[2] -gt $maxZ) { $maxZ = $p[2] }
    }
    $cx = ($minX + $maxX) * 0.5; $cy = ($minY + $maxY) * 0.5; $cz = ($minZ + $maxZ) * 0.5

    $bmp = New-Object System.Drawing.Bitmap(1400, 680)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::White)
    $fontT = New-Object System.Drawing.Font("Yu Gothic UI", 13, [System.Drawing.FontStyle]::Bold)
    $fontS = New-Object System.Drawing.Font("Yu Gothic UI", 9.5)

    # 左パネル: 真横断面図 (X vs Z, 奥行きYは中央帯6mをスライス)
    $g.DrawString("① 真横断面図 (X-Z側面: 水平・垂直の連続貫通)", $fontT, [System.Drawing.Brushes]::Black, 40, 20)
    $lx = 60; $ly = 60; $lw = 600; $lh = 560
    $g.FillRectangle([System.Drawing.Brushes]::WhiteSmoke, $lx, $ly, $lw, $lh)
    $spanX = [Math]::Max(10.0, $maxX - $minX + 2.0)
    $spanZ = [Math]::Max(10.0, $maxZ - $minZ + 2.0)
    $sc = [Math]::Min($lw / $spanX, $lh / $spanZ)

    $brTree = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, 50, 70, 50))
    foreach ($p in $trees) {
        if ([Math]::Abs($p[1] - $cy) -le 3.5) {
            $px = $lx + ($p[0] - $minX + 1.0) * $sc
            $pz = $ly + $lh - ($p[2] - $minZ + 1.0) * $sc
            $g.FillRectangle($brTree, [float]$px, [float]$pz, 2.5, 2.5)
        }
    }
    foreach ($p in $voids) {
        if ([Math]::Abs($p[1] - $cy) -le 3.5) {
            $px = $lx + ($p[0] - $minX + 1.0) * $sc
            $pz = $ly + $lh - ($p[2] - $minZ + 1.0) * $sc
            $brV = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(190, [int]$p[3], [int]$p[4], [int]$p[5]))
            $g.FillRectangle($brV, [float]($px - 2), [float]($pz - 2), 5, 5)
            $brV.Dispose()
        }
    }
    $g.DrawRectangle([System.Drawing.Pens]::Black, $lx, $ly, $lw, $lh)
    $g.DrawString("灰・緑点: ドローン樹木点群 | カラー塊: 3D連続空隙ポケット (2.5×2.5×1.0m以上)", $fontS, [System.Drawing.Brushes]::DimGray, $lx, $ly + $lh + 12)

    # 右パネル: 斜め上からの3Dアイソメトリック投影
    $g.DrawString("② 斜め3D鳥瞰図 (水平・垂直の3次元構造)", $fontT, [System.Drawing.Brushes]::Black, 730, 20)
    $rx = 740; $ry = 60; $rw = 600; $rh = 560
    $g.FillRectangle([System.Drawing.Brushes]::FromArgb(245, 247, 250), $rx, $ry, $rw, $rh)
    $g.DrawRectangle([System.Drawing.Pens]::Black, $rx, $ry, $rw, $rh)

    $yaw = 0.65; $pitch = 0.45
    $cosY = [Math]::Cos($yaw); $sinY = [Math]::Sin($yaw)
    $cosP = [Math]::Cos($pitch); $sinP = [Math]::Sin($pitch)
    $sc3 = 14.0

    $allDraw = New-Object 'System.Collections.Generic.List[double[]]'
    foreach ($p in $trees) {
        [double]$dx = [double]$p[0] - $cx; [double]$dy = [double]$p[1] - $cy; [double]$dz = [double]$p[2] - $cz
        [double]$x1 = $dx * $cosY - $dy * $sinY; [double]$y1 = $dx * $sinY + $dy * $cosY
        [double]$z2 = $dz * $cosP - $y1 * $sinP; [double]$depth = $dz * $sinP + $y1 * $cosP
        $allDraw.Add([double[]]@($depth, ($rx + $rw * 0.5 + $x1 * $sc3), ($ry + $rh * 0.52 - $z2 * $sc3), 0.0, 75.0, 85.0, 75.0))
    }
    foreach ($p in $voids) {
        [double]$dx = [double]$p[0] - $cx; [double]$dy = [double]$p[1] - $cy; [double]$dz = [double]$p[2] - $cz
        [double]$x1 = $dx * $cosY - $dy * $sinY; [double]$y1 = $dx * $sinY + $dy * $cosY
        [double]$z2 = $dz * $cosP - $y1 * $sinP; [double]$depth = $dz * $sinP + $y1 * $cosP
        $allDraw.Add([double[]]@($depth, ($rx + $rw * 0.5 + $x1 * $sc3), ($ry + $rh * 0.52 - $z2 * $sc3), 1.0, [double]$p[3], [double]$p[4], [double]$p[5]))
    }
    $sorted = $allDraw | Sort-Object { $_[0] }
    foreach ($d in $sorted) {
        if ($d[1] -lt $rx -or $d[1] -gt ($rx + $rw) -or $d[2] -lt $ry -or $d[2] -gt ($ry + $rh)) { continue }
        if ($d[3] -eq 0) {
            $g.FillRectangle($brTree, [float]$d[1], [float]$d[2], 2, 2)
        } else {
            $brV = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(180, [int]$d[4], [int]$d[5], [int]$d[6]))
            $g.FillRectangle($brV, [float]($d[1] - 2), [float]($d[2] - 2), 4.5, 4.5)
            $brV.Dispose()
        }
    }
    $brTree.Dispose()
    $g.DrawString("手前・奥行き・高さの全方向に繋がるポケットを色分け表示", $fontS, [System.Drawing.Brushes]::DimGray, $rx, $ry + $rh + 12)

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved 3D & Cross-Section: $outPng" -ForegroundColor Green
}

Render-CrossAnd3D "Plot1_1-1" (Join-Path $PSScriptRoot "Plot1_1-1_CrossSection_and_3D.png")
Render-CrossAnd3D "Plot4_1-4" (Join-Path $PSScriptRoot "Plot4_1-4_CrossSection_and_3D.png")

function Render-WideCrossAnd3D($siteName, $outPng) {
    $wideLas = Join-Path (Join-Path $PSScriptRoot "las_wide_cloudcompare") "${siteName}_Dilated_Labeled_UTM53N.las"
    $pts = Read-LasSimple $wideLas 80000
    if ($pts.Count -eq 0) { Write-Host "Missing wide LAS: $wideLas"; return }

    $minX = 1e9; $maxX = -1e9; $minY = 1e9; $maxY = -1e9; $minZ = 1e9; $maxZ = -1e9
    foreach ($p in $pts) {
        if ($p[0] -lt $minX) { $minX = $p[0] }; if ($p[0] -gt $maxX) { $maxX = $p[0] }
        if ($p[1] -lt $minY) { $minY = $p[1] }; if ($p[1] -gt $maxY) { $maxY = $p[1] }
        if ($p[2] -lt $minZ) { $minZ = $p[2] }; if ($p[2] -gt $maxZ) { $maxZ = $p[2] }
    }
    $cx = ($minX + $maxX) * 0.5; $cy = ($minY + $maxY) * 0.5; $cz = ($minZ + $maxZ) * 0.5

    $bmp = New-Object System.Drawing.Bitmap(1400, 680)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::White)
    $fontT = New-Object System.Drawing.Font("Yu Gothic UI", 13, [System.Drawing.FontStyle]::Bold)
    $fontS = New-Object System.Drawing.Font("Yu Gothic UI", 9.5)

    # 左パネル: 広域真横断面図 (中央帯 Y±30m)
    $g.DrawString("① ${siteName} 広域真横断面図 (X-Z側面: 水平・垂直連続ポケット)", $fontT, [System.Drawing.Brushes]::Black, 30, 20)
    $lx = 50; $ly = 60; $lw = 610; $lh = 560
    $g.FillRectangle([System.Drawing.Brushes]::FromArgb(245, 247, 250), $lx, $ly, $lw, $lh)
    $spanX = [Math]::Max(20.0, $maxX - $minX + 10.0)
    $spanZ = [Math]::Max(20.0, $maxZ - $minZ + 10.0)
    $sc = [Math]::Min($lw / $spanX, $lh / $spanZ)
    foreach ($p in $pts) {
        if ([Math]::Abs($p[1] - $cy) -le 30.0) {
            $px = $lx + ($p[0] - $minX + 5.0) * $sc
            $pz = $ly + $lh - ($p[2] - $minZ + 5.0) * $sc
            $brV = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(180, [int]$p[3], [int]$p[4], [int]$p[5]))
            $g.FillRectangle($brV, [float]$px, [float]$pz, 3, 3)
            $brV.Dispose()
        }
    }
    $g.DrawRectangle([System.Drawing.Pens]::Black, $lx, $ly, $lw, $lh)
    $g.DrawString("色分け: 各3D連続空隙ポケット (斜面に沿った垂直・水平連続性)", $fontS, [System.Drawing.Brushes]::DimGray, $lx, $ly + $lh + 12)

    # 右パネル: 広域斜め3D鳥瞰図
    $g.DrawString("② ${siteName} 広域斜め3D鳥瞰図", $fontT, [System.Drawing.Brushes]::Black, 730, 20)
    $rx = 740; $ry = 60; $rw = 610; $rh = 560
    $g.FillRectangle([System.Drawing.Brushes]::FromArgb(245, 247, 250), $rx, $ry, $rw, $rh)
    $g.DrawRectangle([System.Drawing.Pens]::Black, $rx, $ry, $rw, $rh)

    $yaw = 0.65; $pitch = 0.45
    $cosY = [Math]::Cos($yaw); $sinY = [Math]::Sin($yaw)
    $cosP = [Math]::Cos($pitch); $sinP = [Math]::Sin($pitch)
    $sc3 = [Math]::Min($rw / ($spanX * 1.2), $rh / ($spanZ * 1.8))

    $allDraw = New-Object 'System.Collections.Generic.List[double[]]'
    foreach ($p in $pts) {
        [double]$dx = [double]$p[0] - $cx; [double]$dy = [double]$p[1] - $cy; [double]$dz = [double]$p[2] - $cz
        [double]$x1 = $dx * $cosY - $dy * $sinY; [double]$y1 = $dx * $sinY + $dy * $cosY
        [double]$z2 = $dz * $cosP - $y1 * $sinP; [double]$depth = $dz * $sinP + $y1 * $cosP
        $allDraw.Add([double[]]@($depth, ($rx + $rw * 0.5 + $x1 * $sc3), ($ry + $rh * 0.52 - $z2 * $sc3), [double]$p[3], [double]$p[4], [double]$p[5]))
    }
    $sorted = $allDraw | Sort-Object { $_[0] }
    foreach ($d in $sorted) {
        if ($d[1] -lt $rx -or $d[1] -gt ($rx + $rw) -or $d[2] -lt $ry -or $d[2] -gt ($ry + $rh)) { continue }
        $brV = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(180, [int]$d[3], [int]$d[4], [int]$d[5]))
        $g.FillRectangle($brV, [float]$d[1], [float]$d[2], 2.5, 2.5)
        $brV.Dispose()
    }
    $g.DrawString("サイト全域の3D連続空隙ポケット分布", $fontS, [System.Drawing.Brushes]::DimGray, $rx, $ry + $rh + 12)

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved Wide 3D & Cross-Section: $outPng" -ForegroundColor Green
}

Render-WideCrossAnd3D "HiOmi_SiteA"  (Join-Path $PSScriptRoot "HiOmi_SiteA_CrossSection_and_3D.png")
Render-WideCrossAnd3D "HiOmi1_SiteB" (Join-Path $PSScriptRoot "HiOmi1_SiteB_CrossSection_and_3D.png")
