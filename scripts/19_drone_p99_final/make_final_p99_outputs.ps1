# ==============================================================================
# Final P99 Cleaned Dataset, Annotated & Clean Maps, & Distribution Plot
# Based on 66-Cell P99 Objective Checklist (55 Pattern A excluded, 11 Pattern B retained)
# ==============================================================================
$ErrorActionPreference = "Stop"

$outDir       = $PSScriptRoot
$workspaceDir = Split-Path $outDir -Parent
$dataBaseDir  = $workspaceDir
if (-not (Test-Path (Join-Path $dataBaseDir "drone_void_4x4x2_full"))) {
    if (Test-Path "D:\shigatyousa\antigravity\drone_void_4x4x2_full") {
        $dataBaseDir = "D:\shigatyousa\antigravity"
    }
}

$fullDir      = Join-Path $dataBaseDir "drone_void_4x4x2_full"
$inspectorDir = Join-Path $workspaceDir "drone_void_66_p99_inspector"
$classCsv     = Join-Path $inspectorDir "66_p99_classification.csv"

$siteACsvIn   = Join-Path $fullDir "HiOmi_SiteA_10m_grid_map.csv"
$siteBCsvIn   = Join-Path $fullDir "HiOmi1_SiteB_10m_grid_map.csv"

$siteACsvOut  = Join-Path $outDir "HiOmi_SiteA_10m_grid_cleaned.csv"
$siteBCsvOut  = Join-Path $outDir "HiOmi1_SiteB_10m_grid_cleaned.csv"
$reportTxt    = Join-Path $outDir "final_p99_cleaning_report.txt"

Add-Type -AssemblyName System.Drawing

# ------------------------------------------------------------------------------
# 1. Load 66-Cell P99 Classification
# ------------------------------------------------------------------------------
Write-Host "[1/4] Loading 66-cell P99 classification results..." -ForegroundColor Cyan
$classRows = Import-Csv $classCsv | Sort-Object { [int]$_.Rank }

$exclA = New-Object 'System.Collections.Generic.HashSet[string]'
$exclB = New-Object 'System.Collections.Generic.HashSet[string]'
$keepA = New-Object 'System.Collections.Generic.HashSet[string]'
$keepB = New-Object 'System.Collections.Generic.HashSet[string]'

foreach ($r in $classRows) {
    $key = ("{0:F1},{1:F1}" -f [double]$r.UTM_X, [double]$r.UTM_Y)
    if ($r.Pattern -eq "Pattern_A") {
        if ($r.Site -eq "SiteA_HiOmi") { [void]$exclA.Add($key) } else { [void]$exclB.Add($key) }
    } else {
        if ($r.Site -eq "SiteA_HiOmi") { [void]$keepA.Add($key) } else { [void]$keepB.Add($key) }
    }
}

Write-Host ("  -> Pattern A (Exclude): {0} (Site A: {1}, Site B: {2})" -f ($exclA.Count + $exclB.Count), $exclA.Count, $exclB.Count) -ForegroundColor Yellow
Write-Host ("  -> Pattern B (Retain):  {0} (Site A: {1}, Site B: {2})" -f ($keepA.Count + $keepB.Count), $keepA.Count, $keepB.Count) -ForegroundColor Green

# ------------------------------------------------------------------------------
# 2. Filter CSVs & Compute Exact Statistics
# ------------------------------------------------------------------------------
Write-Host "[2/4] Filtering CSVs and computing before/after statistics..." -ForegroundColor Cyan

function Filter-SiteData {
    param(
        [string]$CsvIn,
        [string]$CsvOut,
        [System.Collections.Generic.HashSet[string]]$ExclSet,
        [System.Collections.Generic.HashSet[string]]$KeepSet
    )
    $all = Import-Csv $CsvIn
    $kept = New-Object 'System.Collections.Generic.List[object]'
    foreach ($row in $all) {
        $key = ("{0:F1},{1:F1}" -f [double]$row.Grid10m_Center_UTM_X, [double]$row.Grid10m_Center_UTM_Y)
        if (-not $ExclSet.Contains($key)) {
            $kept.Add($row)
        }
    }
    $kept | Export-Csv -Path $CsvOut -NoTypeInformation -Encoding UTF8
    return [PSCustomObject]@{ All = $all; Kept = $kept }
}

