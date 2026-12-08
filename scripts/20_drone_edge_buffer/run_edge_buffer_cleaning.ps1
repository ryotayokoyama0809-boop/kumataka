# ==============================================================================
# Objective Edge-Buffer Cleaning (Excluding <= Max Edge_Dist of Pattern A)
# Saved separately in drone_void_4x4x2_edge_buffer_cleaned/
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

$siteACsvOut  = Join-Path $outDir "HiOmi_SiteA_edge_cleaned.csv"
$siteBCsvOut  = Join-Path $outDir "HiOmi1_SiteB_edge_cleaned.csv"
$reportTxt    = Join-Path $outDir "edge_buffer_cleaning_report.txt"

Add-Type -AssemblyName System.Drawing

# ------------------------------------------------------------------------------
# 1. Determine Limit Distance (Max Edge_Dist_m among Pattern_A cells)
# ------------------------------------------------------------------------------
Write-Host "[1/4] Finding limit edge distance from Pattern_A cells..." -ForegroundColor Cyan
$classRows = Import-Csv $classCsv
$patternARows = @($classRows | Where-Object { $_.Pattern -eq "Pattern_A" })
$limitRow = $patternARows | Sort-Object { [double]$_.Edge_Dist_m } -Descending | Select-Object -First 1
$limitDist = [double]$limitRow.Edge_Dist_m

Write-Host ("  -> Limit cell: Rank {0} ({1}, Vol={2} m3), Max Pattern_A Edge_Dist = {3:F1} m" -f $limitRow.Rank, $limitRow.Site, $limitRow.Void_Vol_m3, $limitDist) -ForegroundColor Yellow

# ------------------------------------------------------------------------------
# 2. C# Edge-Buffer Filter + Plot Renderer (Single Add-Type Assembly)
# ------------------------------------------------------------------------------
Write-Host ("[2/4] Computing Edge_Dist_m for all cells and excluding <= {0:F1} m..." -f $limitDist) -ForegroundColor Cyan

$csharpAll = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

public class EdgeCellResult {
    public double X;
    public double Y;
    public double Vol;
    public double EdgeDist;
    public bool Excluded;
}

