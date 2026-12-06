$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$repoDir = $PSScriptRoot
$rootDir = Split-Path -Parent $repoDir

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " クマタカ卒論 GitHubリポジトリ 自動集約 & Push ツール" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. 各解析フォルダから最新のコード(.ps1/.bat)とサマリー結果(.csv/.png)を自動コピー
$syncMap = @(
    @{ Src = "analysis_v9_perch_refined";          DstScript = "scripts\01_perch_extraction\v9";  DstRes = "results\01_perch" },
    @{ Src = "analysis_v10_perch_strict";          DstScript = "scripts\01_perch_extraction\v10"; DstRes = "results\01_perch" },
    @{ Src = "analysis_v11_perch_strict";          DstScript = "scripts\01_perch_extraction\v11"; DstRes = "results\01_perch" },
    @{ Src = "analysis_v12_perch_trunk";           DstScript = "scripts\01_perch_extraction\v12_final"; DstRes = "results\01_perch" },
    @{ Src = "analysis_v13_perch_chain";           DstScript = "scripts\01_perch_extraction\v13"; DstRes = "results\01_perch" },
    @{ Src = "validation_mapry";                   DstScript = "scripts\02_mapry_validation";     DstRes = "results\02_mapry_validation" },
    @{ Src = "understory_analysis";                DstScript = "scripts\03_understory_and_vrm\v1"; DstRes = "results\03_understory_vrm" },
    @{ Src = "understory_analysis_v2_vrm3x3";      DstScript = "scripts\03_understory_and_vrm\v2_vrm3x3"; DstRes = "results\03_understory_vrm" },
    @{ Src = "understory_analysis_v3_surface_vrm"; DstScript = "scripts\03_understory_and_vrm\v3_surface"; DstRes = "results\03_understory_vrm" },
    @{ Src = "drone_comparison";                   DstScript = "scripts\04_drone_vs_mapry";       DstRes = "results\04_drone_vs_mapry" },
    @{ Src = "drone_void_3d_pockets";              DstScript = "scripts\05_drone_3d_pockets";     DstRes = "results\05_drone_3d_pockets" },
    @{ Src = "drone_void_3d_pockets_4x4x2";        DstScript = "scripts\06_drone_3d_pockets_4x4x2"; DstRes = "results\06_drone_3d_pockets_4x4x2" },
    @{ Src = "mapry_void_5x5x2";                   DstScript = "scripts\07_mapry_5x5x2";          DstRes = "results\07_mapry_5x5x2" },
    @{ Src = "mapry_void_4x4x2_full";              DstScript = "scripts\08_mapry_4x4x2_full";     DstRes = "results\08_mapry_4x4x2_full" },
    @{ Src = "drone_void_4x4x2_full";              DstScript = "scripts\09_drone_4x4x2_full";     DstRes = "results\09_drone_4x4x2_full" },
    @{ Src = "drone_tree_species";                 DstScript = "scripts\10_drone_tree_species";   DstRes = "results\10_drone_tree_species" },
    @{ Src = "drone_void_4x4x2_full_siteA_cut";    DstScript = "scripts\11_drone_4x4x2_siteA_cut"; DstRes = "results\11_drone_4x4x2_siteA_cut" },
    @{ Src = "drone_void_entrances_4x4x2";         DstScript = "scripts\12_drone_entrances";      DstRes = "results\12_drone_entrances" },
    @{ Src = "drone_void_4x4x2_full_siteA_cnoise"; DstScript = "scripts\13_drone_siteA_cnoise";   DstRes = "results\13_drone_siteA_cnoise" },
    @{ Src = "drone_void_4x4x2_full_edge_filtered"; DstScript = "scripts\14_drone_edge_filtered"; DstRes = "results\14_drone_edge_filtered" },
    @{ Src = "drone_void_4x4x2_full_siteA_raw_edge_filtered"; DstScript = "scripts\15_drone_siteA_raw_filtered"; DstRes = "results\15_drone_siteA_raw_filtered" },
    @{ Src = "drone_void_entrances_wada_v2";       DstScript = "scripts\16_drone_entrances_v2";   DstRes = "results\16_drone_entrances_v2" },
    @{ Src = "drone_void_4x4x2_full_siteA_polygon"; DstScript = "scripts\17_drone_siteA_polygon"; DstRes = "results\17_drone_siteA_polygon" },
    @{ Src = "drone_void_4x4x2_full_poly_outer_filtered"; DstScript = "scripts\18_drone_poly_outer_filtered"; DstRes = "results\18_drone_poly_outer_filtered" }
)