function Get-Stats {
    param([object[]]$Rows, [string]$ColName)
    $vals = @($Rows | ForEach-Object { [double]$_.$ColName } | Sort-Object)
    $n = $vals.Count
    $sum = 0.0
    foreach ($v in $vals) { $sum += $v }
    $mean = $sum / $n
    $ss = 0.0
    foreach ($v in $vals) { $ss += ($v - $mean) * ($v - $mean) }
    $sd = [Math]::Sqrt($ss / ($n - 1))

    function Quantile([double[]]$arr, [double]$q) {
        $pos = ($arr.Count - 1) * $q
        $lo = [int][Math]::Floor($pos)
        $hi = [int][Math]::Ceiling($pos)
        if ($lo -eq $hi) { return $arr[$lo] }
        return $arr[$lo] + ($arr[$hi] - $arr[$lo]) * ($pos - $lo)
    }

    return [PSCustomObject]@{
        N    = $n
        Mean = $mean
        SD   = $sd
        Min  = $vals[0]
        Q1   = (Quantile $vals 0.25)
        Med  = (Quantile $vals 0.50)
        Q3   = (Quantile $vals 0.75)
        P90  = (Quantile $vals 0.90)
        P95  = (Quantile $vals 0.95)
        Max  = $vals[$n - 1]
        Vals = $vals
    }
}

$resA = Filter-SiteData -CsvIn $siteACsvIn -CsvOut $siteACsvOut -ExclSet $exclA -KeepSet $keepA
$resB = Filter-SiteData -CsvIn $siteBCsvIn -CsvOut $siteBCsvOut -ExclSet $exclB -KeepSet $keepB

$stA_raw   = Get-Stats -Rows $resA.All  -ColName "Passable_Void_Vol_m3"
$stA_clean = Get-Stats -Rows $resA.Kept -ColName "Passable_Void_Vol_m3"
$stB_raw   = Get-Stats -Rows $resB.All  -ColName "Passable_Void_Vol_m3"
$stB_clean = Get-Stats -Rows $resB.Kept -ColName "Passable_Void_Vol_m3"

$stA_pct   = Get-Stats -Rows $resA.Kept -ColName "Passable_Void_Pct"
$stB_pct   = Get-Stats -Rows $resB.Kept -ColName "Passable_Void_Pct"
$stA_h     = Get-Stats -Rows $resA.Kept -ColName "Mean_CanopyH_m"
$stB_h     = Get-Stats -Rows $resB.Kept -ColName "Mean_CanopyH_m"

