# ==============================================================================
# GitHub README Image Manager + P99 Final Sync & Push UI
# ==============================================================================
$ErrorActionPreference = "Stop"

$repoDir    = $PSScriptRoot
$readmePath = Join-Path $repoDir "README.md"

$srcWorkspace = "D:\滋賀調査\antigravity"
if (-not (Test-Path (Join-Path $srcWorkspace "drone_void_4x4x2_final_p99_cleaned"))) {
    $srcWorkspace = "D:\shigatyousa\antigravity"
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# ------------------------------------------------------------------------------
# Helper: Parse all ![alt](path) occurrences in README.md
# ------------------------------------------------------------------------------
function Get-ReadmeImages {
    $lines = [System.IO.File]::ReadAllLines($readmePath, [System.Text.Encoding]::UTF8)
    $items = New-Object 'System.Collections.Generic.List[PSCustomObject]'
    $rx = [regex]'!\[([^\]]*)\]\(([^)]+)\)'
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $matches = $rx.Matches($lines[$i])
        foreach ($m in $matches) {
            $alt = $m.Groups[1].Value
            $rel = $m.Groups[2].Value
            $items.Add([PSCustomObject]@{
                LineIdx  = $i
                Alt      = $alt
                RelPath  = $rel
                FullPath = (Join-Path $repoDir ($rel -replace '/', '\'))
                RawToken = $m.Value
                Display  = ("L{0,3}: {1}  [{2}]" -f ($i + 1), $alt, $rel)
            })
        }
    }
    return $items
}

# ------------------------------------------------------------------------------
# Build GUI
# ------------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = "GitHub README 画像削除 & 最終版反映ツール"
$form.Size = New-Object System.Drawing.Size(1120, 740)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 247, 250)
$form.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "GitHub (README.md) 掲載画像の選択削除 ＆ P99確定版の反映・Push"
$lblTitle.Location = New-Object System.Drawing.Point(20, 12)
$lblTitle.Size = New-Object System.Drawing.Size(1060, 28)
$lblTitle.Font = New-Object System.Drawing.Font("Meiryo UI", 12, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($lblTitle)

# Left: Image CheckedListBox
$lblList = New-Object System.Windows.Forms.Label
$lblList.Text = "削除したい画像にチェックを入れてください（クリックで右にプレビュー表示）:"
$lblList.Location = New-Object System.Drawing.Point(20, 48)
$lblList.Size = New-Object System.Drawing.Size(580, 22)
$form.Controls.Add($lblList)

$chkList = New-Object System.Windows.Forms.CheckedListBox
$chkList.Location = New-Object System.Drawing.Point(20, 74)
$chkList.Size = New-Object System.Drawing.Size(580, 460)
$chkList.CheckOnClick = $true
$chkList.HorizontalScrollbar = $true
$form.Controls.Add($chkList)

$btnSelAll = New-Object System.Windows.Forms.Button
$btnSelAll.Text = "全選択"
$btnSelAll.Location = New-Object System.Drawing.Point(20, 542)
$btnSelAll.Size = New-Object System.Drawing.Size(95, 32)
$form.Controls.Add($btnSelAll)

$btnSelNone = New-Object System.Windows.Forms.Button
$btnSelNone.Text = "全解除"
$btnSelNone.Location = New-Object System.Drawing.Point(122, 542)
$btnSelNone.Size = New-Object System.Drawing.Size(95, 32)
$form.Controls.Add($btnSelNone)

$btnSelOld = New-Object System.Windows.Forms.Button
$btnSelOld.Text = "旧試行(14〜18・末尾)を選択"
$btnSelOld.Location = New-Object System.Drawing.Point(224, 542)
$btnSelOld.Size = New-Object System.Drawing.Size(210, 32)
$form.Controls.Add($btnSelOld)

$chkDelDisk = New-Object System.Windows.Forms.CheckBox
$chkDelDisk.Text = "実ファイル（results/*.png）もディスクから削除する"
$chkDelDisk.Location = New-Object System.Drawing.Point(20, 584)
$chkDelDisk.Size = New-Object System.Drawing.Size(420, 24)
$form.Controls.Add($chkDelDisk)

$btnDelete = New-Object System.Windows.Forms.Button
$btnDelete.Text = "1. チェックした画像を README.md から削除して保存"
$btnDelete.Location = New-Object System.Drawing.Point(20, 616)
$btnDelete.Size = New-Object System.Drawing.Size(580, 44)
$btnDelete.BackColor = [System.Drawing.Color]::FromArgb(198, 40, 40)
$btnDelete.ForeColor = [System.Drawing.Color]::White
$btnDelete.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnDelete.Font = New-Object System.Drawing.Font("Meiryo UI", 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnDelete)

# Right: Preview + Sync + Push
$lblPrev = New-Object System.Windows.Forms.Label
$lblPrev.Text = "選択中の画像プレビュー:"
$lblPrev.Location = New-Object System.Drawing.Point(620, 48)
$lblPrev.Size = New-Object System.Drawing.Size(460, 22)
$form.Controls.Add($lblPrev)

$picBox = New-Object System.Windows.Forms.PictureBox
$picBox.Location = New-Object System.Drawing.Point(620, 74)
$picBox.Size = New-Object System.Drawing.Size(460, 340)
$picBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$picBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$picBox.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($picBox)

$btnSync = New-Object System.Windows.Forms.Button
$btnSync.Text = "2. 最新P99確定版 + 外縁バッファ版を github フォルダに反映"
$btnSync.Location = New-Object System.Drawing.Point(620, 428)
$btnSync.Size = New-Object System.Drawing.Size(460, 44)
$btnSync.BackColor = [System.Drawing.Color]::FromArgb(25, 118, 210)
$btnSync.ForeColor = [System.Drawing.Color]::White
$btnSync.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSync.Font = New-Object System.Drawing.Font("Meiryo UI", 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnSync)

$btnPush = New-Object System.Windows.Forms.Button
$btnPush.Text = "3. GitHub へ Push (git add / commit / push)"
$btnPush.Location = New-Object System.Drawing.Point(620, 482)
$btnPush.Size = New-Object System.Drawing.Size(460, 44)
$btnPush.BackColor = [System.Drawing.Color]::FromArgb(46, 125, 50)
$btnPush.ForeColor = [System.Drawing.Color]::White
$btnPush.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnPush.Font = New-Object System.Drawing.Font("Meiryo UI", 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnPush)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(620, 536)
$txtLog.Size = New-Object System.Drawing.Size(460, 124)
$txtLog.Multiline = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.ReadOnly = $true
$txtLog.BackColor = [System.Drawing.Color]::White
$txtLog.Font = New-Object System.Drawing.Font("Consolas", 8.5)
$form.Controls.Add($txtLog)

$script:imgItems = @()

function Reload-ImageList {
    $chkList.Items.Clear()
    $script:imgItems = Get-ReadmeImages
    foreach ($it in $script:imgItems) {
        [void]$chkList.Items.Add($it.Display)
    }
    $txtLog.AppendText("Loaded $($script:imgItems.Count) images from README.md`r`n")
}

$chkList.Add_SelectedIndexChanged({
    $idx = $chkList.SelectedIndex
    if ($idx -lt 0 -or $idx -ge $script:imgItems.Count) { return }
    $it = $script:imgItems[$idx]
    if ($picBox.Image -ne $null) { $picBox.Image.Dispose(); $picBox.Image = $null }
    if (Test-Path $it.FullPath) {
        $fs = [System.IO.File]::OpenRead($it.FullPath)
        $picBox.Image = [System.Drawing.Image]::FromStream($fs)
        $fs.Close()
    }
})

$btnSelAll.Add_Click({
    for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $true) }
})
$btnSelNone.Add_Click({
    for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $false) }
})
$btnSelOld.Add_Click({
    for ($i = 0; $i -lt $script:imgItems.Count; $i++) {
        $it = $script:imgItems[$i]
        $isOld = ($it.RelPath -match 'results/(14|15|17|18)_') -or ($it.LineIdx -ge 180)
        $chkList.SetItemChecked($i, $isOld)
    }
})

