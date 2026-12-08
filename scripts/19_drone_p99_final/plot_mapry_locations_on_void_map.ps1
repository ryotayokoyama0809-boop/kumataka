# ==============================================================================
# Overlay All 8 mapry Plots (1-1..1-4, 2-1..2-4) on Pre-Buffer Void Map
# Uses exact GPS corner IDs (10001..41004) + JPR6 LAS header fallback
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

public class VoidCell2 {
    public double X, Y, Vol;
}

public class MapryPlotPt2 {
    public string Name;
    public double UtmX, UtmY;
    public List<PointF> PolyUtm = new List<PointF>();
    public bool HasRecord;
    public int SiteId;
    public string Source;
}

public static class MapryOverlayHelper2 {
    public static void LatLonToUtm53N(double latDeg, double lonDeg, out double easting, out double northing) {
        double a = 6378137.0, f = 1.0 / 298.257223563, k0 = 0.9996;
        double lon0 = 135.0 * Math.PI / 180.0;
        double lat = latDeg * Math.PI / 180.0, lon = lonDeg * Math.PI / 180.0;
        double e2 = f * (2.0 - f), ep2 = e2 / (1.0 - e2);
        double sinL = Math.Sin(lat), cosL = Math.Cos(lat), tanL = Math.Tan(lat);
        double N = a / Math.Sqrt(1.0 - e2 * sinL * sinL);
        double T = tanL * tanL, C = ep2 * cosL * cosL, A = (lon - lon0) * cosL;
        double c0 = 1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0;
        double c2 = 3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c4 = 15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c6 = 35.0 * e2 * e2 * e2 / 3072.0;
        double M = a * (c0 * lat - c2 * Math.Sin(2 * lat) + c4 * Math.Sin(4 * lat) - c6 * Math.Sin(6 * lat));
        easting = 500000.0 + k0 * N * (A + (1 - T + C) * A * A * A / 6.0 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * Math.Pow(A, 5) / 120.0);
        northing = k0 * (M + N * tanL * (A * A / 2.0 + (5 - T + 9 * C + 4 * C * C) * Math.Pow(A, 4) / 24.0 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * Math.Pow(A, 6) / 720.0));
    }

    public static void LatLonToJprZone6(double latDeg, double lonDeg, out double eastingX, out double northingY) {
        double a = 6378137.0, f = 1.0 / 298.257222101, m0 = 0.9999;
        double lat0 = 36.0 * Math.PI / 180.0, lon0 = 136.0 * Math.PI / 180.0;
        double lat = latDeg * Math.PI / 180.0, lon = lonDeg * Math.PI / 180.0;
        double e2 = f * (2.0 - f), ep2 = e2 / (1.0 - e2);
        double sinL = Math.Sin(lat), cosL = Math.Cos(lat), tanL = Math.Tan(lat);
        double N = a / Math.Sqrt(1.0 - e2 * sinL * sinL);
        double T = tanL * tanL, C = ep2 * cosL * cosL, A = (lon - lon0) * cosL;
        Func<double, double> calcM = (phi) => {
            double c0 = 1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0;
            double c2 = 3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0;
            double c4 = 15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0;
            double c6 = 35.0 * e2 * e2 * e2 / 3072.0;
            return a * (c0 * phi - c2 * Math.Sin(2 * phi) + c4 * Math.Sin(4 * phi) - c6 * Math.Sin(6 * phi));
        };
        double M = calcM(lat), M0 = calcM(lat0);
        eastingX = m0 * N * (A + (1 - T + C) * A * A * A / 6.0 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * Math.Pow(A, 5) / 120.0);
        northingY = m0 * (M - M0 + N * tanL * (A * A / 2.0 + (5 - T + 9 * C + 4 * C * C) * Math.Pow(A, 4) / 24.0 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * Math.Pow(A, 6) / 720.0));
    }

    public static void JprZone6ToUtm53N(double targetEastX, double targetNorthY, out double utmE, out double utmN) {
        // Exact numerical inversion of LatLonToJprZone6 (converges to < 1e-9 deg in 6 iterations)
        double lat = 35.15, lon = 136.35;
        for (int it = 0; it < 8; it++) {
            double ex, ny;
            LatLonToJprZone6(lat, lon, out ex, out ny);
            double dE = targetEastX - ex;
            double dN = targetNorthY - ny;
            lat += dN / 110940.0;
            lon += dE / (111320.0 * Math.Cos(lat * Math.PI / 180.0));
        }
        LatLonToUtm53N(lat, lon, out utmE, out utmN);
    }

