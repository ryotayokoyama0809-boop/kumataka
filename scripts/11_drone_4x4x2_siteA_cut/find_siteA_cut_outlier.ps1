$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$csvPath = Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv"
$lasDir  = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"

$rows = Import-Csv $csvPath | Sort-Object { [double]$_.Passable_Void_Vol_m3 } -Descending | Select-Object -First 15

$csharp = @"
using System;
using System.IO;
public class SiteACutTileFinder {
    public static double[] GetLasBBox(string path) {
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var br = new BinaryReader(fs)) {
            fs.Seek(179, SeekOrigin.Begin);
            double maxX = br.ReadDouble(), minX = br.ReadDouble();
            double maxY = br.ReadDouble(), minY = br.ReadDouble();
            return new double[] { minX, maxX, minY, maxY };
        }
    }
}
"@
Add-Type -TypeDefinition $csharp -Language CSharp

$tiles = Get-ChildItem -Path $lasDir -Filter "*.las" | Where-Object { $_.Name -ne "cloud0.las" }
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("=== HiOmi_SiteA (cloud0_cut版) 空隙体積 上位15メッシュ & 該当LASファイル ===")
Write-Host "=== HiOmi_SiteA (cloud0_cut版) 空隙体積 上位15メッシュ ===" -ForegroundColor Cyan

foreach ($r in $rows) {
    $ux = [double]$r.Grid10m_Center_UTM_X
    $uy = [double]$r.Grid10m_Center_UTM_Y
    $matched = @()
    foreach ($t in $tiles) {
        $bb = [SiteACutTileFinder]::GetLasBBox($t.FullName)
        if ($ux -ge ($bb[0] - 5) -and $ux -le ($bb[1] + 5) -and $uy -ge ($bb[2] - 5) -and $uy -le ($bb[3] + 5)) {
            $matched += $t.Name
        }
    }
    $line = "UTM=({0}, {1}) | 体積={2} m3 ({3}%) | 平均樹高={4}m -> ファイル: {5}" -f `
        $ux, $uy, $r.Passable_Void_Vol_m3, $r.Passable_Void_Pct, $r.Mean_Canopy_Height_m, ($matched -join ", ")
    Write-Host $line -ForegroundColor Yellow
    [void]$sb.AppendLine($line)
}

$outTxt = Join-Path $PSScriptRoot "siteA_cut_outlier_top15.txt"
[System.IO.File]::WriteAllText($outTxt, $sb.ToString(), [System.Text.Encoding]::UTF8)
Write-Host "`n保存完了: $outTxt" -ForegroundColor Green
