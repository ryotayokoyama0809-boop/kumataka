$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

$polyCs = @"
using System;
using System.Collections.Generic;
using System.Globalization;

public class KmlOuterClip
{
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
    public static double[] ParseLargestOuterRing(string[] coordTexts)
    {
        double[] best = null;
        foreach (var ct in coordTexts)
        {
            var tokens = ct.Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            var pts = new List<double>();
            foreach (var tok in tokens)
            {
                var parts = tok.Split(',');
                if (parts.Length < 2) continue;
                double lon = double.Parse(parts[0], CultureInfo.InvariantCulture);
                double lat = double.Parse(parts[1], CultureInfo.InvariantCulture);
                double ux, uy; LatLonToUtm53N(lat, lon, out ux, out uy);
                pts.Add(ux); pts.Add(uy);
            }
            if (pts.Count >= 6 && (best == null || pts.Count > best.Length)) best = pts.ToArray();
        }
        return best;
    }
    public static bool Inside(double px, double py, double[] outer)
    {
        if (outer == null) return true;
        bool inside = false;
        int n = outer.Length / 2;
        for (int i = 0, j = n - 1; i < n; j = i++)
        {
            double xi = outer[i * 2], yi = outer[i * 2 + 1];
            double xj = outer[j * 2], yj = outer[j * 2 + 1];
            if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi))
                inside = !inside;
        }
        return inside;
    }
}
"@
Add-Type -TypeDefinition $polyCs -Language CSharp

function Resolve-KmlRing($kmlPattern, $cacheName) {
    $cachePath = Join-Path $PSScriptRoot $cacheName
    if (!(Test-Path $cachePath)) {
        $kf = Get-ChildItem -Path $rootDir -Filter $kmlPattern -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($kf) {
            [xml]$kx = Get-Content $kf.FullName -Raw -Encoding UTF8
            $cn = $kx.SelectNodes("//*[local-name()='coordinates']")
            if ($cn.Count -gt 0) {
                Copy-Item $kf.FullName $cachePath -Force
            } else {
                $href = $kx.SelectSingleNode("//*[local-name()='NetworkLink']//*[local-name()='href']")
                if ($href) {
                    $wc = New-Object System.Net.WebClient; $wc.Encoding = [System.Text.Encoding]::UTF8
                    [System.IO.File]::WriteAllText($cachePath, $wc.DownloadString($href.InnerText.Trim()), [System.Text.Encoding]::UTF8)
                }
            }
        }
    }
    if (!(Test-Path $cachePath)) { return $null }
    [xml]$x = Get-Content $cachePath -Raw -Encoding UTF8
    $texts = @($x.SelectNodes("//*[local-name()='coordinates']") | ForEach-Object { $_.InnerText })
    return [KmlOuterClip]::ParseLargestOuterRing($texts)
}

function Process-PolyOuterFiltered($inCsv, $outCsv, $ring, $label, $repSb) {
    if (!(Test-Path $inCsv)) { Write-Host "[Skip] Missing $inCsv" -ForegroundColor Yellow; return }
    $rows = Import-Csv $inCsv
    $insideVols = @()
    foreach ($r in $rows) {
        if ([KmlOuterClip]::Inside([double]$r.Grid10m_Center_UTM_X, [double]$r.Grid10m_Center_UTM_Y, $ring)) {
            $insideVols += [double]$r.Passable_Void_Vol_m3
        }
    }
    $sortedIn = $insideVols | Sort-Object
    $q1In = $sortedIn[[int]($sortedIn.Count * 0.25)]
    $q3In = $sortedIn[[int]($sortedIn.Count * 0.75)]
    $iqrIn = $q3In - $q1In
    $tukeyIn = $q3In + 1.5 * $iqrIn

    $kept = @(); $removedOutside = 0
    $keptInfo = @()
    foreach ($r in $rows) {
        $ux = [double]$r.Grid10m_Center_UTM_X
        $uy = [double]$r.Grid10m_Center_UTM_Y
        $v  = [double]$r.Passable_Void_Vol_m3
        $isInside = [KmlOuterClip]::Inside($ux, $uy, $ring)
        # ポリゴン内側は一切消さず、ポリゴン外側のみ「ポリゴン内Tukey基準 (Q3 + 1.5*IQR)」を超える異常値を除外
        if (-not $isInside -and $v -gt $tukeyIn) {
            $removedOutside++
        } else {
            $kept += $r
            $keptInfo += [PSCustomObject]@{ X=$ux; Y=$uy; Vol=$v; Inside=$isInside }
        }
    }
    $kept | Export-Csv -Path $outCsv -NoTypeInformation -Encoding UTF8
    $newMax = ($kept | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Measure-Object -Maximum).Maximum
    $msg = "[{0}] 元={1} -> 残={2} | ポリゴン内Tukey基準={3:F1}m3 (Q1={4:F1}, Q3={5:F1}) | ポリゴン外除外={6}個 | 残存最大={7:F1}m3" -f `
        $label, $rows.Count, $kept.Count, $tukeyIn, $q1In, $q3In, $removedOutside, $newMax
    Write-Host $msg -ForegroundColor Green
    [void]$repSb.AppendLine($msg)
    $top5 = $keptInfo | Sort-Object Vol -Descending | Select-Object -First 5
    foreach ($t in $top5) {
        $posTag = if ($t.Inside) { "ポリゴン内" } else { "ポリゴン外" }
        $tLine = "   Top: UTM=({0:F1}, {1:F1}) Vol={2:F1}m3 [{3}]" -f $t.X, $t.Y, $t.Vol, $posTag
        Write-Host $tLine -ForegroundColor Cyan
        [void]$repSb.AppendLine($tLine)
    }
}

$ringA = Resolve-KmlRing "*君ヶ畑*ポリゴン*.kml" "kimigahata_resolved.kml"
$ringB = Resolve-KmlRing "*南後谷*ポリゴン*.kml" "minamiushirodani_resolved.kml"

$repSb = New-Object System.Text.StringBuilder
Process-PolyOuterFiltered (Join-Path $rootDir "drone_void_4x4x2_full\HiOmi_SiteA_10m_grid_map.csv")  (Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv")  $ringA "HiOmi (サイトA)" $repSb
Process-PolyOuterFiltered (Join-Path $rootDir "drone_void_4x4x2_full\HiOmi1_SiteB_10m_grid_map.csv") (Join-Path $PSScriptRoot "HiOmi1_SiteB_10m_grid_map.csv") $ringB "HiOmi1 (サイトB)" $repSb
[System.IO.File]::WriteAllText((Join-Path $PSScriptRoot "filter_report.txt"), $repSb.ToString(), [System.Text.Encoding]::UTF8)

$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
