$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcWide = Join-Path $rootDir "drone_void_3d_pockets\run_wide_area_hiomi_pockets.ps1"
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

# 1. 君ヶ畑_ポリゴン (.kml) を読み込み (NetworkLinkの場合はリンク先KMLを取得)
$kmlFile = Get-ChildItem -Path $rootDir -Filter "*君ヶ畑*ポリゴン*.kml" -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $kmlFile) {
    Write-Host "[ERROR] 君ヶ畑_ポリゴン.kml が見つかりませんでした。" -ForegroundColor Red
    exit 1
}
Write-Host "[OK] KML検出: $($kmlFile.FullName)" -ForegroundColor Green

[xml]$kmlXml = Get-Content $kmlFile.FullName -Raw -Encoding UTF8
$coordNodes = $kmlXml.SelectNodes("//*[local-name()='coordinates']")
if ($coordNodes.Count -eq 0) {
    $hrefNode = $kmlXml.SelectSingleNode("//*[local-name()='NetworkLink']//*[local-name()='href']")
    if ($hrefNode -and $hrefNode.InnerText) {
        $url = $hrefNode.InnerText.Trim()
        Write-Host "[INFO] Google My Maps NetworkLink を取得中: $url" -ForegroundColor Cyan
        try {
            $wc = New-Object System.Net.WebClient
            $wc.Encoding = [System.Text.Encoding]::UTF8
            $rawKml2 = $wc.DownloadString($url)
            $resolvedPath = Join-Path $PSScriptRoot "kimigahata_resolved.kml"
            [System.IO.File]::WriteAllText($resolvedPath, $rawKml2, [System.Text.Encoding]::UTF8)
            [xml]$kmlXml = $rawKml2
            $coordNodes = $kmlXml.SelectNodes("//*[local-name()='coordinates']")
        } catch {
            Write-Host "[ERROR] NetworkLink のダウンロードに失敗しました: $_" -ForegroundColor Red
            Write-Host "Googleマイマップで『KMLとしてエクスポート』（ネットワークリンクではない本体）で保存してください。" -ForegroundColor Yellow
            exit 1
        }
    }
}

if ($coordNodes.Count -eq 0) {
    Write-Host "[ERROR] KML内にポリゴン座標 (<coordinates>) が見つかりませんでした。" -ForegroundColor Red
    exit 1
}

# 元タイル (手動 _cnoise / cut / town を使わないオリジナル) を取得
$siteADir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"
$tiles = @(Get-ChildItem -Path $siteADir -Filter "*.las" | Where-Object { $_.BaseName -notmatch '_cnoise$|town|cut' } | Select-Object -ExpandProperty FullName)
Write-Host ("[OK] 元タイル数: {0} 枚 (KMLポリゴン外を自動除外して解析します)" -f $tiles.Count) -ForegroundColor Cyan

# C# ポリゴンクリッパー (KML座標をUTM53Nへ変換して保持)
$polyHelper = @"
using System;
using System.Collections.Generic;
using System.Globalization;

public class KmlPolygonClipper
{
    public static List<double[]> RingsUtm53N = new List<double[]>();

    public static void LatLonToUtm53N(double latDeg, double lonDeg, out double easting, out double northing)
    {
        double a = 6378137.0, f = 1.0 / 298.257223563, k0 = 0.9996;
        double lon0 = 135.0 * Math.PI / 180.0;
        double lat = latDeg * Math.PI / 180.0, lon = lonDeg * Math.PI / 180.0;
        double e2 = f * (2.0 - f), ep2 = e2 / (1.0 - e2);
        double sinL = Math.Sin(lat), cosL = Math.Cos(lat), tanL = Math.Tan(lat);
        double N = a / Math.Sqrt(1.0 - e2 * sinL * sinL), T = tanL * tanL, C = ep2 * cosL * cosL, A = (lon - lon0) * cosL;
        double c0 = 1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0;
        double c2 = 3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c4 = 15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c6 = 35.0 * e2 * e2 * e2 / 3072.0;
        double M = a * (c0 * lat - c2 * Math.Sin(2 * lat) + c4 * Math.Sin(4 * lat) - c6 * Math.Sin(6 * lat));
        easting = 500000.0 + k0 * N * (A + (1 - T + C) * A * A * A / 6.0 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * Math.Pow(A, 5) / 120.0);
        northing = k0 * (M + N * tanL * (A * A / 2.0 + (5 - T + 9 * C + 4 * C * C) * Math.Pow(A, 4) / 24.0 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * Math.Pow(A, 6) / 720.0));
    }

    public static void AddRingFromCoordText(string coordText)
    {
        var tokens = coordText.Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        var pts = new List<double>();
        foreach (var tok in tokens)
        {
            var parts = tok.Split(',');
            if (parts.Length < 2) continue;
            double lon = double.Parse(parts[0], CultureInfo.InvariantCulture);
            double lat = double.Parse(parts[1], CultureInfo.InvariantCulture);
            double ux, uy;
            LatLonToUtm53N(lat, lon, out ux, out uy);
            pts.Add(ux); pts.Add(uy);
        }
        if (pts.Count >= 6) RingsUtm53N.Add(pts.ToArray());
    }

    public static bool PointInRings(double px, double py)
    {
        bool inside = false;
        foreach (var r in RingsUtm53N)
        {
            int n = r.Length / 2;
            for (int i = 0, j = n - 1; i < n; j = i++)
            {
                double xi = r[i * 2], yi = r[i * 2 + 1];
                double xj = r[j * 2], yj = r[j * 2 + 1];
                if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi))
                    inside = !inside;
            }
        }
        return inside;
    }
}
"@
Add-Type -TypeDefinition $polyHelper -Language CSharp
foreach ($cn in $coordNodes) {
    [KmlPolygonClipper]::AddRingFromCoordText($cn.InnerText)
}
Write-Host ("[OK] KMLポリゴンリング読み込み完了: {0} 個" -f [KmlPolygonClipper]::RingsUtm53N.Count) -ForegroundColor Green

$c2 = (Get-Content $srcWide -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$c2 = $c2 -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$c2 = $c2 -replace '<= 2\.5', '<= 2.0'
$c2 = $c2 -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# KmlPolygonClipper を $csharp 内部に同居させ、1回の Add-Type でコンパイルする (重複 using を除去)
$polyBody = $polyHelper -replace 'using\s+[^;]+;\s*', ''
$c2 = $c2 -replace 'public class WideAreaVoidAnalyzer', ($polyBody + "`r`npublic class WideAreaVoidAnalyzer")

# inRoiXY を KMLポリゴン内側判定に置き換え
$c2 = $c2 -replace 'bool\[,\] inRoiXY = new bool\[nx, ny\];[\s\S]*?if \(!edge\) inRoiXY\[x, y\] = true;\s*\}', @'
bool[,] inRoiXY = new bool[nx, ny];
        for (int x = 4; x < nx - 4; x++) for (int y = 4; y < ny - 4; y++)
        {
            if (!validArea[x, y]) continue;
            double wx = gMinX + (x + 0.5) * vsize;
            double wy = gMinY + (y + 0.5) * vsize;
            if (KmlPolygonClipper.PointInRings(wx, wy)) inRoiXY[x, y] = true;
        }
'@

$c2 = $c2 -replace '\$sites = @\([\s\S]*?\$sumSw\.Close\(\)', @'
foreach ($cn in $coordNodes) { [KmlPolygonClipper]::AddRingFromCoordText($cn.InnerText) }
Write-Host ("[OK] KMLポリゴンリング登録: {0} 個" -f [KmlPolygonClipper]::RingsUtm53N.Count) -ForegroundColor Green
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
