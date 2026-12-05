$src = Join-Path (Split-Path -Parent $PSScriptRoot) "analysis_v10_perch_strict\run_v10_perch.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace 'v10','v11' -replace 'V10','V11'
$code = $code -replace '< 3\.0', '< 5.0'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $code
