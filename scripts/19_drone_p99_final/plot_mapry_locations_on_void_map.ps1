# ==============================================================================
# Overlay All mapry Plots (Color-coded by Hunting Record) on Pre-Buffer Void Map
# ==============================================================================
$ErrorActionPreference = "Stop"

$outDir = $PSScriptRoot
$wsDir  = Split-Path $outDir -Parent

$siteACsv = Join-Path $outDir "HiOmi_SiteA_10m_grid_cleaned.csv"
$siteBCsv = Join-Path $outDir "HiOmi1_SiteB_10m_grid_cleaned.csv"

Add-Type -AssemblyName System.Drawing

$csharpMapry = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

public class VoidCell {
    public double X, Y, Vol;
}

public class MapryPlotPt {
    public string Name;
    public double UtmX, UtmY;
    public bool HasRecord;
    public int SiteId; // 1 = Site A, 2 = Site B
}

public static class MapryOverlayHelper {
    public static void LatLonToUtm53N(double latDeg, double lonDeg, out double easting, out double northing) {
        double a = 6378137.0;
        double f = 1.0 / 298.257223563;
        double k0 = 0.9996;
        double e2 = f * (2.0 - f);
        double ep2 = e2 / (1.0 - e2);

        double lat = latDeg * Math.PI / 180.0;
        double lon = lonDeg * Math.PI / 180.0;
        double lon0 = 135.0 * Math.PI / 180.0; // Zone 53N central meridian

        double N = a / Math.Sqrt(1.0 - e2 * Math.Sin(lat) * Math.Sin(lat));
        double T = Math.Tan(lat) * Math.Tan(lat);
        double C = ep2 * Math.Cos(lat) * Math.Cos(lat);
        double A = Math.Cos(lat) * (lon - lon0);

        double M = a * ((1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0) * lat
                      - (3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0) * Math.Sin(2.0 * lat)
                      + (15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0) * Math.Sin(4.0 * lat)
                      - (35.0 * e2 * e2 * e2 / 3072.0) * Math.Sin(6.0 * lat));

        easting = k0 * N * (A + (1.0 - T + C) * A * A * A / 6.0
                  + (5.0 - 18.0 * T + T * T + 72.0 * C - 58.0 * ep2) * Math.Pow(A, 5) / 120.0) + 500000.0;
        northing = k0 * (M + N * Math.Tan(lat) * (A * A / 2.0
                   + (5.0 - T + 9.0 * C + 4.0 * C * C) * Math.Pow(A, 4) / 24.0
                   + (61.0 - 58.0 * T + T * T + 600.0 * C - 330.0 * ep2) * Math.Pow(A, 6) / 720.0));
    }