foreach ($m in $syncMap) {
    $sDir = Join-Path $rootDir $m.Src
    if (!(Test-Path $sDir)) { continue }
    $dScr = Join-Path $repoDir $m.DstScript
    $dRes = Join-Path $repoDir $m.DstRes
    New-Item -ItemType Directory -Path $dScr -Force | Out-Null
    New-Item -ItemType Directory -Path $dRes -Force | Out-Null

    Get-ChildItem -Path $sDir -File | Where-Object { $_.Extension -in ".ps1",".bat" } | ForEach-Object {
        Copy-Item $_.FullName -Destination (Join-Path $dScr $_.Name) -Force
    }
    # 50MB未満のCSV・PNG・ログのみコピー (巨大ボクセルCSVは除外)
    Get-ChildItem -Path $sDir -File | Where-Object { $_.Extension -in ".csv",".png",".txt" -and $_.Length -lt 50MB } | ForEach-Object {
        Copy-Item $_.FullName -Destination (Join-Path $dRes $_.Name) -Force
    }
}

Write-Host "[OK] 全スクリプト・結果CSV・グラフ画像の集約が完了しました。" -ForegroundColor Green

# 1.2. results/ 内の未掲載PNG画像を自動検出し、README.md 末尾へ自動追記 (30分自動Push対応)
$readmeFile = Join-Path $repoDir "README.md"
if (Test-Path $readmeFile) {
    $readmeRaw = Get-Content $readmeFile -Raw -Encoding UTF8
    $allPngs = Get-ChildItem -Path (Join-Path $repoDir "results") -Recurse -Filter "*.png" -ErrorAction SilentlyContinue | Sort-Object FullName
    $newPngs = @()
    foreach ($png in $allPngs) {
        $rel = ($png.FullName.Substring($repoDir.Length + 1)) -replace '\\', '/'
        if ($readmeRaw -notmatch [regex]::Escape($rel)) {
            $newPngs += $rel
        }
    }
    if ($newPngs.Count -gt 0) {
        $addSb = New-Object System.Text.StringBuilder
        if ($readmeRaw -notmatch '## 🆕 自動追加された最新マップ一覧') {
            [void]$addSb.AppendLine("")
            [void]$addSb.AppendLine("---")
            [void]$addSb.AppendLine("")
            [void]$addSb.AppendLine("## 🆕 自動追加された最新マップ一覧")
        }
        foreach ($rel in $newPngs) {
            $name = [System.IO.Path]::GetFileNameWithoutExtension($rel)
            [void]$addSb.AppendLine("### $name (`$rel`)")
            [void]$addSb.AppendLine("![$name]($rel)")
            [void]$addSb.AppendLine("")
        }
        [System.IO.File]::WriteAllText($readmeFile, ($readmeRaw + $addSb.ToString()), [System.Text.Encoding]::UTF8)
        Write-Host ("[OK] README.md に新規画像 {0} 枚を自動追記しました。" -f $newPngs.Count) -ForegroundColor Cyan
    }
}