public static class EdgeBufferHelper {
    public static List<EdgeCellResult> FilterByEdgeBuffer(double[] xs, double[] ys, double[] vols, double limitDist) {
        int n = xs.Length;
        double minX = double.MaxValue, maxX = double.MinValue;
        double minY = double.MaxValue, maxY = double.MinValue;
        for (int i = 0; i < n; i++) {
            double rx = Math.Round(xs[i], 1);
            double ry = Math.Round(ys[i], 1);
            if (rx < minX) minX = rx;
            if (rx > maxX) maxX = rx;
            if (ry < minY) minY = ry;
            if (ry > maxY) maxY = ry;
        }

        // Build 10m grid with padding ring (pad = 6 cells = 60m) for morphological closing
        int pad = 6;
        int closeR = 3; // 30m closing radius seals narrow notches/road cracks (like Site B bottom-right) without shifting outer boundary
        int gxCount = (int)Math.Round((maxX - minX) / 10.0) + 1 + pad * 2;
        int gyCount = (int)Math.Round((maxY - minY) / 10.0) + 1 + pad * 2;
        bool[,] hasCell = new bool[gxCount, gyCount];
        for (int i = 0; i < n; i++) {
            int gx = (int)Math.Round((xs[i] - minX) / 10.0) + pad;
            int gy = (int)Math.Round((ys[i] - minY) / 10.0) + pad;
            if (gx >= 0 && gx < gxCount && gy >= 0 && gy < gyCount) hasCell[gx, gy] = true;
        }

        // Step A: Dilate by closeR (30m)
        bool[,] dilated = new bool[gxCount, gyCount];
        for (int x = 0; x < gxCount; x++) {
            for (int y = 0; y < gyCount; y++) {
                if (!hasCell[x, y]) continue;
                for (int dx = -closeR; dx <= closeR; dx++) {
                    for (int dy = -closeR; dy <= closeR; dy++) {
                        if (dx * dx + dy * dy > closeR * closeR) continue;
                        int nx = x + dx, ny = y + dy;
                        if (nx >= 0 && nx < gxCount && ny >= 0 && ny < gyCount) dilated[nx, ny] = true;
                    }
                }
            }
        }

        // Step B: Erode by closeR (30m) -> closed forest footprint
        bool[,] closed = new bool[gxCount, gyCount];
        for (int x = 0; x < gxCount; x++) {
            for (int y = 0; y < gyCount; y++) {
                if (!dilated[x, y]) continue;
                bool allOn = true;
                for (int dx = -closeR; dx <= closeR && allOn; dx++) {
                    for (int dy = -closeR; dy <= closeR && allOn; dy++) {
                        if (dx * dx + dy * dy > closeR * closeR) continue;
                        int nx = x + dx, ny = y + dy;
                        if (nx < 0 || nx >= gxCount || ny < 0 || ny >= gyCount || !dilated[nx, ny]) allOn = false;
                    }
                }
                closed[x, y] = allOn;
            }
        }

        // Step C: Flood-fill from (0,0) outside closed footprint to identify TRUE smooth exterior boundary
        bool[,] isExterior = new bool[gxCount, gyCount];
        Queue<int> qx = new Queue<int>();
        Queue<int> qy = new Queue<int>();
        isExterior[0, 0] = true;
        qx.Enqueue(0);
        qy.Enqueue(0);
        int[] dxs = { 1, -1, 0, 0 };
        int[] dys = { 0, 0, 1, -1 };
        while (qx.Count > 0) {
            int cx = qx.Dequeue();
            int cy = qy.Dequeue();
            for (int k = 0; k < 4; k++) {
                int nx = cx + dxs[k], ny = cy + dys[k];
                if (nx >= 0 && nx < gxCount && ny >= 0 && ny < gyCount && !closed[nx, ny] && !isExterior[nx, ny]) {
                    isExterior[nx, ny] = true;
                    qx.Enqueue(nx);
                    qy.Enqueue(ny);
                }
            }
        }

        int maxRing = (int)Math.Ceiling(limitDist / 10.0) + 1;
        List<EdgeCellResult> results = new List<EdgeCellResult>(n);

        for (int i = 0; i < n; i++) {
            int cx = (int)Math.Round((xs[i] - minX) / 10.0) + pad;
            int cy = (int)Math.Round((ys[i] - minY) / 10.0) + pad;
            double minEdge = 999.0;

            for (int ring = 1; ring <= maxRing; ring++) {
                bool foundExt = false;
                for (int dx = -ring; dx <= ring; dx++) {
                    for (int dy = -ring; dy <= ring; dy++) {
                        if (Math.Abs(dx) != ring && Math.Abs(dy) != ring) continue;
                        int nx = cx + dx, ny = cy + dy;
                        bool ext = (nx < 0 || nx >= gxCount || ny < 0 || ny >= gyCount) || isExterior[nx, ny];
                        if (ext) {
                            double d = Math.Sqrt(dx * dx + dy * dy) * 10.0;
                            if (d < minEdge) minEdge = d;
                            foundExt = true;
                        }
                    }
                }
                if (foundExt && (ring * 10.0) >= minEdge) break;
            }

            EdgeCellResult r = new EdgeCellResult();
            r.X = xs[i];
            r.Y = ys[i];
            r.Vol = vols[i];
            r.EdgeDist = Math.Round(minEdge, 1);
            r.Excluded = (r.EdgeDist <= limitDist + 1e-6);
            results.Add(r);
        }
        return results;
    }
}