$btnDelete.Add_Click({
    $toDel = @()
    for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
        if ($chkList.GetItemChecked($i)) { $toDel += $script:imgItems[$i] }
    }
    if ($toDel.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("削除する画像にチェックを入れてください。", "未選択") | Out-Null
        return
    }

    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in [System.IO.File]::ReadAllLines($readmePath, [System.Text.Encoding]::UTF8)) {
        $lines.Add($ln)
    }

    $delTokens = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($d in $toDel) {
        [void]$delTokens.Add($d.RawToken)
        if ($chkDelDisk.Checked -and (Test-Path $d.FullPath)) {
            Remove-Item -LiteralPath $d.FullPath -Force
        }
    }

    $newLines = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $ln = $lines[$i]
        $modified = $ln
        foreach ($tok in $delTokens) {
            if ($modified.Contains($tok)) {
                $modified = $modified.Replace($tok, "")
            }
        }
        # Skip lines that became empty image lines or empty table rows like "|  |  |"
        if ($modified -ne $ln) {
            $trimmed = $modified.Trim()
            if ($trimmed -eq "" -or $trimmed -match '^\|[\s\|]*\|$') {
                # Also drop preceding "### ..." header if it belonged only to this standalone image
                if ($newLines.Count -gt 0 -and $newLines[$newLines.Count - 1] -match '^###\s+') {
                    $newLines.RemoveAt($newLines.Count - 1)
                }
                continue
            }
        }
        $newLines.Add($modified)
    }

    [System.IO.File]::WriteAllLines($readmePath, $newLines, (New-Object System.Text.UTF8Encoding($false)))
    $txtLog.AppendText("Removed $($toDel.Count) image(s) from README.md`r`n")
    Reload-ImageList
})

