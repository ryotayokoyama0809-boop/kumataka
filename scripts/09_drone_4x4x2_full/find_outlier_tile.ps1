$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$csvPath = Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv"
$lasDir  = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"

$rows = Import-Csv $csvPath | Where-Object { [double]$_.Passable_Void_Vol_m3 -ge 2000 } |
    Sort-Object { [double]$_.Passable_Void_Vol_m3 } -Descending

Write-Host "=== HiOmi (サイトA) 2000 m3 以上の外れ値メッシュ ===" -ForegroundColor Cyan
$rows | Format-Table Grid10m_Center_UTM_X, Grid10m_Center_UTM_Y, Total_ForestAir_m3, Passable_Void_Vol_m3, Passable_Void_Pct, Mean_Canopy_H_m -AutoSize

# LASタイルのヘッダからBBox(UTM換算)を読んで該当タイルを特定
$csharp = @"
using System;
using System.IO;
public class TileFinder {
    public static double[] GetLasBBox(string path) {
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var br = new BinaryReader(fs)) {
            fs.Seek(179, SeekOrigin.Begin);
            double maxX = br.ReadDouble(), minX = br.ReadDouble();
            double maxY = br.ReadDouble(), minY = br.ReadDouble();
            return new double[] { minX, maxX, minY, maxY };
        }
    }
    public static void Jpr6ToUtm53N(double xEast, double yNorth, out double utmE, out double utmN) {
        double a = 6378137.0, f = 1.0 / 298.257222101, m0 = 0.9999;
        double lat0 = 36.0 * Math.PI / 180.0, lon0 = 136.0 * Math.PI / 180.0;
        double e2 = f * (2.0 - f), ep2 = e2 / (1.0 - e2);
        double c0 = 1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0;
        double c2 = 3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c4 = 15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c6 = 35.0 * e2 * e2 * e2 / 3072.0;
        double M0 = a * (c0 * lat0 - c2 * Math.Sin(2 * lat0) + c4 * Math.Sin(4 * lat0) - c6 * Math.Sin(6 * lat0));
        double M = M0 + yNorth / m0;
        double mu = M / (a * c0);
        double e1 = (1.0 - Math.Sqrt(1.0 - e2)) / (1.0 + Math.Sqrt(1.0 - e2));
        double phi1 = mu + (3.0 * e1 / 2.0 - 27.0 * e1 * e1 * e1 / 32.0) * Math.Sin(2 * mu)
                         + (21.0 * e1 * e1 / 16.0 - 55.0 * e1 * e1 * e1 * e1 / 32.0) * Math.Sin(4 * mu)
                         + (151.0 * e1 * e1 * e1 / 96.0) * Math.Sin(6 * mu);
        double sin1 = Math.Sin(phi1), cos1 = Math.Cos(phi1), tan1 = Math.Tan(phi1);
        double N1 = a / Math.Sqrt(1.0 - e2 * sin1 * sin1);
        double R1 = a * (1.0 - e2) / Math.Pow(1.0 - e2 * sin1 * sin1, 1.5);
        double T1 = tan1 * tan1, C1 = ep2 * cos1 * cos1;
        double D = xEast / (N1 * m0);
        double lat = phi1 - (N1 * tan1 / R1) * (D * D / 2.0 - (5.0 + 3.0 * T1 + 10.0 * C1 - 4.0 * C1 * C1 - 9.0 * ep2) * Math.Pow(D, 4) / 24.0);
        double lon = lon0 + (D - (1.0 + 2.0 * T1 + C1) * D * D * D / 6.0 + (5.0 - 2.0 * C1 + 28.0 * T1 - 3.0 * C1 * C1 + 8.0 * ep2 + 24.0 * T1 * T1) * Math.Pow(D, 5) / 120.0) / cos1;

        double k0 = 0.9996, uLon0 = 135.0 * Math.PI / 180.0;
        double fW = 1.0 / 298.257223563, e2W = fW * (2.0 - fW), ep2W = e2W / (1.0 - e2W);
        double sinL = Math.Sin(lat), cosL = Math.Cos(lat), tanL = Math.Tan(lat);
        double NW = a / Math.Sqrt(1.0 - e2W * sinL * sinL), TW = tanL * tanL, CW = ep2W * cosL * cosL, AW = (lon - uLon0) * cosL;
        double MW = a * ((1.0 - e2W / 4.0 - 3.0 * e2W * e2W / 64.0) * lat - (3.0 * e2W / 8.0 + 3.0 * e2W * e2W / 32.0) * Math.Sin(2 * lat) + (15.0 * e2W * e2W / 256.0) * Math.Sin(4 * lat));
        utmE = 500000.0 + k0 * NW * (AW + (1 - TW + CW) * AW * AW * AW / 6.0 + (5 - 18 * TW + TW * TW + 72 * CW - 58 * ep2W) * Math.Pow(AW, 5) / 120.0);
        utmN = k0 * (MW + NW * tanL * (AW * AW / 2.0 + (5 - TW + 9 * CW + 4 * CW * CW) * Math.Pow(AW, 4) / 24.0));
    }
}
"@
Add-Type -TypeDefinition $csharp -Language CSharp

$tiles = Get-ChildItem -Path $lasDir -Filter "*.las"
$outReport = New-Object System.Text.StringBuilder
[void]$outReport.AppendLine("=== HiOmi (サイトA) 2000 m3 以上の外れ値メッシュ ===")
foreach ($r in $rows) {
    [void]$outReport.AppendLine(("UTM=({0}, {1}) Air={2} Void={3} ({4}%) MeanH={5}" -f $r.Grid10m_Center_UTM_X, $r.Grid10m_Center_UTM_Y, $r.Total_ForestAir_m3, $r.Passable_Void_Vol_m3, $r.Passable_Void_Pct, $r.Mean_Canopy_Height_m))
}
[void]$outReport.AppendLine("")
[void]$outReport.AppendLine("=== 該当するドローンLASタイル名 ===")
Write-Host "=== 該当するドローンLASタイル名 ===" -ForegroundColor Yellow
foreach ($r in $rows) {
    $ux = [double]$r.Grid10m_Center_UTM_X
    $uy = [double]$r.Grid10m_Center_UTM_Y
    $matched = @()
    foreach ($t in $tiles) {
        $bb = [TileFinder]::GetLasBBox($t.FullName)
        if ($ux -ge ($bb[0] - 5) -and $ux -le ($bb[1] + 5) -and $uy -ge ($bb[2] - 5) -and $uy -le ($bb[3] + 5)) {
            $matched += $t.Name
        }
    }
    $line = "  UTM=({0}, {1}) Vol={2} m3 -> {3}" -f $ux, $uy, $r.Passable_Void_Vol_m3, ($matched -join ", ")
    Write-Host $line -ForegroundColor Green
    [void]$outReport.AppendLine($line)
}
$repPath = Join-Path $PSScriptRoot "outlier_report.txt"
[System.IO.File]::WriteAllText($repPath, $outReport.ToString(), [System.Text.Encoding]::UTF8)
Write-Host "`n保存完了: $repPath" -ForegroundColor Cyan