public static class EdgePlotHelper {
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
                return Color.FromArgb(
                    (int)(cols[i].R + (cols[i + 1].R - cols[i].R) * u),
                    (int)(cols[i].G + (cols[i + 1].G - cols[i].G) * u),
                    (int)(cols[i].B + (cols[i + 1].B - cols[i].B) * u));
            }
        }
        return cols[cols.Length - 1];
    }

    public static void RenderSideBySide(List<EdgeCellResult> cellsA, string titleA, string subA,
                                        List<EdgeCellResult> cellsB, string titleB, string subB,
                                        string outPath, double capVol, bool showExcludedGray) {
        int subW = 900, subH = 920;
        int totalW = 1880, totalH = 1020;
        using (Bitmap bmp = new Bitmap(totalW, totalH))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);
            string hdr = showExcludedGray
                ? "Edge-Buffer Cleaned Passable Void Volume (Gray = Excluded Edge Buffer, Colorbar >= 2,000 m3)"
                : "Edge-Buffer Cleaned Passable Void Volume (Interior Forest Only, Colorbar >= 2,000 m3)";
            using (Font f = new Font("Segoe UI", 16f, FontStyle.Bold))
            using (SolidBrush br = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString(hdr, f, br, 30, 14);
            }
            using (Bitmap bA = BuildMapBitmap(cellsA, titleA, subA, capVol, subW, subH, showExcludedGray))
            using (Bitmap bB = BuildMapBitmap(cellsB, titleB, subB, capVol, subW, subH, showExcludedGray)) {
                g.DrawImage(bA, 20, 55);
                g.DrawImage(bB, 940, 55);
            }
            bmp.Save(outPath, ImageFormat.Png);
        }
    }

    private static Bitmap BuildMapBitmap(List<EdgeCellResult> cells, string title, string subtitle, double capVol, int W, int H, bool showExcludedGray) {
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
            int plotW = W - padL - padR, plotH = H - padT - padB;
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
            using (SolidBrush bg = new SolidBrush(showExcludedGray ? Color.FromArgb(244, 246, 250) : Color.White))
            using (Pen border = new Pen(Color.FromArgb(180, 190, 205), 1.5f)) {
                g.FillRectangle(bg, plotRect);
                g.DrawRectangle(border, plotRect);
            }

            float cellPx = (float)(10.0 * scale);
            float drawSz = Math.Max(1.5f, cellPx + 0.4f);

            if (showExcludedGray) {
                using (SolidBrush exBrush = new SolidBrush(Color.FromArgb(220, 225, 232))) {
                    foreach (var c in cells) {
                        if (!c.Excluded) continue;
                        float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                        float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                        g.FillRectangle(exBrush, px, py, drawSz, drawSz);
                    }
                }
            }

            foreach (var c in cells) {
                if (c.Excluded) continue;
                float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                using (SolidBrush cb = new SolidBrush(GetHeatColor(c.Vol, capVol))) {
                    g.FillRectangle(cb, px, py, drawSz, drawSz);
                }
            }

            float sbPx = (float)(100.0 * scale);
            float sbX = (float)offX + 14;
            float sbY = (float)(offY + spanY * scale) + 18;
            using (Pen sbPen = new Pen(Color.Black, 3f))
            using (Font sbFont = new Font("Segoe UI", 9.5f, FontStyle.Bold))
            using (SolidBrush blk = new SolidBrush(Color.Black)) {
                g.DrawLine(sbPen, sbX, sbY, sbX + sbPx, sbY);
                g.DrawString("100 m", sbFont, blk, sbX + sbPx / 2 - 20, sbY + 4);
            }

            if (showExcludedGray) {
                using (SolidBrush exBrush = new SolidBrush(Color.FromArgb(220, 225, 232)))
                using (Font lFont = new Font("Segoe UI", 9f))
                using (SolidBrush blk = new SolidBrush(Color.FromArgb(40, 48, 60))) {
                    float lx = (float)offX + 160;
                    g.FillRectangle(exBrush, lx, sbY - 5, 12, 12);
                    g.DrawString("Excluded Edge Buffer Zone", lFont, blk, lx + 18, sbY - 6);
                }
            }

            int cbX = W - padR + 22, cbY = padT + 20, cbW = 24, cbH = plotH - 40;
            for (int iy = 0; iy < cbH; iy++) {
                double frac = 1.0 - (double)iy / (cbH - 1);
                using (Pen p = new Pen(GetHeatColor(frac * capVol, capVol))) {
                    g.DrawLine(p, cbX, cbY + iy, cbX + cbW, cbY + iy);
                }
            }
            using (Pen border = new Pen(Color.Black, 1f)) { g.DrawRectangle(border, cbX, cbY, cbW, cbH); }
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

    public static void RenderDistribution(double[] valsA, double meanA, double medA, double q1A, double q3A,
                                          double[] valsB, double meanB, double medB, double q1B, double q3B,
                                          double limitDist, string outPath) {
        int W = 1280, H = 640;
        using (Bitmap bmp = new Bitmap(W, H))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);

            int padL = 80, padT = 85, padR = 45, padB = 135;
            int plotW = W - padL - padR, plotH = H - padT - padB;
            double maxX = 2200.0;
            int binW = 100, nBins = (int)(maxX / binW);
            double[] pctA = new double[nBins];
            double[] pctB = new double[nBins];
            foreach (double v in valsA) pctA[Math.Min(nBins - 1, (int)(v / binW))] += 100.0 / valsA.Length;
            foreach (double v in valsB) pctB[Math.Min(nBins - 1, (int)(v / binW))] += 100.0 / valsB.Length;
            double maxPct = 10.0;
            for (int i = 0; i < nBins; i++) {
                if (pctA[i] > maxPct) maxPct = pctA[i];
                if (pctB[i] > maxPct) maxPct = pctB[i];
            }
            maxPct = Math.Ceiling(maxPct / 2.0) * 2.0 + 2.0;

            using (Font tFont = new Font("Segoe UI", 15f, FontStyle.Bold))
            using (Font sFont = new Font("Segoe UI", 10.5f))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString(string.Format("Edge-Buffer Cleaned Distribution (Excluded Edge_Dist <= {0:F1} m)", limitDist), tFont, blk, padL, 16);
                g.DrawString(string.Format("Site A (HiOmi, n={0:N0}) vs Site B (HiOmi1, n={1:N0})", valsA.Length, valsB.Length), sFont, blk, padL, 46);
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

            float binPx = (float)plotW / nBins, barW = binPx * 0.42f;
            using (SolidBrush brA = new SolidBrush(Color.FromArgb(200, 33, 113, 181)))
            using (SolidBrush brB = new SolidBrush(Color.FromArgb(200, 217, 95, 14))) {
                for (int i = 0; i < nBins; i++) {
                    float bx = padL + i * binPx;
                    float hA = (float)(pctA[i] / maxPct * plotH), hB = (float)(pctB[i] / maxPct * plotH);
                    g.FillRectangle(brA, bx + 2, padT + plotH - hA, barW, hA);
                    g.FillRectangle(brB, bx + 2 + barW + 1, padT + plotH - hB, barW, hB);
                }
            }
            using (Pen axPen = new Pen(Color.FromArgb(60, 70, 85), 1.5f)) { g.DrawRectangle(axPen, padL, padT, plotW, plotH); }

            DrawBox(g, padL, plotW, maxX, padT + plotH + 68, q1A, medA, q3A, meanA, Color.FromArgb(33, 113, 181), "Site A");
            DrawBox(g, padL, plotW, maxX, padT + plotH + 96, q1B, medB, q3B, meanB, Color.FromArgb(217, 95, 14), "Site B");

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
        int x1 = padL + (int)(q1 / maxX * plotW), xm = padL + (int)(med / maxX * plotW);
        int x3 = padL + (int)(q3 / maxX * plotW), xMean = padL + (int)(mean / maxX * plotW);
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

Add-Type -TypeDefinition $csharpAll -ReferencedAssemblies System.Drawing

function Process-SiteEdge {
    param([string]$CsvIn, [string]$CsvOut, [double]$LimitDist)
    $rows = Import-Csv $CsvIn
    $n = $rows.Count
    $xs = New-Object double[] $n
    $ys = New-Object double[] $n
    $vs = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $xs[$i] = [double]$rows[$i].Grid10m_Center_UTM_X
        $ys[$i] = [double]$rows[$i].Grid10m_Center_UTM_Y
        $vs[$i] = [double]$rows[$i].Passable_Void_Vol_m3
    }

    $edgeRes = [EdgeBufferHelper]::FilterByEdgeBuffer($xs, $ys, $vs, $LimitDist)
    $keptRows = New-Object 'System.Collections.Generic.List[object]'
    $exclCount = 0
    for ($i = 0; $i -lt $n; $i++) {
        if (-not $edgeRes[$i].Excluded) {
            $keptRows.Add($rows[$i])
        } else {
            $exclCount++
        }
    }
    $keptRows | Export-Csv -Path $CsvOut -NoTypeInformation -Encoding UTF8
    return [PSCustomObject]@{
        AllRows   = $rows
        KeptRows  = $keptRows
        EdgeRes   = $edgeRes
        ExclCount = $exclCount
    }
}

