$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$srcBase = Join-Path $rootDir "drone_void_entrances_4x4x2\run_drone_entrances.ps1"

$code = (Get-Content $srcBase -Raw -Encoding UTF8)
# 出力先を新フォルダへ
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# 和田修論 (6-1-1) に基づき、ギャップ定義を「4.0m以下」から「DCHM <= 2.0m (開放空間・森林ギャップ)」へ厳密化
$code = $code -replace 'double topHag = \(gMinZ \+ \(topSolidIz\[cx, cy\] \+ 0\.5\) \* vsize\) - smoothDtm\[cx, cy\];\s*if \(topHag > 4\.0\) isLowGap = false;', @'
double dchmVal = chm[cx, cy] - smoothDtm[cx, cy];
                if (dchmVal > 2.0) isLowGap = false;
'@

# タイトルを「和田修論統合改良版 (DCHM<=2mギャップ + 2x2x1m連続空隙接続)」に更新
$code = $code -replace '林内入り口 \(樹冠ギャップ \+ 斜面横向き開口\) 抽出', '林内入り口抽出【和田修論統合版: DCHM<=2mギャップ + 3D連続空隙接続】'
$code = $code -replace '① 樹冠ギャップ入口 占有率', '① 樹冠ギャップ入口 (DCHM<=2m・連続空隙接続) 占有率'
$code = $code -replace '② 斜面・林縁 横向き入口 占有率', '② 樹冠段差・斜面横向き入口 (>=2x1m開口) 占有率'
$code = $code -replace '林内進入入口 統合マップ \(ギャップ \+ 斜面横向き\)', '林内進入入口 統合マップ【和田修論統合改良版】'

Invoke-Expression $code