# 1.5. 全コード検証用 Markdown (docs/03_ALL_SOURCE_CODES.md) と HTML のコードボタンセクションを自動生成
$codeItems = @(
    @{ Title = "1. 止まり木抽出 v9 (長さ2.0m + PCA直線性)";                  File = "scripts\01_perch_extraction\v9\run_v9_perch.ps1" },
    @{ Title = "2. 止まり木抽出 v10 (端1m除外 + 上下クリアランス基盤)";        File = "scripts\01_perch_extraction\v10\run_v10_perch.ps1" },
    @{ Title = "3. 止まり木抽出 v11 (垂直真下5.0m以上)";                       File = "scripts\01_perch_extraction\v11\run_v11_perch.ps1" },
    @{ Title = "4. 止まり木抽出 v12【最終確定版】(5~20m + 太い倒木 + 傾き45度以下 + 4ボクセル以上)"; File = "scripts\01_perch_extraction\v12_final\run_v12_perch.ps1" },
    @{ Title = "5. 止まり木抽出 v13 (高さ上限なし比較版)";                    File = "scripts\01_perch_extraction\v13\run_v13_perch.ps1" },
    @{ Title = "6. mapry 単木計測・現地調査比較スクリプト";                   File = "scripts\02_mapry_validation\run_mapry_validation.ps1" },
    @{ Title = "7. 下層遮蔽率・地表粗度解析 v1 (0-0.2m & 0.2-1.3m)";           File = "scripts\03_understory_and_vrm\v1\analyze_understory.ps1" },
    @{ Title = "8. 高精細DTM VRM解析 v2 (原著3x3移動窓 + 5%トリム平均)";       File = "scripts\03_understory_and_vrm\v2_vrm3x3\analyze_understory_v2.ps1" },
    @{ Title = "9. 0-0.2m 地表遮蔽表面 VRM解析 v3 (5cm/10cm解像度)";          File = "scripts\03_understory_and_vrm\v3_surface\analyze_surface_vrm.ps1" },
    @{ Title = "10. ドローン vs mapry 連続空隙比較 (GPS四隅切り出し)";        File = "scripts\04_drone_vs_mapry\run_drone_void_comparison.ps1" },
    @{ Title = "11. ドローン vs mapry 散布図描画 (PNG出力)";                  File = "scripts\04_drone_vs_mapry\plot_comparison.ps1" },
    @{ Title = "12. 3D連続空隙ポケット解析 (プロット別: 収縮->6近傍->膨張)";  File = "scripts\05_drone_3d_pockets\run_drone_3d_pockets.ps1" },
    @{ Title = "13. 広域ドローン全域 3D連続空隙ポケット解析 (HiOmi/HiOmi1)";  File = "scripts\05_drone_3d_pockets\run_wide_area_hiomi_pockets.ps1" },
    @{ Title = "14. 広域ドローン 10mメッシュ空隙率カラーマップ描画";          File = "scripts\05_drone_3d_pockets\plot_wide_area_map.ps1" }
)

$mdSb = New-Object System.Text.StringBuilder
[void]$mdSb.AppendLine("# 全解析スクリプト ソースコード完全一覧（事後検証用）")
[void]$mdSb.AppendLine("")
[void]$mdSb.AppendLine("各項目をクリックすると、バックグラウンドで実行したすべての PowerShell / C# コードの詳細が展開されます。")
[void]$mdSb.AppendLine("")

$htmlButtonsSb = New-Object System.Text.StringBuilder
[void]$htmlButtonsSb.AppendLine('<div class="card" id="all-codes">')
[void]$htmlButtonsSb.AppendLine('  <h2>💻 全解析プログラム 詳細ソースコード（クリックで展開・検証用）</h2>')
[void]$htmlButtonsSb.AppendLine('  <p style="font-size:13.5px;color:#59636e;">各ボタンを押すと、バックグラウンドで実行した全コード（PowerShell + 埋め込みC#）を確認できます。</p>')

foreach ($item in $codeItems) {
    $full = Join-Path $repoDir $item.File
    if (!(Test-Path $full)) { continue }
    $rawCode = Get-Content $full -Raw -Encoding UTF8

    # GitHub Markdown 用 (<details> 折りたたみ)
    [void]$mdSb.AppendLine("### $($item.Title)")
    [void]$mdSb.AppendLine("<details>")
    [void]$mdSb.AppendLine("<summary>🔍 コードを見る ($($item.File))</summary>")
    [void]$mdSb.AppendLine("")
    [void]$mdSb.AppendLine('```powershell')
    [void]$mdSb.AppendLine($rawCode.TrimEnd())
    [void]$mdSb.AppendLine('```')
    [void]$mdSb.AppendLine("</details>")
    [void]$mdSb.AppendLine("")

    # HTML ダッシュボード用 (ボタン風 <details>)
    $esc = [System.Net.WebUtility]::HtmlEncode($rawCode)
    [void]$htmlButtonsSb.AppendLine('  <details style="margin:10px 0;border:1px solid #d0d7de;border-radius:8px;overflow:hidden;">')
    [void]$htmlButtonsSb.AppendLine('    <summary style="cursor:pointer;padding:10px 14px;background:#eef5ff;color:#0550ae;font-weight:700;font-size:13.5px;">📄 ' + [System.Net.WebUtility]::HtmlEncode($item.Title) + ' <span style="font-weight:400;color:#59636e;">(' + $item.File + ')</span></summary>')
    [void]$htmlButtonsSb.AppendLine('    <pre style="margin:0;padding:14px;background:#f8fafc;color:#0550ae;border-top:1px solid #d0d7de;overflow-x:auto;font-size:12.5px;line-height:1.55;"><code>' + $esc + '</code></pre>')
    [void]$htmlButtonsSb.AppendLine('  </details>')
}
[void]$htmlButtonsSb.AppendLine('</div>')

