$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root "mapry_void_5x5x2\run_mapry_5x5x2.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace '\$WIN_XY\s*=\s*5', '$WIN_XY = 4'
$code = $code -replace '\$MIN_HAG\s*=\s*[0-9\.]+', '$MIN_HAG = 0.2'
$code = $code -replace '\$MIN_PTS_SOLID\s*=\s*\d+', '$MIN_PTS_SOLID = 10'
$code = $code -replace '5x5x2', '4x4x2_full' -replace '2\.5x2\.5x1\.0m', '2.0x2.0x1.0m' -replace 'Mapry552', 'Mapry442Full'
$code = $code -replace '<= 2\.5', '<= 2.0'
# 1-4等の斜め切り出し境界で、点群の無い外縁に隣接樹高CHMが張り出して箱がはみ出すのを防ぐ
$code = $code -replace 'chm\[x, y\] = c > 0 \? s / c : dtm\[x, y\];', 'chm[x, y] = dtm[x, y];'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $code