$sbRep = New-Object System.Text.StringBuilder
[void]$sbRep.AppendLine("================================================================================")
[void]$sbRep.AppendLine("  FINAL P99 CLEANED DATASET REPORT (55 Pattern A Excluded, 11 Pattern B Kept)")
[void]$sbRep.AppendLine("================================================================================")
[void]$sbRep.AppendLine("")
[void]$sbRep.AppendLine("[Site A: HiOmi] Passable_Void_Vol_m3")
[void]$sbRep.AppendLine(("  Raw     (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stA_raw.N, $stA_raw.Mean, $stA_raw.SD, $stA_raw.Med, $stA_raw.Q1, $stA_raw.Q3, $stA_raw.P90, $stA_raw.P95, $stA_raw.Max))
[void]$sbRep.AppendLine(("  Cleaned (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stA_clean.N, $stA_clean.Mean, $stA_clean.SD, $stA_clean.Med, $stA_clean.Q1, $stA_clean.Q3, $stA_clean.P90, $stA_clean.P95, $stA_clean.Max))
[void]$sbRep.AppendLine(("  Cleaned Passable_Void_Pct : Mean={0,5:F2}% (SD={1,5:F2}%) | Med={2,5:F2}%" -f $stA_pct.Mean, $stA_pct.SD, $stA_pct.Med))
[void]$sbRep.AppendLine(("  Cleaned Mean_CanopyH_m    : Mean={0,5:F2} m (SD={1,5:F2} m) | Med={2,5:F2} m" -f $stA_h.Mean, $stA_h.SD, $stA_h.Med))
[void]$sbRep.AppendLine("")
[void]$sbRep.AppendLine("[Site B: HiOmi1] Passable_Void_Vol_m3")
[void]$sbRep.AppendLine(("  Raw     (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stB_raw.N, $stB_raw.Mean, $stB_raw.SD, $stB_raw.Med, $stB_raw.Q1, $stB_raw.Q3, $stB_raw.P90, $stB_raw.P95, $stB_raw.Max))
[void]$sbRep.AppendLine(("  Cleaned (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stB_clean.N, $stB_clean.Mean, $stB_clean.SD, $stB_clean.Med, $stB_clean.Q1, $stB_clean.Q3, $stB_clean.P90, $stB_clean.P95, $stB_clean.Max))
[void]$sbRep.AppendLine(("  Cleaned Passable_Void_Pct : Mean={0,5:F2}% (SD={1,5:F2}%) | Med={2,5:F2}%" -f $stB_pct.Mean, $stB_pct.SD, $stB_pct.Med))
[void]$sbRep.AppendLine(("  Cleaned Mean_CanopyH_m    : Mean={0,5:F2} m (SD={1,5:F2} m) | Med={2,5:F2} m" -f $stB_h.Mean, $stB_h.SD, $stB_h.Med))
[void]$sbRep.AppendLine("")
[void]$sbRep.AppendLine("[Retained Pattern B Cells (11 Cells Passing All 6 Objective Criteria)]")
foreach ($r in ($classRows | Where-Object { $_.Pattern -eq "Pattern_B" })) {
    [void]$sbRep.AppendLine(("  Rank {0,2} | {1,-12} | {2,7} m3 ({3,5}%) | Edge={4,5}m | Mean_H={5,5}m | X={6}, Y={7}" -f $r.Rank, $r.Site, $r.Void_Vol_m3, $r.Void_Pct, $r.Edge_Dist_m, $r.Mean_H_m, $r.UTM_X, $r.UTM_Y))
}
$sbRep.ToString() | Out-File -FilePath $reportTxt -Encoding UTF8

# ------------------------------------------------------------------------------
# 3. C# Map (Annotated & Clean Modes) & Distribution Renderer
# ------------------------------------------------------------------------------
$csharpPlot = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public class GridCellP99 {
    public double X;
    public double Y;
    public double Vol;
    public bool IsExcludedA;
    public bool IsPatternB;
}

public static class FinalP99PlotHelper {
    private static Color GetHeatColor(double val, double maxCap) {
        double t = Math.Max(0.0, Math.Min(1.0, val / maxCap));
        double[] stops = { 0.0, 0.20, 0.40, 0.65, 0.85, 1.0 };
        Color[] cols = {
            Color.FromArgb(24, 34, 88),
            Color.FromArgb(20, 125, 145),
            Color.FromArgb(62, 185, 92),
            Color.FromArgb(245, 220, 48),
            Color.FromArgb(242, 110, 34),
            Color.FromArgb(195, 20, 90)
        };
        for (int i = 0; i < stops.Length - 1; i++) {
            if (t <= stops[i + 1]) {
                double u = (t - stops[i]) / (stops[i + 1] - stops[i]);
                int r = (int)(cols[i].R + (cols[i + 1].R - cols[i].R) * u);
                int g = (int)(cols[i].G + (cols[i + 1].G - cols[i].G) * u);
                int b = (int)(cols[i].B + (cols[i + 1].B - cols[i].B) * u);
                return Color.FromArgb(r, g, b);
            }
        }
        return cols[cols.Length - 1];
    }

    public static void RenderSingleMap(List<GridCellP99> cells, string title, string subtitle, string outPath, double capVol, bool showMarkers) {
        int W = 1000, H = 960;
        using (Bitmap b = BuildMapBitmap(cells, title, subtitle, capVol, W, H, showMarkers)) {
            b.Save(outPath, ImageFormat.Png);
        }
    }

    public static void RenderSideBySideMap(List<GridCellP99> cellsA, string titleA, string subA,
                                            List<GridCellP99> cellsB, string titleB, string subB,
                                            string outPath, double capVol, bool showMarkers) {
        int subW = 900, subH = 920;
        int totalW = 1880, totalH = 1020;
        using (Bitmap bmp = new Bitmap(totalW, totalH))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);

            string hdr = showMarkers
                ? "Final P99 Cleaned Passable Void Volume - Annotated (Colorbar Capped at >= 2,000 m3)"
                : "Final P99 Cleaned Passable Void Volume (10m Grid, Colorbar Capped at >= 2,000 m3)";

            using (Font mainFont = new Font("Segoe UI", 16f, FontStyle.Bold))
            using (SolidBrush br = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString(hdr, mainFont, br, 30, 14);
            }

            using (Bitmap bA = BuildMapBitmap(cellsA, titleA, subA, capVol, subW, subH, showMarkers))
            using (Bitmap bB = BuildMapBitmap(cellsB, titleB, subB, capVol, subW, subH, showMarkers)) {
                g.DrawImage(bA, 20, 55);
                g.DrawImage(bB, 940, 55);
            }
            bmp.Save(outPath, ImageFormat.Png);
        }
    }

    private static Bitmap BuildMapBitmap(List<GridCellP99> cells, string title, string subtitle, double capVol, int W, int H, bool showMarkers) {
        Bitmap bmp = new Bitmap(W, H);
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);

            double minX = double.MaxValue, maxX = double.MinValue;
            double minY = double.MaxValue, maxY = double.MinValue;
            foreach (var c in cells) {
                if (c.X < minX) minX = c.X;
                if (c.X > maxX) maxX = c.X;
                if (c.Y < minY) minY = c.Y;
                if (c.Y > maxY) maxY = c.Y;
            }
            minX -= 15; maxX += 15; minY -= 15; maxY += 15;

            int padL = 40, padT = 72, padR = 130, padB = 75;
            int plotW = W - padL - padR;
            int plotH = H - padT - padB;
            double spanX = maxX - minX, spanY = maxY - minY;
            double scale = Math.Min(plotW / spanX, plotH / spanY);
            double offX = padL + (plotW - spanX * scale) / 2.0;
            double offY = padT + (plotH - spanY * scale) / 2.0;

            using (Font tFont = new Font("Segoe UI", 14f, FontStyle.Bold))
            using (Font sFont = new Font("Segoe UI", 10f))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(25, 30, 40)))
            using (SolidBrush gry = new SolidBrush(Color.FromArgb(80, 90, 105))) {
                g.DrawString(title, tFont, blk, padL, 12);
                g.DrawString(subtitle, sFont, gry, padL, 38);
            }

            Rectangle plotRect = new Rectangle((int)offX, (int)offY, (int)(spanX * scale), (int)(spanY * scale));
            Color bgCol = showMarkers ? Color.FromArgb(244, 246, 250) : Color.White;
            using (SolidBrush bg = new SolidBrush(bgCol))
            using (Pen border = new Pen(Color.FromArgb(180, 190, 205), 1.5f)) {
                g.FillRectangle(bg, plotRect);
                g.DrawRectangle(border, plotRect);
            }

            float cellPx = (float)(10.0 * scale);
            float drawSz = Math.Max(1.5f, cellPx + 0.4f);

            // Draw valid cells
            foreach (var c in cells) {
                if (c.IsExcludedA) continue;
                float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                using (SolidBrush cb = new SolidBrush(GetHeatColor(c.Vol, capVol))) {
                    g.FillRectangle(cb, px, py, drawSz, drawSz);
                }
            }

            if (showMarkers) {
                // Excluded Pattern A cells as crisp gray X boxes
                using (SolidBrush exBrush = new SolidBrush(Color.FromArgb(220, 224, 232)))
                using (Pen boxPen = new Pen(Color.FromArgb(140, 148, 160), 1f))
                using (Pen xPen = new Pen(Color.FromArgb(70, 78, 90), 1.8f)) {
                    foreach (var c in cells) {
                        if (!c.IsExcludedA) continue;
                        float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                        float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                        g.FillRectangle(exBrush, px, py, drawSz, drawSz);
                        g.DrawRectangle(boxPen, px, py, cellPx, cellPx);
                        g.DrawLine(xPen, px + 1, py + 1, px + cellPx - 1, py + cellPx - 1);
                        g.DrawLine(xPen, px + cellPx - 1, py + 1, px + 1, py + cellPx - 1);
                    }
                }

                // Retained Pattern B cells outlined in cyan/blue
                using (Pen bPen = new Pen(Color.FromArgb(0, 180, 255), 2.2f)) {
                    foreach (var c in cells) {
                        if (!c.IsPatternB) continue;
                        float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                        float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                        g.DrawRectangle(bPen, px - 1, py - 1, cellPx + 2, cellPx + 2);
                    }
                }
            }

            // 100m Scale Bar
            float sbPx = (float)(100.0 * scale);
            float sbX = (float)offX + 14;
            float sbY = (float)(offY + spanY * scale) + 18;
            using (Pen sbPen = new Pen(Color.Black, 3f))
            using (Font sbFont = new Font("Segoe UI", 9.5f, FontStyle.Bold))
            using (SolidBrush blk = new SolidBrush(Color.Black)) {
                g.DrawLine(sbPen, sbX, sbY, sbX + sbPx, sbY);
                g.DrawString("100 m", sbFont, blk, sbX + sbPx / 2 - 20, sbY + 4);
            }

            if (showMarkers) {
                using (Font lFont = new Font("Segoe UI", 9f))
                using (SolidBrush blk = new SolidBrush(Color.FromArgb(40, 48, 60)))
                using (Pen xPen = new Pen(Color.FromArgb(110, 118, 130), 1.8f))
                using (Pen bPen = new Pen(Color.FromArgb(0, 180, 255), 2.2f)) {
                    float lx = (float)offX + 160;
                    g.DrawLine(xPen, lx, sbY - 4, lx + 10, sbY + 6);
                    g.DrawLine(xPen, lx + 10, sbY - 4, lx, sbY + 6);
                    g.DrawString("Excluded Pattern A (P99 Audit)", lFont, blk, lx + 16, sbY - 6);

                    float lx2 = lx + 230;
                    g.DrawRectangle(bPen, lx2, sbY - 5, 11, 11);
                    g.DrawString("Retained Pattern B (Valid Open Forest)", lFont, blk, lx2 + 17, sbY - 6);
                }
            }

            // Colorbar on right
            int cbX = W - padR + 22;
            int cbY = padT + 20;
            int cbW = 24;
            int cbH = plotH - 40;
            for (int iy = 0; iy < cbH; iy++) {
                double frac = 1.0 - (double)iy / (cbH - 1);
                using (Pen p = new Pen(GetHeatColor(frac * capVol, capVol))) {
                    g.DrawLine(p, cbX, cbY + iy, cbX + cbW, cbY + iy);
                }
            }
            using (Pen border = new Pen(Color.Black, 1f)) {
                g.DrawRectangle(border, cbX, cbY, cbW, cbH);
            }
            using (Font cbFont = new Font("Segoe UI", 9f, FontStyle.Bold))
            using (SolidBrush blk = new SolidBrush(Color.Black)) {
                double[] ticks = { 0, 500, 1000, 1500, 2000 };
                foreach (double tv in ticks) {
                    int ty = cbY + cbH - (int)(tv / capVol * cbH);
                    string lbl = (tv >= capVol) ? ">= 2,000 m3" : string.Format("{0:N0}", tv);
                    g.DrawString(lbl, cbFont, blk, cbX + cbW + 6, ty - 8);
                }
            }
        }
        return bmp;
    }

    public static void RenderDistribution(double[] valsA, double meanA, double medA, double q1A, double q3A, int exclCntA,
                                          double[] valsB, double meanB, double medB, double q1B, double q3B, int exclCntB,
                                          string outPath) {
        int W = 1280, H = 640;
        using (Bitmap bmp = new Bitmap(W, H))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);

            int padL = 80, padT = 85, padR = 45, padB = 135;
            int plotW = W - padL - padR;
            int plotH = H - padT - padB;

            double maxX = 2200.0;
            int binW = 100;
            int nBins = (int)(maxX / binW);
            double[] pctA = new double[nBins];
            double[] pctB = new double[nBins];
            foreach (double v in valsA) {
                int b = Math.Min(nBins - 1, (int)(v / binW));
                pctA[b] += 100.0 / valsA.Length;
            }
            foreach (double v in valsB) {
                int b = Math.Min(nBins - 1, (int)(v / binW));
                pctB[b] += 100.0 / valsB.Length;
            }
            double maxPct = 10.0;
            for (int i = 0; i < nBins; i++) {
                if (pctA[i] > maxPct) maxPct = pctA[i];
                if (pctB[i] > maxPct) maxPct = pctB[i];
            }
            maxPct = Math.Ceiling(maxPct / 2.0) * 2.0 + 2.0;

            using (Font tFont = new Font("Segoe UI", 15f, FontStyle.Bold))
            using (Font sFont = new Font("Segoe UI", 10.5f))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString("Final P99 Cleaned Distribution of Passable Sub-Canopy Void Volume (10m Grid)", tFont, blk, padL, 16);
                g.DrawString(string.Format("Site A (HiOmi, n={0:N0}, {1} Pattern A excluded) vs Site B (HiOmi1, n={2:N0}, {3} Pattern A excluded)", valsA.Length, exclCntA, valsB.Length, exclCntB), sFont, blk, padL, 46);
            }

            using (Pen gridPen = new Pen(Color.FromArgb(228, 232, 238), 1f))
            using (Font axFont = new Font("Segoe UI", 9.5f))
            using (SolidBrush gry = new SolidBrush(Color.FromArgb(70, 80, 95))) {
                for (double yv = 0; yv <= maxPct; yv += 2.0) {
                    int py = padT + plotH - (int)(yv / maxPct * plotH);
                    g.DrawLine(gridPen, padL, py, padL + plotW, py);
                    g.DrawString(string.Format("{0:F0}%", yv), axFont, gry, padL - 42, py - 8);
                }
                for (int xv = 0; xv <= (int)maxX; xv += 200) {
                    int px = padL + (int)(xv / maxX * plotW);
                    g.DrawLine(gridPen, px, padT, px, padT + plotH);
                    g.DrawString(string.Format("{0:N0}", xv), axFont, gry, px - 16, padT + plotH + 8);
                }
                g.DrawString("Passable Void Volume (m3 / 10m cell)", new Font("Segoe UI", 10.5f, FontStyle.Bold), gry, padL + plotW / 2 - 130, padT + plotH + 34);
            }

            float binPx = (float)plotW / nBins;
            float barW = binPx * 0.42f;
            using (SolidBrush brA = new SolidBrush(Color.FromArgb(200, 33, 113, 181)))
            using (SolidBrush brB = new SolidBrush(Color.FromArgb(200, 217, 95, 14))) {
                for (int i = 0; i < nBins; i++) {
                    float bx = padL + i * binPx;
                    float hA = (float)(pctA[i] / maxPct * plotH);
                    float hB = (float)(pctB[i] / maxPct * plotH);
                    g.FillRectangle(brA, bx + 2, padT + plotH - hA, barW, hA);
                    g.FillRectangle(brB, bx + 2 + barW + 1, padT + plotH - hB, barW, hB);
                }
            }

            using (Pen axPen = new Pen(Color.FromArgb(60, 70, 85), 1.5f)) {
                g.DrawRectangle(axPen, padL, padT, plotW, plotH);
            }

            int boxYA = padT + plotH + 68;
            int boxYB = padT + plotH + 96;
            DrawBox(g, padL, plotW, maxX, boxYA, q1A, medA, q3A, meanA, Color.FromArgb(33, 113, 181), "Site A");
            DrawBox(g, padL, plotW, maxX, boxYB, q1B, medB, q3B, meanB, Color.FromArgb(217, 95, 14), "Site B");

            int lgX = padL + plotW - 430, lgY = padT + 14;
            using (SolidBrush lgBg = new SolidBrush(Color.FromArgb(248, 250, 252)))
            using (Pen lgBd = new Pen(Color.FromArgb(190, 200, 212), 1f))
            using (Font lgFont = new Font("Segoe UI", 10f, FontStyle.Bold))
            using (SolidBrush brA = new SolidBrush(Color.FromArgb(33, 113, 181)))
            using (SolidBrush brB = new SolidBrush(Color.FromArgb(217, 95, 14)))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(30, 38, 50))) {
                g.FillRectangle(lgBg, lgX, lgY, 415, 76);
                g.DrawRectangle(lgBd, lgX, lgY, 415, 76);
                g.FillRectangle(brA, lgX + 14, lgY + 14, 18, 14);
                g.DrawString(string.Format("Site A (HiOmi): Mean {0:F1}, Med {1:F1} m3", meanA, medA), lgFont, blk, lgX + 40, lgY + 11);
                g.FillRectangle(brB, lgX + 14, lgY + 44, 18, 14);
                g.DrawString(string.Format("Site B (HiOmi1): Mean {0:F1}, Med {1:F1} m3", meanB, medB), lgFont, blk, lgX + 40, lgY + 41);
            }

            bmp.Save(outPath, ImageFormat.Png);
        }
    }

    private static void DrawBox(Graphics g, int padL, int plotW, double maxX, int yCenter, double q1, double med, double q3, double mean, Color col, string label) {
        int x1 = padL + (int)(q1 / maxX * plotW);
        int xm = padL + (int)(med / maxX * plotW);
        int x3 = padL + (int)(q3 / maxX * plotW);
        int xMean = padL + (int)(mean / maxX * plotW);
        using (SolidBrush fill = new SolidBrush(Color.FromArgb(140, col)))
        using (Pen p = new Pen(col, 2f))
        using (Pen mp = new Pen(Color.Black, 2.5f))
        using (Font f = new Font("Segoe UI", 9f, FontStyle.Bold))
        using (SolidBrush tb = new SolidBrush(col)) {
            g.FillRectangle(fill, x1, yCenter - 8, Math.Max(2, x3 - x1), 16);
            g.DrawRectangle(p, x1, yCenter - 8, Math.Max(2, x3 - x1), 16);
            g.DrawLine(mp, xm, yCenter - 9, xm, yCenter + 9);
            g.FillEllipse(Brushes.White, xMean - 4, yCenter - 4, 8, 8);
            g.DrawEllipse(mp, xMean - 4, yCenter - 4, 8, 8);
            g.DrawString(label + " IQR", f, tb, padL - 65, yCenter - 8);
        }
    }
}
'@

