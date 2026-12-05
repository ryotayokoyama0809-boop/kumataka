$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "species_classify_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " 広域ドローン (HiOmi / HiOmi1) 針葉樹 vs 広葉樹 樹種判別" -ForegroundColor Cyan
Write-Host " (RGB色情報 + CHM樹形尖り度 + レーザー透過率 統合分類)" -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class WideSpeciesClassifier
{
    public struct CellStat {
        public double SumR, SumG, SumB, SumZ, MinZ, MaxZ;
        public long Cnt, GroundCnt;
    }

    public static string ProcessSite(string siteName, string[] lasFiles, string outDir, StreamWriter sumSw)
    {
        if (lasFiles == null || lasFiles.Length == 0) return "  [Skip] No LAS for " + siteName;

        double gMinX = double.MaxValue, gMaxX = double.MinValue, gMinY = double.MaxValue, gMaxY = double.MinValue;
        foreach (var path in lasFiles)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(179, SeekOrigin.Begin);
                double maxX = br.ReadDouble(), minX = br.ReadDouble();
                double maxY = br.ReadDouble(), minY = br.ReadDouble();
                if (minX < gMinX) gMinX = minX; if (maxX > gMaxX) gMaxX = maxX;
                if (minY < gMinY) gMinY = minY; if (maxY > gMaxY) gMaxY = maxY;
            }
        }

        // 1.0m サブセルで色・樹冠凹凸・下層透過を集計し、10mセルに統合
        double subSize = 1.0;
        int sxN = (int)Math.Ceiling((gMaxX - gMinX) / subSize) + 2;
        int syN = (int)Math.Ceiling((gMaxY - gMinY) / subSize) + 2;

        float[,] minZ = new float[sxN, syN];
        float[,] maxZ = new float[sxN, syN];
        double[,] sumTopR = new double[sxN, syN];
        double[,] sumTopG = new double[sxN, syN];
        double[,] sumTopB = new double[sxN, syN];
        int[,] topCnt = new int[sxN, syN];
        int[,] allCnt = new int[sxN, syN];
        int[,] lowCnt = new int[sxN, syN];

        for (int x = 0; x < sxN; x++) for (int y = 0; y < syN; y++) { minZ[x, y] = float.MaxValue; maxZ[x, y] = float.MinValue; }

        // Pass 1: 1mセルごとの minZ/maxZ
        foreach (var path in lasFiles)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 262144))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(24, SeekOrigin.Begin); byte vm = br.ReadByte(), vn = br.ReadByte();
                fs.Seek(96, SeekOrigin.Begin); uint off = br.ReadUInt32();
                fs.Seek(104, SeekOrigin.Begin); br.ReadByte(); ushort rlen = br.ReadUInt16();
                ulong npts = br.ReadUInt32();
                fs.Seek(131, SeekOrigin.Begin);
                double xs = br.ReadDouble(), ys = br.ReadDouble(), zs = br.ReadDouble();
                double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
                if (vm == 1 && vn >= 4 && npts == 0) { fs.Seek(247, SeekOrigin.Begin); npts = br.ReadUInt64(); }
                long act = (fs.Length - off) / rlen;
                if ((ulong)act < npts || npts == 0) npts = (ulong)act;

                byte[] chunk = new byte[rlen * 8192];
                fs.Seek(off, SeekOrigin.Begin);
                ulong rem = npts;
                while (rem > 0)
                {
                    int tr = (int)Math.Min(8192UL, rem);
                    int rd = fs.Read(chunk, 0, tr * rlen);
                    int pc = rd / rlen;
                    if (pc == 0) break;
                    for (int i = 0; i < pc; i++)
                    {
                        int o = i * rlen;
                        double px = BitConverter.ToInt32(chunk, o) * xs + xo;
                        double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                        float pz  = (float)(BitConverter.ToInt32(chunk, o + 8) * zs + zo);
                        int ix = (int)Math.Floor((px - gMinX) / subSize);
                        int iy = (int)Math.Floor((py - gMinY) / subSize);
                        if (ix >= 0 && ix < sxN && iy >= 0 && iy < syN)
                        {
                            if (pz < minZ[ix, iy]) minZ[ix, iy] = pz;
                            if (pz > maxZ[ix, iy]) maxZ[ix, iy] = pz;
                            allCnt[ix, iy]++;
                        }
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        // Pass 2: 樹冠上部 (maxZ - 3.0m以上) のRGB色 と 地表付近 (minZ + 2.0m以下) の透過率を集計
        foreach (var path in lasFiles)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 262144))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(24, SeekOrigin.Begin); byte vm = br.ReadByte(), vn = br.ReadByte();
                fs.Seek(96, SeekOrigin.Begin); uint off = br.ReadUInt32();
                fs.Seek(104, SeekOrigin.Begin); byte fmt = br.ReadByte(); ushort rlen = br.ReadUInt16();
                ulong npts = br.ReadUInt32();
                fs.Seek(131, SeekOrigin.Begin);
                double xs = br.ReadDouble(), ys = br.ReadDouble(), zs = br.ReadDouble();
                double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
                if (vm == 1 && vn >= 4 && npts == 0) { fs.Seek(247, SeekOrigin.Begin); npts = br.ReadUInt64(); }
                long act = (fs.Length - off) / rlen;
                if ((ulong)act < npts || npts == 0) npts = (ulong)act;

                int rgbOff = (fmt == 2) ? 20 : (fmt == 3) ? 28 : (fmt == 7) ? 30 : (fmt == 8) ? 36 : -1;
                byte[] chunk = new byte[rlen * 8192];
                fs.Seek(off, SeekOrigin.Begin);
                ulong rem = npts;
                while (rem > 0)
                {
                    int tr = (int)Math.Min(8192UL, rem);
                    int rd = fs.Read(chunk, 0, tr * rlen);
                    int pc = rd / rlen;
                    if (pc == 0) break;
                    for (int i = 0; i < pc; i++)
                    {
                        int o = i * rlen;
                        double px = BitConverter.ToInt32(chunk, o) * xs + xo;
                        double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                        float pz  = (float)(BitConverter.ToInt32(chunk, o + 8) * zs + zo);
                        int ix = (int)Math.Floor((px - gMinX) / subSize);
                        int iy = (int)Math.Floor((py - gMinY) / subSize);
                        if (ix < 0 || ix >= sxN || iy < 0 || iy >= syN) continue;

                        if (pz <= minZ[ix, iy] + 2.0f) lowCnt[ix, iy]++;
                        if (rgbOff >= 0 && pz >= maxZ[ix, iy] - 3.0f && pz >= minZ[ix, iy] + 3.0f)
                        {
                            double r = BitConverter.ToUInt16(chunk, o + rgbOff) / 257.0;
                            double g = BitConverter.ToUInt16(chunk, o + rgbOff + 2) / 257.0;
                            double b = BitConverter.ToUInt16(chunk, o + rgbOff + 4) / 257.0;
                            sumTopR[ix, iy] += r; sumTopG[ix, iy] += g; sumTopB[ix, iy] += b;
                            topCnt[ix, iy]++;
                        }
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        // 10m x 10m グリッド単位で特徴量を計算し、針葉樹(Conifer) / 広葉樹(Broadleaf) / 混交・裸地 に分類
        int gxN = (sxN + 9) / 10;
        int gyN = (syN + 9) / 10;
        var cells = new List<double[]>(); // [gx, gy, exg, bright, chmStd, lowPct, meanH]
        var exgList = new List<double>();
        var stdList = new List<double>();

        for (int gx = 0; gx < gxN; gx++) for (int gy = 0; gy < gyN; gy++)
        {
            double sR = 0, sG = 0, sB = 0; long tCnt = 0, aCnt = 0, lCnt = 0;
            var hs = new List<double>();
            for (int dx = 0; dx < 10; dx++) for (int dy = 0; dy < 10; dy++)
            {
                int ix = gx * 10 + dx, iy = gy * 10 + dy;
                if (ix >= sxN || iy >= syN || allCnt[ix, iy] == 0) continue;
                hs.Add(maxZ[ix, iy] - minZ[ix, iy]);
                sR += sumTopR[ix, iy]; sG += sumTopG[ix, iy]; sB += sumTopB[ix, iy];
                tCnt += topCnt[ix, iy]; aCnt += allCnt[ix, iy]; lCnt += lowCnt[ix, iy];
            }
            if (hs.Count < 25 || tCnt < 50) continue;

            double meanH = 0; foreach (var h in hs) meanH += h; meanH /= hs.Count;
            if (meanH < 3.0) continue; // 非森林除外

            double varH = 0; foreach (var h in hs) varH += (h - meanH) * (h - meanH);
            double stdH = Math.Sqrt(varH / hs.Count);

            double mr = sR / tCnt, mg = sG / tCnt, mb = sB / tCnt;
            double bright = (mr + mg + mb) / 3.0;
            double exg = (2.0 * mg - mr - mb) / Math.Max(1.0, mr + mg + mb); // 正規化緑度 ExG
            double lowPct = aCnt > 0 ? lCnt * 100.0 / aCnt : 0;

            cells.Add(new[] { (double)gx, (double)gy, exg, bright, stdH, lowPct, meanH, mr, mg, mb });
            exgList.Add(exg); stdList.Add(stdH);
        }

        // サイト内の相対分布 (針葉樹: 緑度ExGが相対的に高く暗い/樹冠尖りstdH大 vs 広葉樹: ExG低めまたは明度高/丸い樹冠)
        exgList.Sort();
        double medExg = exgList.Count > 0 ? exgList[exgList.Count / 2] : 0;

        int nConifer = 0, nBroadleaf = 0, nMixed = 0;
        string outCsv = Path.Combine(outDir, siteName + "_species_10m.csv");
        using (var sw = new StreamWriter(outCsv, false, Encoding.UTF8))
        {
            sw.WriteLine("Grid10m_UTM_X,Grid10m_UTM_Y,MeanH_m,CanopyStdZ_m,Top_R,Top_G,Top_B,ExG_Greenness,Brightness,LowReturnPct,SpeciesClass");
            foreach (var c in cells)
            {
                double ux = gMinX + (c[0] * 10 + 5.0) * subSize;
                double uy = gMinY + (c[1] * 10 + 5.0) * subSize;
                double exg = c[2], bright = c[3], stdH = c[4], lowPct = c[5], meanH = c[6];

                // 判定スコア (針葉樹寄り=+1, 広葉樹寄り=-1)
                // 1) 緑度が高い(常緑針葉樹) かつ 暗め(スギ・ヒノキ) -> 針葉樹
                // 2) 緑度が低い(落葉・紅葉広葉樹) または 非常に明るい黄緑 -> 広葉樹
                double score = 0;
                if (exg >= medExg + 0.015) score += 1.0;
                else if (exg <= medExg - 0.015) score -= 1.0;
                if (bright < 110.0) score += 0.5; else if (bright > 145.0) score -= 0.5;
                if (lowPct < 15.0) score += 0.5; else if (lowPct > 28.0) score -= 0.5;

                string cls = (score >= 0.5) ? "Conifer" : (score <= -0.5) ? "Broadleaf" : "Mixed";
                if (cls == "Conifer") nConifer++; else if (cls == "Broadleaf") nBroadleaf++; else nMixed++;

                sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                    "{0:F2},{1:F2},{2:F2},{3:F2},{4:F1},{5:F1},{6:F1},{7:F4},{8:F1},{9:F1},{10}",
                    ux, uy, meanH, stdH, c[7], c[8], c[9], exg, bright, lowPct, cls));
            }
        }

        sumSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2},{3},{4},{5:F1},{6:F1},{7:F1}",
            siteName, cells.Count, nConifer, nBroadleaf, nMixed,
            nConifer * 100.0 / Math.Max(1, cells.Count),
            nBroadleaf * 100.0 / Math.Max(1, cells.Count),
            nMixed * 100.0 / Math.Max(1, cells.Count)));

        return string.Format("  [{0}] 森林セル={1} | 針葉樹={2} ({3:F1}%) | 広葉樹={4} ({5:F1}%) | 混交={6} ({7:F1}%)",
            siteName, cells.Count, nConifer, nConifer*100.0/Math.Max(1,cells.Count),
            nBroadleaf, nBroadleaf*100.0/Math.Max(1,cells.Count), nMixed, nMixed*100.0/Math.Max(1,cells.Count));
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$sumCsv = Join-Path $PSScriptRoot "species_summary.csv"
$sumSw  = New-Object System.IO.StreamWriter($sumCsv, $false, [System.Text.Encoding]::UTF8)
$sumSw.WriteLine("Site,Total_Forest_Cells,Conifer_Cells,Broadleaf_Cells,Mixed_Cells,Conifer_Pct,Broadleaf_Pct,Mixed_Pct")