    public static Dictionary<string, PointF> LoadAllGpsByCornerName(string rootDir) {
        var dict = new Dictionary<string, PointF>(StringComparer.OrdinalIgnoreCase);
        string[] shps = Directory.GetFiles(rootDir, "*.shp", SearchOption.AllDirectories);
        foreach (var shpPath in shps) {
            if (shpPath.ToLowerInvariant().Contains("\\github\\")) continue;
            string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
            if (!File.Exists(shpPath) || !File.Exists(dbfPath)) continue;

            var pts = new List<double[]>();
            using (var fs = new FileStream(shpPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs)) {
                fs.Seek(100, SeekOrigin.Begin);
                while (fs.Position + 8 <= fs.Length) {
                    byte[] rh = br.ReadBytes(8);
                    int lenW = (rh[4] << 24) | (rh[5] << 16) | (rh[6] << 8) | rh[7];
                    long nextPos = fs.Position + lenW * 2L;
                    if (lenW >= 10) {
                        int st = br.ReadInt32();
                        if (st == 1 || st == 11 || st == 21) {
                            double lon = br.ReadDouble(), lat = br.ReadDouble();
                            pts.Add(new[] { lat, lon });
                        } else pts.Add(new[] { 0.0, 0.0 });
                    }
                    if (nextPos <= fs.Position) break;
                    fs.Seek(nextPos, SeekOrigin.Begin);
                }
            }

            using (var fs = new FileStream(dbfPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs)) {
                fs.Seek(4, SeekOrigin.Begin);
                int nRec = br.ReadInt32();
                ushort hdrLen = br.ReadUInt16();
                ushort recLen = br.ReadUInt16();
                fs.Seek(32, SeekOrigin.Begin);
                int fOff = 1, nameOff = -1, nameLen = 0;
                while (fs.Position < hdrLen - 1) {
                    byte[] fd = br.ReadBytes(32);
                    if (fd[0] == 0x0D) break;
                    string fn = Encoding.ASCII.GetString(fd, 0, 11).TrimEnd('\0').Trim();
                    int flen = fd[16];
                    if (fn.Equals("name", StringComparison.OrdinalIgnoreCase)) { nameOff = fOff; nameLen = flen; }
                    fOff += flen;
                }
                fs.Seek(hdrLen, SeekOrigin.Begin);
                for (int i = 0; i < Math.Min(nRec, pts.Count); i++) {
                    byte[] rec = br.ReadBytes(recLen);
                    if (rec.Length == 0 || rec[0] == 0x2A) continue;
                    string nm = (nameOff >= 0) ? Encoding.UTF8.GetString(rec, nameOff, nameLen).Trim('\0', ' ') : "";
                    if (!string.IsNullOrEmpty(nm) && pts[i][0] > 20 && pts[i][0] < 50 && pts[i][1] > 120 && pts[i][1] < 160) {
                        double e, n;
                        LatLonToUtm53N(pts[i][0], pts[i][1], out e, out n);
                        dict[nm] = new PointF((float)e, (float)n);
                    }
                }
            }
        }
        return dict;
    }

