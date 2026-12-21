$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcMap  = Join-Path $rootDir "drone_void_3d_pockets\plot_wide_area_map.ps1"

# 1. KML読み込み (kimigahata_resolved.kml があればそれを使用、なければ NetworkLink から取得)
$resolvedKml = Join-Path $PSScriptRoot "kimigahata_resolved.kml"
if (!(Test-Path $resolvedKml)) {
    $kmlFile = Get-ChildItem -Path $rootDir -Filter "*君ヶ畑*ポリゴン*.kml" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($kmlFile) {
        [xml]$kx = Get-Content $kmlFile.FullName -Raw -Encoding UTF8
        $cn = $kx.SelectNodes("//*[local-name()='coordinates']")
        if ($cn.Count -gt 0) {
            Copy-Item $kmlFile.FullName $resolvedKml -Force
        } else {
            $href = $kx.SelectSingleNode("//*[local-name()='NetworkLink']//*[local-name()='href']")
            if ($href) {
                $wc = New-Object System.Net.WebClient; $wc.Encoding = [System.Text.Encoding]::UTF8
                [System.IO.File]::WriteAllText($resolvedKml, $wc.DownloadString($href.InnerText.Trim()), [System.Text.Encoding]::UTF8)
            }
        }
    }
}
if (!(Test-Path $resolvedKml)) { Write-Host "[ERROR] KMLが見つかりません。" -ForegroundColor Red; exit 1 }
[xml]$kmlXml = Get-Content $resolvedKml -Raw -Encoding UTF8
$coordNodes = $kmlXml.SelectNodes("//*[local-name()='coordinates']")

# 2. C# ポリゴン判定 (1回のみコンパイル)
$polyCs = @"
using System;
using System.Collections.Generic;
using System.Globalization;

public class KmlPolyClip2
{
    public static List<double[]> Rings = new List<double[]>();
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
    public static void AddRing(string coordText)
    {
        var tokens = coordText.Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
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
        if (pts.Count >= 6) Rings.Add(pts.ToArray());
    }
    public static bool Inside(double px, double py)
    {
        if (Rings.Count == 0) return false;
        // 最も点数の多い(または最大の)外縁ポリゴンのみを使用 (内部のポイント用小リングを無視)
        double[] outer = Rings[0];
        foreach (var r in Rings) { if (r.Length > outer.Length) outer = r; }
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
[KmlPolyClip2]::Rings.Clear()
foreach ($cn in $coordNodes) { [KmlPolyClip2]::AddRing($cn.InnerText) }
Write-Host ("[OK] KMLポリゴンリング読み込み: {0} 個" -f [KmlPolyClip2]::Rings.Count) -ForegroundColor Green

# 3. 解析済みサイトA元データ (drone_void_4x4x2_full) をポリゴン内側のみでクリップ
$inCsv  = Join-Path $rootDir "drone_void_4x4x2_full\HiOmi_SiteA_10m_grid_map.csv"
$outCsv = Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv"
$rows = Import-Csv $inCsv
$kept = @()
foreach ($r in $rows) {
    if ([KmlPolyClip2]::Inside([double]$r.Grid10m_Center_UTM_X, [double]$r.Grid10m_Center_UTM_Y)) {
        $kept += $r
    }
}
$kept | Export-Csv -Path $outCsv -NoTypeInformation -Encoding UTF8

$sumAir  = ($kept | ForEach-Object { [double]$_.Total_ForestAir_m3 } | Measure-Object -Sum).Sum
$sumVoid = ($kept | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Measure-Object -Sum).Sum
$maxVol  = ($kept | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Measure-Object -Maximum).Maximum
$pct     = if ($sumAir -gt 0) { $sumVoid * 100.0 / $sumAir } else { 0 }

$summary = "HiOmi_SiteA (KMLポリゴン自動クリップ): 残メッシュ=$($kept.Count)/$($rows.Count) | 総空気=$([math]::Round($sumAir,1))m3 | 通過可能空隙=$([math]::Round($sumVoid,1))m3 ($([math]::Round($pct,2))%) | 10m最大=$([math]::Round($maxVol,1))m3"
Write-Host $summary -ForegroundColor Green
[System.IO.File]::WriteAllText((Join-Path $PSScriptRoot "polygon_clip_summary.txt"), $summary, [System.Text.Encoding]::UTF8)

# 4. マップ描画
$c3 = (Get-Content $srcMap -Raw -Encoding UTF8) -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $c3