$allCodesMd = Join-Path $repoDir "docs\03_ALL_SOURCE_CODES.md"
[System.IO.File]::WriteAllText($allCodesMd, $mdSb.ToString(), [System.Text.Encoding]::UTF8)

# HTML にコードボタンセクションと広域マップ画像を埋め込み
$htmlPath = Join-Path $repoDir "kumataka_thesis_summary.html"
if (Test-Path $htmlPath) {
    $htmlText = Get-Content $htmlPath -Raw -Encoding UTF8
    $mapSection = @"
  <div class="card">
    <h2>🗺️ 広域ドローン（HiOmi / HiOmi1）10mメッシュ空隙率マップ &amp; 精度比較図</h2>
    <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:16px;">
      <div><h4>HiOmi (サイトA全域)</h4><img src="results/05_drone_3d_pockets/HiOmi_SiteA_void_map.png" style="width:100%;border:1px solid #d0d7de;border-radius:6px;"></div>
      <div><h4>HiOmi1 (サイトB全域)</h4><img src="results/05_drone_3d_pockets/HiOmi1_SiteB_void_map.png" style="width:100%;border:1px solid #d0d7de;border-radius:6px;"></div>
    </div>
    <div style="margin-top:16px;"><h4>ドローン vs mapry 相関散布図</h4><img src="results/04_drone_vs_mapry/drone_vs_mapry_scatter.png" style="width:100%;max-width:900px;border:1px solid #d0d7de;border-radius:6px;"></div>
  </div>
"@
    if ($htmlText -notmatch 'id="all-codes"') {
        $htmlText = $htmlText -replace '  <!-- 参考文献 -->', ($mapSection + "`n" + $htmlButtonsSb.ToString() + "`n  <!-- 参考文献 -->")
        [System.IO.File]::WriteAllText($htmlPath, $htmlText, [System.Text.Encoding]::UTF8)
    }
}
Write-Host "[OK] docs/03_ALL_SOURCE_CODES.md および HTML詳細コードボタンを生成しました。" -ForegroundColor Green

# 2. Git 初期化 & コミット
Set-Location -Path $repoDir
if (!(Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "[!] Git がインストールされていません。https://git-scm.com/ からインストール後に再実行してください。" -ForegroundColor Yellow
    Write-Host "    (ファイル一式は $repoDir にすべて揃っていますので、GitHubのWeb画面からそのままアップロードも可能です！)" -ForegroundColor Cyan
    exit 0
}

$safePath = $repoDir -replace '\\','/'
git config --global --add safe.directory $safePath
if (!(Test-Path (Join-Path $repoDir ".git"))) {
    git init -b main
}
git config user.name "ryotayokoyama0809-boop"
git config user.email "ryotayokoyama0809-boop@users.noreply.github.com"
git add .
git commit -m "Add complete LiDAR analysis scripts, results, conversation history, and thesis methodology"

# 3. GitHub CLI (gh) または リモートURL入力によるPush
$hasRemote = (git remote) -contains "origin"
if (-not $hasRemote) {
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        Write-Host "`nGitHub CLI (gh) が見つかりました。自動でプライベートリポジトリ 'kumataka-lidar-thesis' を作成してPushしますか？ (Y/N)" -ForegroundColor Yellow
        $ans = Read-Host
        if ($ans -match "^[Yy]") {
            gh repo create kumataka-lidar-thesis --private --source=. --remote=origin --push
            Write-Host "`n[完了] GitHubへのリポジトリ作成＆Pushが完了しました！" -ForegroundColor Green
            exit 0
        }
    }
    Write-Host "`nGitHubで作成した空のリポジトリURLを入力してください (例: https://github.com/ユーザー名/kumataka-lidar-thesis.git)" -ForegroundColor Yellow
    Write-Host "(今すぐPushせずローカルGit保存だけで終える場合は、そのままEnterを押してください)" -ForegroundColor Gray
    $repoUrl = Read-Host "Repository URL"
    if (![string]::IsNullOrWhiteSpace($repoUrl)) {
        git remote add origin $repoUrl.Trim()
        git branch -M main
        git push -u origin main --force
        Write-Host "`n[完了] GitHubへのPushが完了しました！" -ForegroundColor Green
    } else {
        Write-Host "`n[OK] ローカルGitリポジトリへのコミットまで完了しました。後でもう一度このバッチを実行すればいつでもPushできます！" -ForegroundColor Green
    }
} else {
    git push -u origin main --force
    Write-Host "`n[完了] GitHubへの最新更新Pushが完了しました！" -ForegroundColor Green
}