    public static bool TryReadLasCenterUtm53N(string lasPath, out double utmE, out double utmN, List<PointF> boxPoly) {
        utmE = 0; utmN = 0;
        if (!File.Exists(lasPath)) return false;
        using (var fs = new FileStream(lasPath, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var br = new BinaryReader(fs)) {
            if (fs.Length < 227) return false;
            fs.Seek(179, SeekOrigin.Begin);
            double maxX = br.ReadDouble(), minX = br.ReadDouble();
            double maxY = br.ReadDouble(), minY = br.ReadDouble();
            // Check whether JPR6 (|X| < 150000, |Y| < 300000) or already UTM53N
            if (Math.Abs(minX) < 150000 && Math.Abs(minY) < 300000) {
                JprZone6ToUtm53N(0.5 * (minX + maxX), 0.5 * (minY + maxY), out utmE, out utmN);
                double x1, y1, x2, y2, x3, y3, x4, y4;
                JprZone6ToUtm53N(minX, minY, out x1, out y1);
                JprZone6ToUtm53N(maxX, minY, out x2, out y2);
                JprZone6ToUtm53N(maxX, maxY, out x3, out y3);
                JprZone6ToUtm53N(minX, maxY, out x4, out y4);
                boxPoly.Add(new PointF((float)x1, (float)y1));
                boxPoly.Add(new PointF((float)x2, (float)y2));
                boxPoly.Add(new PointF((float)x3, (float)y3));
                boxPoly.Add(new PointF((float)x4, (float)y4));
                return true;
            } else if (minX > 500000 && minX < 700000) {
                utmE = 0.5 * (minX + maxX);
                utmN = 0.5 * (minY + maxY);
                return true;
            }
        }
        return false;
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

    public static void RenderWithPlots(List<VoidCell2> cellsA, List<MapryPlotPt2> plotsA, string titleA, string subA,
                                       List<VoidCell2> cellsB, List<MapryPlotPt2> plotsB, string titleB, string subB,
                                       string outPath, double capVol) {
        int subW = 900, subH = 920;
        int totalW = 1880, totalH = 1020;
        using (Bitmap bmp = new Bitmap(totalW, totalH))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.White);
            using (Font f = new Font("Segoe UI", 16f, FontStyle.Bold))
            using (SolidBrush br = new SolidBrush(Color.FromArgb(25, 30, 40))) {
                g.DrawString("Pre-Buffer P99 Cleaned Void Volume + All 8 mapry Plots (Red = Record, Cyan = No Record)", f, br, 30, 14);
            }
            using (Bitmap bA = BuildPanel(cellsA, plotsA, titleA, subA, capVol, subW, subH))
            using (Bitmap bB = BuildPanel(cellsB, plotsB, titleB, subB, capVol, subW, subH)) {
                g.DrawImage(bA, 20, 55);
                g.DrawImage(bB, 940, 55);
            }
            bmp.Save(outPath, ImageFormat.Png);
        }
    }