function Get-Stats {
    param([object[]]$Rows, [string]$ColName)
    $vals = @($Rows | ForEach-Object { [double]$_.$ColName } | Sort-Object)
    $n = $vals.Count
    if ($n -eq 0) { return $null }
    $sum = 0.0
    foreach ($v in $vals) { $sum += $v }
    $mean = $sum / $n
    $ss = 0.0
    foreach ($v in $vals) { $ss += ($v - $mean) * ($v - $mean) }
    $sd = if ($n -gt 1) { [Math]::Sqrt($ss / ($n - 1)) } else { 0.0 }

    function Quantile([double[]]$arr, [double]$q) {
        $pos = ($arr.Count - 1) * $q
        $lo = [int][Math]::Floor($pos)
        $hi = [int][Math]::Ceiling($pos)
        if ($lo -eq $hi) { return $arr[$lo] }
        return $arr[$lo] + ($arr[$hi] - $arr[$lo]) * ($pos - $lo)
    }

    return [PSCustomObject]@{
        N = $n; Mean = $mean; SD = $sd; Min = $vals[0]
        Q1 = (Quantile $vals 0.25); Med = (Quantile $vals 0.50); Q3 = (Quantile $vals 0.75)
        P90 = (Quantile $vals 0.90); P95 = (Quantile $vals 0.95); Max = $vals[$n - 1]
        Vals = $vals
    }
}

