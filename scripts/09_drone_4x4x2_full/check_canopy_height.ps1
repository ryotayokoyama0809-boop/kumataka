$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$sb = New-Object System.Text.StringBuilder

foreach ($item in @(
    @{ File="HiOmi_SiteA_10m_grid_map.csv";  Label="HiOmi (サイトA)" },
    @{ File="HiOmi1_SiteB_10m_grid_map.csv"; Label="HiOmi1 (サイトB)" }
)) {
    $rows = Import-Csv (Join-Path $PSScriptRoot $item.File)
    $hs = @($rows | ForEach-Object { [double]$_.Mean_CanopyH_m } | Where-Object { $_ -gt 0 } | Sort-Object)
    $n = $hs.Count
    $mean = ($hs | Measure-Object -Average).Average
    $med  = $hs[[int]($n * 0.5)]
    $q1   = $hs[[int]($n * 0.25)]
    $q3   = $hs[[int]($n * 0.75)]
    $p90  = $hs[[int]($n * 0.90)]
    $p95  = $hs[[int]($n * 0.95)]
    $max  = $hs[$n - 1]

    $msg = @"
=== $($item.Label) (有効メッシュ n=$n) ===
  平均樹高 (Mean)   : $([math]::Round($mean, 2)) m  -> 10x10xMean = $([math]::Round($mean * 100, 0)) m3
  中央値樹高 (Med)  : $([math]::Round($med, 2)) m  -> 10x10xMed  = $([math]::Round($med * 100, 0)) m3
  Q1 ~ Q3           : $([math]::Round($q1, 2)) m ~ $([math]::Round($q3, 2)) m
  P90 / P95 / Max   : $([math]::Round($p90, 2)) m / $([math]::Round($p95, 2)) m / $([math]::Round($max, 2)) m
"@
    Write-Host $msg -ForegroundColor Cyan
    [void]$sb.AppendLine($msg)
}

$outTxt = Join-Path $PSScriptRoot "canopy_height_stats.txt"
[System.IO.File]::WriteAllText($outTxt, $sb.ToString(), [System.Text.Encoding]::UTF8)
Write-Host "保存完了: $outTxt" -ForegroundColor Green