    private static Bitmap BuildPanel(List<VoidCell2> cells, List<MapryPlotPt2> plots, string title, string subtitle, double capVol, int W, int H) {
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
            double cellMinX = minX, cellMaxX = maxX, cellMinY = minY, cellMaxY = maxY;
            minX -= 25; maxX += 25; minY -= 25; maxY += 25;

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

            // Draw all mapry plots (polygon + marker + non-overlapping label)
            using (Font pFont = new Font("Segoe UI", 10f, FontStyle.Bold))
            using (Pen wPen = new Pen(Color.White, 3.0f))
            using (Pen recPolyPen = new Pen(Color.FromArgb(255, 23, 68), 2.2f))
            using (Pen noPolyPen  = new Pen(Color.FromArgb(0, 176, 255), 2.2f))
            using (Pen kPen = new Pen(Color.Black, 1.3f))
            using (SolidBrush recBrush = new SolidBrush(Color.FromArgb(255, 23, 68)))
            using (SolidBrush noBrush  = new SolidBrush(Color.FromArgb(0, 150, 235))) {
                List<RectangleF> placedLabels = new List<RectangleF>();

                List<string> outOfBounds = new List<string>();
                foreach (var p in plots) {
                    if (p.UtmX < minX || p.UtmX > maxX || p.UtmY < minY || p.UtmY > maxY) {
                        outOfBounds.Add(string.Format("{0}({1})", p.Name, p.HasRecord ? "有" : "無"));
                        continue;
                    }
                    if (p.PolyUtm.Count >= 3) {
                        PointF[] scrPoly = new PointF[p.PolyUtm.Count];
                        for (int i = 0; i < p.PolyUtm.Count; i++) {
                            scrPoly[i] = new PointF(
                                (float)(offX + (p.PolyUtm[i].X - minX) * scale),
                                (float)(offY + (maxY - p.PolyUtm[i].Y) * scale));
                        }
                        g.DrawPolygon(wPen, scrPoly);
                        g.DrawPolygon(p.HasRecord ? recPolyPen : noPolyPen, scrPoly);
                    }

                    float px = (float)(offX + (p.UtmX - minX) * scale);
                    float py = (float)(offY + (maxY - p.UtmY) * scale);
                    float r = 7.5f;
                    SolidBrush br = p.HasRecord ? recBrush : noBrush;
                    g.FillEllipse(br, px - r, py - r, r * 2, r * 2);
                    g.DrawEllipse(wPen, px - r, py - r, r * 2, r * 2);
                    g.DrawEllipse(kPen, px - r - 1, py - r - 1, r * 2 + 2, r * 2 + 2);

                    string lbl = p.Name + (p.HasRecord ? " (記録有)" : " (記録無)");
                    SizeF sz = g.MeasureString(lbl, pFont);
                    float[] tryOffsetsX = { 12f, 12f, 12f, -sz.Width - 12f, -sz.Width - 12f, -sz.Width / 2f, -sz.Width / 2f };
                    float[] tryOffsetsY = { -sz.Height / 2f, -sz.Height - 4f, 6f, -sz.Height / 2f, -sz.Height - 4f, -sz.Height - 12f, 12f };
                    RectangleF chosen = new RectangleF(px + 12f, py - sz.Height / 2f, sz.Width + 4, sz.Height + 2);
                    for (int k = 0; k < tryOffsetsX.Length; k++) {
                        RectangleF cand = new RectangleF(px + tryOffsetsX[k] - 2, py + tryOffsetsY[k] - 1, sz.Width + 4, sz.Height + 2);
                        bool hit = false;
                        foreach (var pl in placedLabels) {
                            if (cand.IntersectsWith(pl)) { hit = true; break; }
                        }
                        if (!hit) { chosen = cand; break; }
                    }
                    placedLabels.Add(chosen);

                    using (SolidBrush bg = new SolidBrush(Color.FromArgb(235, 255, 255, 255)))
                    using (Pen bd = new Pen(p.HasRecord ? Color.FromArgb(255, 23, 68) : Color.FromArgb(0, 150, 235), 1.2f)) {
                        g.FillRectangle(bg, chosen);
                        g.DrawRectangle(bd, chosen.X, chosen.Y, chosen.Width, chosen.Height);
                    }
                    g.DrawLine(kPen, px, py, chosen.X + (chosen.X > px ? 0 : chosen.Width), chosen.Y + chosen.Height / 2f);
                    g.DrawString(lbl, pFont, br, chosen.X + 2, chosen.Y + 1);
                }
                if (outOfBounds.Count > 0) {
                    using (Font obFont = new Font("Meiryo UI", 9f, FontStyle.Bold))
                    using (SolidBrush obBg = new SolidBrush(Color.FromArgb(235, 255, 248, 225)))
                    using (SolidBrush obTxt = new SolidBrush(Color.FromArgb(160, 70, 0))) {
                        string msg = "UAV範囲外プロット: " + string.Join(", ", outOfBounds.ToArray());
                        SizeF msz = g.MeasureString(msg, obFont);
                        g.FillRectangle(obBg, (float)offX + 8, (float)offY + 8, msz.Width + 10, msz.Height + 6);
                        g.DrawString(msg, obFont, obTxt, (float)offX + 13, (float)offY + 11);
                    }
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

            using (Font lFont = new Font("Meiryo UI", 9.5f, FontStyle.Bold))
            using (SolidBrush recBrush = new SolidBrush(Color.FromArgb(255, 23, 68)))
            using (SolidBrush noBrush  = new SolidBrush(Color.FromArgb(0, 150, 235)))
            using (SolidBrush blk = new SolidBrush(Color.FromArgb(30, 38, 50))) {
                float lx = (float)offX + 150;
                g.FillEllipse(recBrush, lx, sbY - 5, 12, 12);
                g.DrawString("mapry プロット（狩り記録あり）", lFont, blk, lx + 16, sbY - 7);
                float lx2 = lx + 250;
                g.FillEllipse(noBrush, lx2, sbY - 5, 12, 12);
                g.DrawString("mapry プロット（狩り記録なし）", lFont, blk, lx2 + 16, sbY - 7);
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

Write-Host "[1/3] Resolving all 8 mapry plots (GPS corner IDs + JPR6 LAS fallback)..." -ForegroundColor Cyan
$gpsDict = [MapryOverlayHelper2]::LoadAllGpsByCornerName($wsDir)
Write-Host ("  -> Loaded {0} named GPS points from shapefiles." -f $gpsDict.Count) -ForegroundColor Gray

$plotSpecs = @(
    @{ Id = "1-1"; Site = 1; HasRec = $true;  Corners = @("10001","10002","10003","10004"); Las = "1-1sumicutfinal.las" },
    @{ Id = "1-2"; Site = 1; HasRec = $false; Corners = @("20001","20002","20003","20004"); Las = "1-2sumicutfinal.las" },
    @{ Id = "1-3"; Site = 1; HasRec = $true;  Corners = @("30001","30002","30003","30004"); Las = "1-3sumicutfinal.las" },
    @{ Id = "1-4"; Site = 1; HasRec = $true;  Corners = @("40001","40002","40003","40004"); Las = "1-4sumicutfinal.las" },
    @{ Id = "2-1"; Site = 2; HasRec = $true;  Corners = @("11001","11002","11003","11004"); Las = "2-1-2sumicutfinal.las" },
    @{ Id = "2-2"; Site = 2; HasRec = $false; Corners = @("21001","21002","21003","21004"); Las = "2-2sumicutfinal.las" },
    @{ Id = "2-3"; Site = 2; HasRec = $false; Corners = @("31001","31002","31003","31004"); Las = "2-3sumicutfinal.las" },
    @{ Id = "2-4"; Site = 2; HasRec = $true;  Corners = @("41001","41002","41003","41004"); Las = "2-4sumicutfinal.las" }
)

$plotsA = New-Object 'System.Collections.Generic.List[MapryPlotPt2]'
$plotsB = New-Object 'System.Collections.Generic.List[MapryPlotPt2]'

foreach ($sp in $plotSpecs) {
    $pt = New-Object MapryPlotPt2
    $pt.Name = $sp.Id
    $pt.SiteId = $sp.Site
    $pt.HasRecord = $sp.HasRec

    $matchedCorners = @()
    foreach ($cid in $sp.Corners) {
        if ($gpsDict.ContainsKey($cid)) { $matchedCorners += $gpsDict[$cid] }
    }

    if ($matchedCorners.Count -ge 1) {
        $sx = 0.0; $sy = 0.0
        foreach ($mc in $matchedCorners) {
            $sx += $mc.X; $sy += $mc.Y
            $pt.PolyUtm.Add($mc)
        }
        $pt.UtmX = $sx / $matchedCorners.Count
        $pt.UtmY = $sy / $matchedCorners.Count
        $pt.Source = "GPS($($matchedCorners.Count) corners)"
    } else {
        # Fallback: search for the raw mapry LAS file in workspace
        $lasPath = Join-Path $wsDir $sp.Las
        if (-not (Test-Path $lasPath)) {
            $found = Get-ChildItem -Path $wsDir -Filter $sp.Las -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $lasPath = $found.FullName }
        }
        $ue = 0.0; $un = 0.0
        if ([MapryOverlayHelper2]::TryReadLasCenterUtm53N($lasPath, [ref]$ue, [ref]$un, $pt.PolyUtm)) {
            $pt.UtmX = $ue; $pt.UtmY = $un
            $pt.Source = "LAS_JPR6($($sp.Las))"
        }
    }

    if ($pt.UtmX -gt 0) {
        Write-Host ("  -> Plot {0}: UTM_X={1:F1}, UTM_Y={2:F1} [{3}] (Record={4})" -f $pt.Name, $pt.UtmX, $pt.UtmY, $pt.Source, $pt.HasRecord) -ForegroundColor Green
        if ($pt.SiteId -eq 1) { $plotsA.Add($pt) } else { $plotsB.Add($pt) }
    } else {
        Write-Host ("  [WARN] Plot {0} coordinates not found!" -f $pt.Name) -ForegroundColor Yellow
    }
}

function Load-VoidCells2 {
    param([string]$CsvPath)
    $list = New-Object 'System.Collections.Generic.List[VoidCell2]'
    foreach ($r in (Import-Csv $CsvPath)) {
        $c = New-Object VoidCell2
        $c.X = [double]$r.Grid10m_Center_UTM_X
        $c.Y = [double]$r.Grid10m_Center_UTM_Y
        $c.Vol = [double]$r.Passable_Void_Vol_m3
        $list.Add($c)
    }
    return $list
}

Write-Host "[2/3] Loading pre-buffer P99-cleaned void grids..." -ForegroundColor Cyan
$cellsA = Load-VoidCells2 $siteACsv
$cellsB = Load-VoidCells2 $siteBCsv

$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$outPng = Join-Path $outDir "SiteA_vs_SiteB_with_mapry_plots_$stamp.png"
$ghPng  = Join-Path $wsDir "github\results\19_drone_p99_final\SiteA_vs_SiteB_with_mapry_plots.png"

Write-Host "[3/3] Rendering map with all 8 mapry plots..." -ForegroundColor Cyan
[MapryOverlayHelper2]::RenderWithPlots(
    $cellsA, $plotsA, "Site A (HiOmi)", ("Pre-Buffer P99 Cleaned (n={0:N0}) + {1} mapry Plots" -f $cellsA.Count, $plotsA.Count),
    $cellsB, $plotsB, "Site B (HiOmi1)", ("Pre-Buffer P99 Cleaned (n={0:N0}) + {1} mapry Plots" -f $cellsB.Count, $plotsB.Count),
    $outPng, 2000.0
)

$ghDir = Split-Path $ghPng -Parent
if (Test-Path $ghDir) { Copy-Item $outPng $ghPng -Force }
Write-Host "Saved: $outPng" -ForegroundColor Green