$resA = Process-SiteEdge -CsvIn $siteACsvIn -CsvOut $siteACsvOut -LimitDist $limitDist
$resB = Process-SiteEdge -CsvIn $siteBCsvIn -CsvOut $siteBCsvOut -LimitDist $limitDist

$stA_raw   = Get-Stats -Rows $resA.AllRows  -ColName "Passable_Void_Vol_m3"
$stA_clean = Get-Stats -Rows $resA.KeptRows -ColName "Passable_Void_Vol_m3"
$stB_raw   = Get-Stats -Rows $resB.AllRows  -ColName "Passable_Void_Vol_m3"
$stB_clean = Get-Stats -Rows $resB.KeptRows -ColName "Passable_Void_Vol_m3"

$stA_pct   = Get-Stats -Rows $resA.KeptRows -ColName "Passable_Void_Pct"
$stB_pct   = Get-Stats -Rows $resB.KeptRows -ColName "Passable_Void_Pct"
$stA_h     = Get-Stats -Rows $resA.KeptRows -ColName "Mean_CanopyH_m"
$stB_h     = Get-Stats -Rows $resB.KeptRows -ColName "Mean_CanopyH_m"

$sbRep = New-Object System.Text.StringBuilder
[void]$sbRep.AppendLine("================================================================================")
[void]$sbRep.AppendLine(("  EDGE-BUFFER CLEANED DATASET REPORT (Excluded Edge_Dist <= {0:F1} m)" -f $limitDist))
[void]$sbRep.AppendLine("================================================================================")
[void]$sbRep.AppendLine(("Limit Point: Rank {0} ({1}, Void={2} m3, Edge_Dist={3:F1} m)" -f $limitRow.Rank, $limitRow.Site, $limitRow.Void_Vol_m3, $limitDist))
[void]$sbRep.AppendLine("")
[void]$sbRep.AppendLine("[Site A: HiOmi] Passable_Void_Vol_m3")
[void]$sbRep.AppendLine(("  Raw     (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stA_raw.N, $stA_raw.Mean, $stA_raw.SD, $stA_raw.Med, $stA_raw.Q1, $stA_raw.Q3, $stA_raw.P90, $stA_raw.P95, $stA_raw.Max))
[void]$sbRep.AppendLine(("  Cleaned (n={0,4}, -{1} edge cells): Mean={2,7:F2} (SD={3,6:F2}) | Med={4,7:F2} | Q1~Q3={5,6:F1}~{6,6:F1} | P90={7,7:F1} | P95={8,7:F1} | Max={9,7:F1}" -f $stA_clean.N, $resA.ExclCount, $stA_clean.Mean, $stA_clean.SD, $stA_clean.Med, $stA_clean.Q1, $stA_clean.Q3, $stA_clean.P90, $stA_clean.P95, $stA_clean.Max))
[void]$sbRep.AppendLine(("  Cleaned Passable_Void_Pct : Mean={0,5:F2}% (SD={1,5:F2}%) | Med={2,5:F2}%" -f $stA_pct.Mean, $stA_pct.SD, $stA_pct.Med))
[void]$sbRep.AppendLine(("  Cleaned Mean_CanopyH_m    : Mean={0,5:F2} m (SD={1,5:F2} m) | Med={2,5:F2} m" -f $stA_h.Mean, $stA_h.SD, $stA_h.Med))
[void]$sbRep.AppendLine("")
[void]$sbRep.AppendLine("[Site B: HiOmi1] Passable_Void_Vol_m3")
[void]$sbRep.AppendLine(("  Raw     (n={0,4}): Mean={1,7:F2} (SD={2,6:F2}) | Med={3,7:F2} | Q1~Q3={4,6:F1}~{5,6:F1} | P90={6,7:F1} | P95={7,7:F1} | Max={8,7:F1}" -f $stB_raw.N, $stB_raw.Mean, $stB_raw.SD, $stB_raw.Med, $stB_raw.Q1, $stB_raw.Q3, $stB_raw.P90, $stB_raw.P95, $stB_raw.Max))
[void]$sbRep.AppendLine(("  Cleaned (n={0,4}, -{1} edge cells): Mean={2,7:F2} (SD={3,6:F2}) | Med={4,7:F2} | Q1~Q3={5,6:F1}~{6,6:F1} | P90={7,7:F1} | P95={8,7:F1} | Max={9,7:F1}" -f $stB_clean.N, $resB.ExclCount, $stB_clean.Mean, $stB_clean.SD, $stB_clean.Med, $stB_clean.Q1, $stB_clean.Q3, $stB_clean.P90, $stB_clean.P95, $stB_clean.Max))
[void]$sbRep.AppendLine(("  Cleaned Passable_Void_Pct : Mean={0,5:F2}% (SD={1,5:F2}%) | Med={2,5:F2}%" -f $stB_pct.Mean, $stB_pct.SD, $stB_pct.Med))
[void]$sbRep.AppendLine(("  Cleaned Mean_CanopyH_m    : Mean={0,5:F2} m (SD={1,5:F2} m) | Med={2,5:F2} m" -f $stB_h.Mean, $stB_h.SD, $stB_h.Med))

$sbRep.ToString() | Out-File -FilePath $reportTxt -Encoding UTF8

# ------------------------------------------------------------------------------
# 3. Render Maps & Distribution (Never Overwriting Existing Images)
# ------------------------------------------------------------------------------
$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
Write-Host "[3/4] Rendering Edge-Buffer maps (timestamped, never overwriting)..." -ForegroundColor Cyan

$titleA = "Site A (HiOmi)"
$subA   = ("Edge-Buffer Cleaned n={0:N0} (-{1} cells <= {2:F1}m) | Mean={3:F1} m3, Med={4:F1} m3" -f $stA_clean.N, $resA.ExclCount, $limitDist, $stA_clean.Mean, $stA_clean.Med)
$titleB = "Site B (HiOmi1)"
$subB   = ("Edge-Buffer Cleaned n={0:N0} (-{1} cells <= {2:F1}m) | Mean={3:F1} m3, Med={4:F1} m3" -f $stB_clean.N, $resB.ExclCount, $limitDist, $stB_clean.Mean, $stB_clean.Med)

[EdgePlotHelper]::RenderSideBySide($resA.EdgeRes, $titleA, $subA, $resB.EdgeRes, $titleB, $subB, (Join-Path $outDir "SiteA_vs_SiteB_edge_cleaned_annotated_$stamp.png"), 2000.0, $true)
[EdgePlotHelper]::RenderSideBySide($resA.EdgeRes, $titleA, $subA, $resB.EdgeRes, $titleB, $subB, (Join-Path $outDir "SiteA_vs_SiteB_edge_cleaned_clean_$stamp.png"), 2000.0, $false)

Write-Host "[4/4] Rendering Edge-Buffer distribution plot..." -ForegroundColor Cyan
[EdgePlotHelper]::RenderDistribution(
    [double[]]$stA_clean.Vals, $stA_clean.Mean, $stA_clean.Med, $stA_clean.Q1, $stA_clean.Q3,
    [double[]]$stB_clean.Vals, $stB_clean.Mean, $stB_clean.Med, $stB_clean.Q1, $stB_clean.Q3,
    $limitDist, (Join-Path $outDir "SiteA_vs_SiteB_edge_cleaned_distribution_$stamp.png")
)

Write-Host "All Edge-Buffer outputs written to: $outDir" -ForegroundColor Green