Add-Type -TypeDefinition $csharpPlot -ReferencedAssemblies System.Drawing

function Build-GridList {
    param(
        [object[]]$AllRows,
        [System.Collections.Generic.HashSet[string]]$ExclSet,
        [System.Collections.Generic.HashSet[string]]$KeepSet
    )
    $list = New-Object 'System.Collections.Generic.List[GridCellP99]'
    foreach ($r in $AllRows) {
        $c = New-Object GridCellP99
        $c.X = [double]$r.Grid10m_Center_UTM_X
        $c.Y = [double]$r.Grid10m_Center_UTM_Y
        $c.Vol = [double]$r.Passable_Void_Vol_m3
        $key = ("{0:F1},{1:F1}" -f $c.X, $c.Y)
        $c.IsExcludedA = $ExclSet.Contains($key)
        $c.IsPatternB  = $KeepSet.Contains($key)
        $list.Add($c)
    }
    return $list
}

Write-Host "[3/4] Rendering Annotated & Clean final maps (colorbar capped at >= 2,000 m3)..." -ForegroundColor Cyan
$listA = Build-GridList -AllRows $resA.All -ExclSet $exclA -KeepSet $keepA
$listB = Build-GridList -AllRows $resB.All -ExclSet $exclB -KeepSet $keepB