$sites = @(
    @{ Name = "HiOmi_SiteA";  Dir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4" },
    @{ Name = "HiOmi1_SiteB"; Dir = Join-Path $rootDir "HiOmi1\lidars\terra_las_1_4" }
)
foreach ($s in $sites) {
    if (Test-Path $s.Dir) {
        $tiles = @(Get-ChildItem -Path $s.Dir -Filter "*.las" | Select-Object -ExpandProperty FullName)
        $msg = [WideSpeciesClassifier]::ProcessSite($s.Name, $tiles, $PSScriptRoot, $sumSw)
        Write-Host $msg -ForegroundColor Green
        [System.GC]::Collect()
    }
}
$sumSw.Close()

# マップPNG描画
Add-Type -AssemblyName System.Drawing
foreach ($sName in @("HiOmi_SiteA", "HiOmi1_SiteB")) {
    $csv = Join-Path $PSScriptRoot "${sName}_species_10m.csv"
    if (!(Test-Path $csv)) { continue }
    $rows = Import-Csv $csv
    if ($rows.Count -eq 0) { continue }
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum; $maxX = ($xs | Measure-Object -Maximum).Maximum
    $minY = ($ys | Measure-Object -Minimum).Minimum; $maxY = ($ys | Measure-Object -Maximum).Maximum
    $spanX = [Math]::Max(20.0, $maxX - $minX + 20.0); $spanY = [Math]::Max(20.0, $maxY - $minY + 20.0)
    $padL = 80; $padR = 170; $padT = 65; $padB = 60; $mapW = 800
    $mapH = [int]([Math]::Max(400, [Math]::Min(1000, $mapW * ($spanY / $spanX))))
    $scale = [Math]::Min($mapW / $spanX, $mapH / $spanY); $cellPx = [Math]::Max(3.0, 10.0 * $scale)

    $bmp = New-Object System.Drawing.Bitmap(($padL + $mapW + $padR), ($padT + $mapH + $padB))
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear([System.Drawing.Color]::White)
    $fontT = New-Object System.Drawing.Font("Yu Gothic UI", 14, [System.Drawing.FontStyle]::Bold)
    $fontL = New-Object System.Drawing.Font("Yu Gothic UI", 10)
    $g.DrawString("${sName} 10mメッシュ 樹種判別マップ (RGB+透過率+樹形)", $fontT, [System.Drawing.Brushes]::Black, $padL, 20)
    $g.FillRectangle([System.Drawing.Brushes]::WhiteSmoke, $padL, $padT, $mapW, $mapH)

    $brCon = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(20, 105, 45))   # 濃緑: 針葉樹
    $brBrd = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 165, 35))  # 橙黄: 広葉樹
    $brMix = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(145, 205, 95))  # 黄緑: 混交

    foreach ($r in $rows) {
        $px = $padL + ([double]$r.Grid10m_UTM_X - $minX + 5.0) * $scale
        $py = $padT + $mapH - ([double]$r.Grid10m_UTM_Y - $minY + 15.0) * $scale
        $br = if ($r.SpeciesClass -eq "Conifer") { $brCon } elseif ($r.SpeciesClass -eq "Broadleaf") { $brBrd } else { $brMix }
        $g.FillRectangle($br, [float]$px, [float]$py, [float]$cellPx, [float]$cellPx)
    }
    $g.DrawRectangle([System.Drawing.Pens]::Black, $padL, $padT, $mapW, $mapH)

    # 凡例
    $lx = $padL + $mapW + 25; $ly = $padT + 30
    $g.FillRectangle($brCon, $lx, $ly, 20, 20); $g.DrawString("針葉樹 (スギ等)", $fontL, [System.Drawing.Brushes]::Black, $lx + 28, $ly + 2)
    $g.FillRectangle($brMix, $lx, $ly + 32, 20, 20); $g.DrawString("混交林", $fontL, [System.Drawing.Brushes]::Black, $lx + 28, $ly + 34)
    $g.FillRectangle($brBrd, $lx, $ly + 64, 20, 20); $g.DrawString("広葉樹 (落葉/明緑)", $fontL, [System.Drawing.Brushes]::Black, $lx + 28, $ly + 66)

    $outPng = Join-Path $PSScriptRoot "${sName}_species_map.png"
    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose(); $brCon.Dispose(); $brBrd.Dispose(); $brMix.Dispose()
    Write-Host "Saved map: $outPng" -ForegroundColor Cyan
}

Stop-Transcript