    public static List<MapryPlotPt> ReadGpsShapefiles(string rootDir) {
        var plotXs = new Dictionary<string, List<double>>();
        var plotYs = new Dictionary<string, List<double>>();

        string[] shps = Directory.GetFiles(rootDir, "*.shp", SearchOption.AllDirectories);
        Regex rxPlot = new Regex(@"([12][-_][1-4])");

        foreach (string shpPath in shps) {
            if (shpPath.ToLowerInvariant().Contains("\\github\\")) continue;
            string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
            if (!File.Exists(dbfPath)) continue;

            // Read DBF records
            List<string> labels = new List<string>();
            using (FileStream fs = new FileStream(dbfPath, FileMode.Open, FileAccess.Read))
            using (BinaryReader br = new BinaryReader(fs)) {
                fs.Seek(4, SeekOrigin.Begin);
                int numRec = br.ReadInt32();
                ushort hdrLen = br.ReadUInt16();
                ushort recLen = br.ReadUInt16();
                fs.Seek(hdrLen, SeekOrigin.Begin);
                for (int r = 0; r < numRec; r++) {
                    byte[] rec = br.ReadBytes(recLen);
                    string s = Encoding.UTF8.GetString(rec);
                    if (!rxPlot.IsMatch(s)) s = Encoding.GetEncoding(932).GetString(rec);
                    Match m = rxPlot.Match(s);
                    string lbl = m.Success ? m.Groups[1].Value.Replace('_', '-') : "";
                    labels.Add(lbl);
                }
            }

            // Read SHP points
            using (FileStream fs = new FileStream(shpPath, FileMode.Open, FileAccess.Read))
            using (BinaryReader br = new BinaryReader(fs)) {
                fs.Seek(100, SeekOrigin.Begin);
                int idx = 0;
                while (fs.Position + 8 <= fs.Length) {
                    br.ReadBytes(4); // recNum BE
                    byte[] lenBytes = br.ReadBytes(4);
                    Array.Reverse(lenBytes);
                    int contentBytes = BitConverter.ToInt32(lenBytes, 0) * 2;
                    long nextPos = fs.Position + contentBytes;
                    if (contentBytes >= 20) {
                        int shapeType = br.ReadInt32();
                        if (shapeType == 1 || shapeType == 11 || shapeType == 21) {
                            double x = br.ReadDouble();
                            double y = br.ReadDouble();
                            string lbl = (idx < labels.Count) ? labels[idx] : "";
                            if (!string.IsNullOrEmpty(lbl)) {
                                double ux = 0, uy = 0;
                                if (x > 100 && x < 180 && y > 20 && y < 50) {
                                    LatLonToUtm53N(y, x, out ux, out uy);
                                } else if (x > 500000 && x < 700000 && y > 3500000 && y < 4200000) {
                                    ux = x; uy = y;
                                }
                                if (ux > 0) {
                                    if (!plotXs.ContainsKey(lbl)) {
                                        plotXs[lbl] = new List<double>();
                                        plotYs[lbl] = new List<double>();
                                    }
                                    plotXs[lbl].Add(ux);
                                    plotYs[lbl].Add(uy);
                                }
                            }
                        }
                    }
                    fs.Seek(nextPos, SeekOrigin.Begin);
                    idx++;
                }
            }
        }

        HashSet<string> hasRecSet = new HashSet<string> { "1-1", "1-3", "1-4", "2-1", "2-4" };
        var result = new List<MapryPlotPt>();
        foreach (var kv in plotXs) {
            double sx = 0, sy = 0;
            for (int i = 0; i < kv.Value.Count; i++) { sx += kv.Value[i]; sy += plotYs[kv.Key][i]; }
            MapryPlotPt pt = new MapryPlotPt();
            pt.Name = kv.Key;
            pt.UtmX = sx / kv.Value.Count;
            pt.UtmY = sy / kv.Value.Count;
            pt.HasRecord = hasRecSet.Contains(kv.Key);
            pt.SiteId = kv.Key.StartsWith("1-") ? 1 : 2;
            result.Add(pt);
        }
        result.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.Ordinal));
        return result;
    }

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

    public static void RenderWithPlots(List<VoidCell> cellsA, List<MapryPlotPt> plotsA, string titleA, string subA,
                                      List<VoidCell> cellsB, List<MapryPlotPt> plotsB, string titleB, string subB,
                                      string outPath, double capVol) {
        int subW = 900, subH = 920;
        int totalW = 1880, totalH = 1020;
        using (Bitmap bmp = new Bitmap(totalW, totalH))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);
            using (Font f = new Font("Segoe UI", 16f, FontStyle.Bold))
            using (SolidBrush br = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString("Pre-Buffer P99 Cleaned Void Volume + All mapry Plot Locations (Red = Record, Cyan = No Record)", f, br, 30, 14);
            }
            using (Bitmap bA = BuildPanel(cellsA, plotsA, titleA, subA, capVol, subW, subH))
            using (Bitmap bB = BuildPanel(cellsB, plotsB, titleB, subB, capVol, subW, subH)) {
                g.DrawImage(bA, 20, 55);
                g.DrawImage(bB, 940, 55);
            }
            bmp.Save(outPath, ImageFormat.Png);
        }
    }

    private static Bitmap BuildPanel(List<VoidCell> cells, List<MapryPlotPt> plots, string title, string subtitle, double capVol, int W, int H) {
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
            using (Pen border = new Pen(Color.FromArgb(180, 190, 205), 1.5f)) {
                g.FillRectangle(Brushes.White, plotRect);
                g.DrawRectangle(border, plotRect);
            }

            float cellPx = (float)(10.0 * scale);
            float drawSz = Math.Max(1.5f, cellPx + 0.4f);
            foreach (var c in cells) {
                float px = (float)(offX + (c.X - 5.0 - minX) * scale);
                float py = (float)(offY + (maxY - (c.Y + 5.0)) * scale);
                using (SolidBrush cb = new SolidBrush(GetHeatColor(c.Vol, capVol))) {
                    g.FillRectangle(cb, px, py, drawSz, drawSz);
                }
            }

            // Draw mapry plots
            using (Font pFont = new Font("Segoe UI", 10f, FontStyle.Bold))
            using (Pen wPen = new Pen(Color.White, 2.5f))
            using (Pen kPen = new Pen(Color.Black, 1.2f))
            using (SolidBrush recBrush = new SolidBrush(Color.FromArgb(255, 23, 68)))
            using (SolidBrush noBrush  = new SolidBrush(Color.FromArgb(0, 176, 255))) {
                foreach (var p in plots) {
                    float px = (float)(offX + (p.UtmX - minX) * scale);
                    float py = (float)(offY + (maxY - p.UtmY) * scale);
                    float r = 9f;
                    SolidBrush br = p.HasRecord ? recBrush : noBrush;
                    g.FillEllipse(br, px - r, py - r, r * 2, r * 2);
                    g.DrawEllipse(wPen, px - r, py - r, r * 2, r * 2);
                    g.DrawEllipse(kPen, px - r - 1, py - r - 1, r * 2 + 2, r * 2 + 2);

                    string lbl = p.Name + (p.HasRecord ? " (Rec)" : " (NoRec)");
                    SizeF sz = g.MeasureString(lbl, pFont);
                    float lx = px + 11, ly = py - sz.Height / 2;
                    using (SolidBrush bg = new SolidBrush(Color.FromArgb(225, 255, 255, 255))) {
                        g.FillRectangle(bg, lx - 2, ly - 1, sz.Width + 4, sz.Height + 2);
                    }
                    g.DrawString(lbl, pFont, p.HasRecord ? recBrush : noBrush, lx, ly);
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

            // Legend for mapry plots
            using (Font lFont = new Font("Segoe UI", 9.5f, FontStyle.Bold))
            using (SolidBrush recBrush = new SolidBrush(Color.FromArgb(255, 23, 68)))
            using (SolidBrush noBrush  = new SolidBrush(Color.FromArgb(0, 176, 255)))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(30, 38, 50))) {
                float lx = (float)offX + 150;
                g.FillEllipse(recBrush, lx, sbY - 5, 12, 12);
                g.DrawString("mapry Plot (Hunting Record)", lFont, blk, lx + 16, sbY - 7);
                float lx2 = lx + 235;
                g.FillEllipse(noBrush, lx2, sbY - 5, 12, 12);
                g.DrawString("mapry Plot (No Record)", lFont, blk, lx2 + 16, sbY - 7);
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
}
'@

Add-Type -TypeDefinition $csharpMapry -ReferencedAssemblies System.Drawing

Write-Host "[1/3] Reading mapry plot GPS coordinates..." -ForegroundColor Cyan
$plots = [MapryOverlayHelper]::ReadGpsShapefiles($wsDir)
$plotsA = New-Object 'System.Collections.Generic.List[MapryPlotPt]'
$plotsB = New-Object 'System.Collections.Generic.List[MapryPlotPt]'
foreach ($p in $plots) {
    Write-Host ("  -> Plot {0}: X={1:F1}, Y={2:F1} (HasRecord={3})" -f $p.Name, $p.UtmX, $p.UtmY, $p.HasRecord) -ForegroundColor Gray
    if ($p.SiteId -eq 1) { $plotsA.Add($p) } else { $plotsB.Add($p) }
}

function Load-VoidCells {
    param([string]$CsvPath)
    $list = New-Object 'System.Collections.Generic.List[VoidCell]'
    foreach ($r in (Import-Csv $CsvPath)) {
        $c = New-Object VoidCell
        $c.X = [double]$r.Grid10m_Center_UTM_X
        $c.Y = [double]$r.Grid10m_Center_UTM_Y
        $c.Vol = [double]$r.Passable_Void_Vol_m3
        $list.Add($c)
    }
    return $list
}

Write-Host "[2/3] Loading pre-buffer P99-cleaned void grids..." -ForegroundColor Cyan
$cellsA = Load-VoidCells $siteACsv
$cellsB = Load-VoidCells $siteBCsv

$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$outPng = Join-Path $outDir "SiteA_vs_SiteB_with_mapry_plots_$stamp.png"
$ghPng  = Join-Path $wsDir "github\results\19_drone_p99_final\SiteA_vs_SiteB_with_mapry_plots.png"

Write-Host "[3/3] Rendering map with mapry plots..." -ForegroundColor Cyan
[MapryOverlayHelper]::RenderWithPlots(
    $cellsA, $plotsA, "Site A (HiOmi)", ("Pre-Buffer P99 Cleaned (n={0:N0}) + mapry Plots" -f $cellsA.Count),
    $cellsB, $plotsB, "Site B (HiOmi1)", ("Pre-Buffer P99 Cleaned (n={0:N0}) + mapry Plots" -f $cellsB.Count),
    $outPng, 2000.0
)

$ghDir = Split-Path $ghPng -Parent
if (Test-Path $ghDir) { Copy-Item $outPng $ghPng -Force }
Write-Host "Saved: $outPng" -ForegroundColor Green