$titleA = "Site A (HiOmi)"
$subA   = ("Cleaned n={0:N0} ({1} Pattern A excluded, {2} Pattern B kept) | Mean={3:F1} m3, Med={4:F1} m3" -f $stA_clean.N, $exclA.Count, $keepA.Count, $stA_clean.Mean, $stA_clean.Med)
$titleB = "Site B (HiOmi1)"
$subB   = ("Cleaned n={0:N0} ({1} Pattern A excluded, {2} Pattern B kept) | Mean={3:F1} m3, Med={4:F1} m3" -f $stB_clean.N, $exclB.Count, $keepB.Count, $stB_clean.Mean, $stB_clean.Med)

# Annotated maps (gray X for excluded, blue/cyan border for retained Pattern B)
[FinalP99PlotHelper]::RenderSingleMap($listA, $titleA, $subA, (Join-Path $outDir "HiOmi_SiteA_final_map_annotated.png"), 2000.0, $true)
[FinalP99PlotHelper]::RenderSingleMap($listB, $titleB, $subB, (Join-Path $outDir "HiOmi1_SiteB_final_map_annotated.png"), 2000.0, $true)
[FinalP99PlotHelper]::RenderSideBySideMap($listA, $titleA, $subA, $listB, $titleB, $subB, (Join-Path $outDir "SiteA_vs_SiteB_final_side_by_side_annotated.png"), 2000.0, $true)

