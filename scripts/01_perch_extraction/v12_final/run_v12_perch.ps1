$src = Join-Path (Split-Path -Parent $PSScriptRoot) "analysis_v10_perch_strict\run_v10_perch.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace 'v10','v12' -replace 'V10','V12'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# 1. 地上2.0m以上~20.0m未満、垂直真下5.0m未満でも太い倒木等(PointCount >= 80)なら許可、20.0m以上は除外
$code = $code -replace 'if \(hag < 3\.0\) continue;', 'if (hag < 2.0 || hag >= 20.0) continue;'
$code = $code -replace 'if \(minZGrid\[ix, iy\] == double\.MaxValue \|\| \(pv\.Z - minZGrid\[ix, iy\]\) < 3\.0\)', 'if (minZGrid[ix, iy] == double.MaxValue || (pv.Z - minZGrid[ix, iy]) >= 20.0 || ((pv.Z - minZGrid[ix, iy]) < 5.0 && pv.PointCount < 80))'

# 2. 4ボクセル以上 & 長さ1.5m以上 & 傾き45度以下 (垂直スパン dz <= 水平長さ len)
$code = $code -replace 'bool pass20m = \(len >= 1\.0 && isLinearBranch\);', @'
double minBz = double.MaxValue, maxBz = double.MinValue;
            foreach (var v in br) { if (v.Z < minBz) minBz = v.Z; if (v.Z > maxBz) maxBz = v.Z; }
            bool tiltOk = ((maxBz - minBz) <= len);
            bool pass20m = (br.Count >= 4 && len >= 1.5 && isLinearBranch && tiltOk);
'@

Invoke-Expression $code
