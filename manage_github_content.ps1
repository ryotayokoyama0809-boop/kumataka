Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$repoDir = $PSScriptRoot
$readmePath = Join-Path $repoDir "README.md"
$convPath   = Join-Path $repoDir "docs\01_CONVERSATION_FLOW_AND_SUMMARY.md"
$specPath   = Join-Path $repoDir "docs\02_FINAL_DECISIONS_AND_METHODS.md"

$form = New-Object System.Windows.Forms.Form
$form.Text = "GitHub 掲載画像・文章 かんたん管理UI"
$form.Size = New-Object System.Drawing.Size(960, 680)
$form.StartPosition = "CenterScreen"
$form.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5)

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = [System.Windows.Forms.DockStyle]::Fill
$form.Controls.Add($tabs)

# ==========================================================
# Tab 1: 画像のプレビュー & ワンクリック削除
# ==========================================================
$tabImg = New-Object System.Windows.Forms.TabPage
$tabImg.Text = "掲載画像の確認・削除 (README.md)"
$tabs.TabPages.Add($tabImg)

$lstImg = New-Object System.Windows.Forms.ListBox
$lstImg.Location = New-Object System.Drawing.Point(15, 15)
$lstImg.Size = New-Object System.Drawing.Size(420, 480)
$tabImg.Controls.Add($lstImg)

$picBox = New-Object System.Windows.Forms.PictureBox
$picBox.Location = New-Object System.Drawing.Point(450, 15)
$picBox.Size = New-Object System.Drawing.Size(475, 430)
$picBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$picBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabImg.Controls.Add($picBox)

$lblImgPath = New-Object System.Windows.Forms.Label
$lblImgPath.Location = New-Object System.Drawing.Point(450, 452)
$lblImgPath.Size = New-Object System.Drawing.Size(475, 40)
$lblImgPath.Text = "左のリストから画像を選択してください"
$tabImg.Controls.Add($lblImgPath)

$btnDelImgRef = New-Object System.Windows.Forms.Button
$btnDelImgRef.Text = "選択した画像を README から削除"
$btnDelImgRef.Location = New-Object System.Drawing.Point(15, 510)
$btnDelImgRef.Size = New-Object System.Drawing.Size(260, 38)
$btnDelImgRef.BackColor = [System.Drawing.Color]::FromArgb(255, 235, 235)
$tabImg.Controls.Add($btnDelImgRef)

$chkDelFile = New-Object System.Windows.Forms.CheckBox
$chkDelFile.Text = "画像ファイル本体 (.png) もリポジトリから削除する"
$chkDelFile.Location = New-Object System.Drawing.Point(290, 518)
$chkDelFile.Size = New-Object System.Drawing.Size(380, 24)
$tabImg.Controls.Add($chkDelFile)

$script:imgEntries = @()
function Load-ReadmeImages {
    $lstImg.Items.Clear()
    $script:imgEntries = @()
    if (!(Test-Path $readmePath)) { return }
    $lines = Get-Content $readmePath -Encoding UTF8
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $matches = [regex]::Matches($lines[$i], '!\[([^\]]*)\]\(([^)]+)\)')
        foreach ($m in $matches) {
            $entry = [PSCustomObject]@{
                Alt = $m.Groups[1].Value
                RelPath = $m.Groups[2].Value
                FullMatch = $m.Value
                LineIdx = $i
            }
            $script:imgEntries += $entry
            $lstImg.Items.Add(("{0}  ({1})" -f $entry.Alt, $entry.RelPath)) | Out-Null
        }
    }
}
Load-ReadmeImages