# Clean maps (excluded cells left white, no blue/cyan boxes)
[FinalP99PlotHelper]::RenderSingleMap($listA, $titleA, $subA, (Join-Path $outDir "HiOmi_SiteA_final_map_clean.png"), 2000.0, $false)
[FinalP99PlotHelper]::RenderSingleMap($listB, $titleB, $subB, (Join-Path $outDir "HiOmi1_SiteB_final_map_clean.png"), 2000.0, $false)
[FinalP99PlotHelper]::RenderSideBySideMap($listA, $titleA, $subA, $listB, $titleB, $subB, (Join-Path $outDir "SiteA_vs_SiteB_final_side_by_side_clean.png"), 2000.0, $false)

Write-Host "[4/4] Rendering final P99 distribution plot..." -ForegroundColor Cyan
[FinalP99PlotHelper]::RenderDistribution(
    [double[]]$stA_clean.Vals, $stA_clean.Mean, $stA_clean.Med, $stA_clean.Q1, $stA_clean.Q3, $exclA.Count,
    [double[]]$stB_clean.Vals, $stB_clean.Mean, $stB_clean.Med, $stB_clean.Q1, $stB_clean.Q3, $exclB.Count,
    (Join-Path $outDir "SiteA_vs_SiteB_final_distribution.png")
)

Write-Host "All P99 outputs written to: $outDir" -ForegroundColor Green