$btnSync.Add_Click({
    $p99Src = Join-Path $srcWorkspace "drone_void_4x4x2_final_p99_cleaned"
    $inspSrc = Join-Path $srcWorkspace "drone_void_66_p99_inspector"
    $edgeSrc = Join-Path $srcWorkspace "drone_void_4x4x2_edge_buffer_cleaned"

    $p99ResDst  = Join-Path $repoDir "results\19_drone_p99_final"
    $p99ScrDst  = Join-Path $repoDir "scripts\19_drone_p99_final"
    $edgeResDst = Join-Path $repoDir "results\20_drone_edge_buffer"
    $edgeScrDst = Join-Path $repoDir "scripts\20_drone_edge_buffer"

    New-Item -ItemType Directory -Force -Path $p99ResDst, $p99ScrDst | Out-Null

    if (Test-Path $p99Src) {
        Copy-Item (Join-Path $p99Src "*.png") $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $p99Src "*.csv") $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $p99Src "*.txt") $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $p99Src "*.md")  $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $p99Src "*.ps1") $p99ScrDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $p99Src "*.bat") $p99ScrDst -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $inspSrc) {
        Copy-Item (Join-Path $inspSrc "66_p99_classification.csv") $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $inspSrc "66_p99_summary.txt")        $p99ResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $inspSrc "inspect_66_p99.ps1")        $p99ScrDst -Force -ErrorAction SilentlyContinue
    }

    if (Test-Path $edgeSrc) {
        New-Item -ItemType Directory -Force -Path $edgeResDst, $edgeScrDst | Out-Null
        Copy-Item (Join-Path $edgeSrc "*.png") $edgeResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $edgeSrc "*.csv") $edgeResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $edgeSrc "*.txt") $edgeResDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $edgeSrc "*.ps1") $edgeScrDst -Force -ErrorAction SilentlyContinue
        Copy-Item (Join-Path $edgeSrc "*.bat") $edgeScrDst -Force -ErrorAction SilentlyContinue
    }

    # Add P99 Final section to README.md if not yet present
    $readmeText = [System.IO.File]::ReadAllText($readmePath, [System.Text.Encoding]::UTF8)
    if ($readmeText -notmatch '19_drone_p99_final') {
        $appendBlock = @"

---

### 第5章：P99上位1% 客観チェックリスト検証 & 最終確定版（2026年12月）
上位1%（P99：Site A 44セル、Site B 22セル、計66セル）に対し、以下の5つの客観基準で目視検証を実施して異常値（Pattern A）を除外し、健全な開けた森林（Pattern B）を保持した確定版を作成した。
1. **点群連続**: 周辺120m地図で点群の外縁・欠損境界に接していない
2. **森林被覆**: 建物・道路・伐採地・裸地ではなく森林である（人工構造物が混入していないか）
3. **DEM妥当**: 断面X-Zで地表が連続し、急崖・不自然な段差がない
4. **林内構造**: 樹冠下に幹・枝・下層・地表の点群が十分にある（上空の数点だけでスカスカでない）
5. **林分連続**: 林縁や道路などと接続せず周囲と連続した林分の一部である

| 確定版マップ（クリーン版） | 確定版マップ（注釈付き） |
|---|---|
| ![P99確定版クリーン](results/19_drone_p99_final/SiteA_vs_SiteB_final_side_by_side_clean.png) | ![P99確定版注釈付き](results/19_drone_p99_final/SiteA_vs_SiteB_final_side_by_side_annotated.png) |
"@
        [System.IO.File]::WriteAllText($readmePath, $readmeText + $appendBlock, (New-Object System.Text.UTF8Encoding($false)))
    }

    $txtLog.AppendText("Synced P99 final & Edge-Buffer files into github/ folder.`r`n")
    Reload-ImageList
})

$btnPush.Add_Click({
    $txtLog.AppendText("Running git add / commit / push...`r`n")
    Push-Location $repoDir
    try {
        $out1 = git add -A 2>&1 | Out-String
        $out2 = git commit -m "Update P99 final results and clean README images" 2>&1 | Out-String
        $out3 = git push origin main 2>&1 | Out-String
        $txtLog.AppendText($out1 + $out2 + $out3 + "`r`n[PUSH COMPLETE]`r`n")
    } catch {
        $txtLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
    } finally {
        Pop-Location
    }
})

Reload-ImageList
[void]$form.ShowDialog()