$lstImg.Add_SelectedIndexChanged({
    $idx = $lstImg.SelectedIndex
    if ($idx -lt 0 -or $idx -ge $script:imgEntries.Count) { return }
    $e = $script:imgEntries[$idx]
    $full = Join-Path $repoDir ($e.RelPath -replace '/', '\')
    $lblImgPath.Text = "パス: " + $e.RelPath
    if (Test-Path $full) {
        if ($picBox.Image) { $picBox.Image.Dispose(); $picBox.Image = $null }
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $ms = New-Object System.IO.MemoryStream(,$bytes)
        $picBox.Image = [System.Drawing.Image]::FromStream($ms)
    } else {
        $picBox.Image = $null
        $lblImgPath.Text = "ファイル未存在: " + $e.RelPath
    }
})

$btnDelImgRef.Add_Click({
    $idx = $lstImg.SelectedIndex
    if ($idx -lt 0) { return }
    $e = $script:imgEntries[$idx]
    $ans = [System.Windows.Forms.MessageBox]::Show("「$($e.Alt)」を README.md から削除しますか？", "確認", [System.Windows.Forms.MessageBoxButtons]::YesNo)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    $raw = Get-Content $readmePath -Raw -Encoding UTF8
    $esc = [regex]::Escape($e.FullMatch)
    $raw = $raw -replace $esc, "*(削除済み)*"
    [System.IO.File]::WriteAllText($readmePath, $raw, [System.Text.Encoding]::UTF8)

    if ($chkDelFile.Checked) {
        $full = Join-Path $repoDir ($e.RelPath -replace '/', '\')
        if (Test-Path $full) {
            if ($picBox.Image) { $picBox.Image.Dispose(); $picBox.Image = $null }
            Remove-Item $full -Force
        }
    }
    Load-ReadmeImages
    $txtEditor.Text = Get-Content $cmbDoc.SelectedItem.Path -Raw -Encoding UTF8
    [System.Windows.Forms.MessageBox]::Show("削除しました！下の「GitHub に今すぐ反映」ボタンを押すと公開ページに反映されます。")
})

# ==========================================================
# Tab 2: 文章の編集・削除 (README / 記録ドキュメント)
# ==========================================================
$tabTxt = New-Object System.Windows.Forms.TabPage
$tabTxt.Text = "文章の編集・削除"
$tabs.TabPages.Add($tabTxt)

$cmbDoc = New-Object System.Windows.Forms.ComboBox
$cmbDoc.Location = New-Object System.Drawing.Point(15, 15)
$cmbDoc.Size = New-Object System.Drawing.Size(420, 28)
$cmbDoc.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$cmbDoc.DisplayMember = "Name"
$cmbDoc.Items.Add([PSCustomObject]@{ Name = "README.md (トップページ)"; Path = $readmePath }) | Out-Null
$cmbDoc.Items.Add([PSCustomObject]@{ Name = "docs/01_CONVERSATION_FLOW_AND_SUMMARY.md (会話記録)"; Path = $convPath }) | Out-Null
$cmbDoc.Items.Add([PSCustomObject]@{ Name = "docs/02_FINAL_DECISIONS_AND_METHODS.md (確定仕様)"; Path = $specPath }) | Out-Null
$cmbDoc.SelectedIndex = 0
$tabTxt.Controls.Add($cmbDoc)

$btnSaveDoc = New-Object System.Windows.Forms.Button
$btnSaveDoc.Text = "文章の変更を保存"
$btnSaveDoc.Location = New-Object System.Drawing.Point(450, 12)
$btnSaveDoc.Size = New-Object System.Drawing.Size(180, 32)
$btnSaveDoc.BackColor = [System.Drawing.Color]::FromArgb(225, 245, 225)
$tabTxt.Controls.Add($btnSaveDoc)

$txtEditor = New-Object System.Windows.Forms.TextBox
$txtEditor.Multiline = $true
$txtEditor.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
$txtEditor.Location = New-Object System.Drawing.Point(15, 52)
$txtEditor.Size = New-Object System.Drawing.Size(910, 495)
$txtEditor.Font = New-Object System.Drawing.Font("Consolas", 10)
if (Test-Path $readmePath) { $txtEditor.Text = Get-Content $readmePath -Raw -Encoding UTF8 }
$tabTxt.Controls.Add($txtEditor)

$cmbDoc.Add_SelectedIndexChanged({
    $p = $cmbDoc.SelectedItem.Path
    if (Test-Path $p) { $txtEditor.Text = Get-Content $p -Raw -Encoding UTF8 }
    else { $txtEditor.Text = "" }
})

$btnSaveDoc.Add_Click({
    $p = $cmbDoc.SelectedItem.Path
    [System.IO.File]::WriteAllText($p, $txtEditor.Text, [System.Text.Encoding]::UTF8)
    Load-ReadmeImages
    [System.Windows.Forms.MessageBox]::Show("保存しました！下の「GitHub に今すぐ反映」ボタンを押すと GitHub に更新されます。")
})

# ==========================================================
# 下部共通パネル: GitHub Push ボタン
# ==========================================================
$pnlBottom = New-Object System.Windows.Forms.Panel
$pnlBottom.Dock = [System.Windows.Forms.DockStyle]::Bottom
$pnlBottom.Height = 56
$form.Controls.Add($pnlBottom)

$btnPush = New-Object System.Windows.Forms.Button
$btnPush.Text = "GitHub に今すぐ反映 (Commit & Push)"
$btnPush.Location = New-Object System.Drawing.Point(15, 9)
$btnPush.Size = New-Object System.Drawing.Size(340, 38)
$btnPush.BackColor = [System.Drawing.Color]::FromArgb(220, 238, 255)
$btnPush.Font = New-Object System.Drawing.Font("Meiryo UI", 10, [System.Drawing.FontStyle]::Bold)
$pnlBottom.Controls.Add($btnPush)

$btnPush.Add_Click({
    $btnPush.Enabled = $false
    $btnPush.Text = "Push 実行中..."
    $form.Refresh()
    try {
        Set-Location -Path $repoDir
        git add .
        git commit -m "Update GitHub content via management UI"
        $out = git push -u origin main --force 2>&1 | Out-String
        [System.Windows.Forms.MessageBox]::Show("GitHub への反映が完了しました！`n`n$out", "完了")
    } catch {
        [System.Windows.Forms.MessageBox]::Show("エラー: $_", "エラー")
    }
    $btnPush.Text = "GitHub に今すぐ反映 (Commit & Push)"
    $btnPush.Enabled = $true
})

[void]$form.ShowDialog()
