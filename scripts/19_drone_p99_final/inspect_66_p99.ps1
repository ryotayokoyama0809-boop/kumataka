# ==============================================================================
# Top 1% (P99: 66 Cells = Site A 44 + Site B 22) Objective Checklist Inspector
# ==============================================================================
$ErrorActionPreference = "Stop"

$scriptDir    = $PSScriptRoot
$workspaceDir = Split-Path $scriptDir -Parent
$dataBaseDir  = $workspaceDir
if (-not (Test-Path (Join-Path $dataBaseDir "drone_void_4x4x2_full"))) {
    if (Test-Path "D:\shigatyousa\antigravity\drone_void_4x4x2_full") {
        $dataBaseDir = "D:\shigatyousa\antigravity"
    }
}

$fullDir     = Join-Path $dataBaseDir "drone_void_4x4x2_full"
$siteACsv    = Join-Path $fullDir "HiOmi_SiteA_10m_grid_map.csv"
$siteBCsv    = Join-Path $fullDir "HiOmi1_SiteB_10m_grid_map.csv"

$siteALasDir = Join-Path $dataBaseDir "HiOmi\lidars\terra_las_1_4"
$siteBLasDir = Join-Path $dataBaseDir "HiOmi1\lidars\terra_las_1_4"

$previewDir  = Join-Path $scriptDir "previews"
$croppedDir  = Join-Path $scriptDir "cropped_las"
$metaCsv     = Join-Path $scriptDir "66_p99_metadata.csv"
$classCsv    = Join-Path $scriptDir "66_p99_classification.csv"
$summaryTxt  = Join-Path $scriptDir "66_p99_summary.txt"

New-Item -ItemType Directory -Force -Path $previewDir | Out-Null
New-Item -ItemType Directory -Force -Path $croppedDir | Out-Null

# ------------------------------------------------------------------------------
# 1. Load Top 1% (P99) Cells: Site A Top 44 + Site B Top 22 = 66 Cells
# ------------------------------------------------------------------------------
Write-Host "[1/3] Loading Top 1% (P99) cells: Site A Top 44 + Site B Top 22 = 66 cells..." -ForegroundColor Cyan

function Load-TopNOutliers {
    param(
        [string]$CsvPath,
        [string]$SiteName,
        [int]$TopN
    )
    $rows = Import-Csv $CsvPath
    $coordSet = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($r in $rows) {
        $kx = [Math]::Round([double]$r.Grid10m_Center_UTM_X, 1)
        $ky = [Math]::Round([double]$r.Grid10m_Center_UTM_Y, 1)
        [void]$coordSet.Add("$kx,$ky")
    }

    $sorted = $rows | Sort-Object { [double]$_.Passable_Void_Vol_m3 } -Descending | Select-Object -First $TopN
    $outliers = @()
    foreach ($r in $sorted) {
        $vol = [double]$r.Passable_Void_Vol_m3
        $cx  = [Math]::Round([double]$r.Grid10m_Center_UTM_X, 1)
        $cy  = [Math]::Round([double]$r.Grid10m_Center_UTM_Y, 1)

        $minEdgeDist = 999.0
        for ($ring = 1; $ring -le 20; $ring++) {
            $foundMissing = $false
            for ($dx = -$ring; $dx -le $ring; $dx++) {
                for ($dy = -$ring; $dy -le $ring; $dy++) {
                    if ([Math]::Abs($dx) -ne $ring -and [Math]::Abs($dy) -ne $ring) { continue }
                    $nx = [Math]::Round($cx + $dx * 10.0, 1)
                    $ny = [Math]::Round($cy + $dy * 10.0, 1)
                    if (-not $coordSet.Contains("$nx,$ny")) {
                        $d = [Math]::Sqrt($dx * $dx + $dy * $dy) * 10.0
                        if ($d -lt $minEdgeDist) { $minEdgeDist = $d }
                        $foundMissing = $true
                    }
                }
            }
            if ($foundMissing -and ($ring * 10.0) -ge $minEdgeDist) { break }
        }

        $outliers += [PSCustomObject]@{
            Rank         = 0
            Site         = $SiteName
            UTM_X        = [double]$r.Grid10m_Center_UTM_X
            UTM_Y        = [double]$r.Grid10m_Center_UTM_Y
            Air_Vol_m3   = [double]$r.Air_Vol_m3
            Void_Vol_m3  = $vol
            Void_Pct     = [double]$r.Passable_Void_Pct
            Mean_H_m     = [double]$r.Mean_CanopyH_m
            Edge_Dist_m  = [Math]::Round($minEdgeDist, 1)
            Tiles        = ""
            PointCount   = 0
            PreviewPath  = ""
            LasPath      = ""
        }
    }
    return $outliers
}

$outliersA = Load-TopNOutliers -CsvPath $siteACsv -SiteName "SiteA_HiOmi"  -TopN 44
$outliersB = Load-TopNOutliers -CsvPath $siteBCsv -SiteName "SiteB_HiOmi1" -TopN 22

$allOutliers = @($outliersA + $outliersB) | Sort-Object -Property Void_Vol_m3 -Descending
for ($i = 0; $i -lt $allOutliers.Count; $i++) {
    $allOutliers[$i].Rank = $i + 1
    $tag = ("Rank{0:D2}_{1}_Vol{2}" -f ($i + 1), $allOutliers[$i].Site, [Math]::Round($allOutliers[$i].Void_Vol_m3))
    $allOutliers[$i].PreviewPath = Join-Path $previewDir ($tag + ".png")
    $allOutliers[$i].LasPath     = Join-Path $croppedDir ($tag + ".las")
}

$minVolA = ($outliersA | Measure-Object -Property Void_Vol_m3 -Minimum).Minimum
$minVolB = ($outliersB | Measure-Object -Property Void_Vol_m3 -Minimum).Minimum
Write-Host ("  -> Loaded {0} cells (Site A: {1} [>= {2:F1} m3], Site B: {3} [>= {4:F1} m3])" -f $allOutliers.Count, $outliersA.Count, $minVolA, $outliersB.Count, $minVolB) -ForegroundColor Green

# ------------------------------------------------------------------------------
# 2. C# Fast 1-Pass LAS Extractor & 3-Panel Preview Renderer
# ------------------------------------------------------------------------------
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$csharpCode = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Text;

public class LasCellTarget66 {
    public int Rank;
    public string Site;
    public double Cx;
    public double Cy;
    public double VoidVol;
    public double VoidPct;
    public double MeanH;
    public double EdgeDist;
    public string PreviewPath;
    public string LasPath;
    public List<string> MatchedTiles = new List<string>();
    public List<double> Xs = new List<double>();
    public List<double> Ys = new List<double>();
    public List<double> Zs = new List<double>();
    public List<byte> Rs = new List<byte>();
    public List<byte> Gs = new List<byte>();
    public List<byte> Bs = new List<byte>();

    public const int WideSize = 320;
    public double[] WideMaxZ;
    public int[] WideRgb;

    public LasCellTarget66() {
        WideMaxZ = new double[WideSize * WideSize];
        WideRgb  = new int[WideSize * WideSize];
        for (int i = 0; i < WideSize * WideSize; i++) {
            WideMaxZ[i] = double.MinValue;
            WideRgb[i]  = -1;
        }
    }
}

public static class LasInspectorHelper66 {
    public static void ProcessSiteLas(string lasDir, List<LasCellTarget66> targets) {
        if (!Directory.Exists(lasDir) || targets.Count == 0) return;
        string[] files = Directory.GetFiles(lasDir, "*.las");
        Array.Sort(files);

        byte[] buf = new byte[1024 * 1024];

        foreach (string fpath in files) {
            string fname = Path.GetFileName(fpath);
            string low = fname.ToLowerInvariant();
            if (low.Contains("_cnoise") || low.Contains("town") || low.Contains("cut")) continue;

            using (FileStream fs = new FileStream(fpath, FileMode.Open, FileAccess.Read, FileShare.Read, 65536))
            using (BinaryReader br = new BinaryReader(fs)) {
                if (fs.Length < 227) continue;

                fs.Seek(24, SeekOrigin.Begin);
                byte vm = br.ReadByte();
                byte vn = br.ReadByte();

                fs.Seek(96, SeekOrigin.Begin);
                uint off = br.ReadUInt32();

                fs.Seek(104, SeekOrigin.Begin);
                byte fmt = (byte)(br.ReadByte() & 0x3F);
                ushort rlen = br.ReadUInt16();
                uint npts32 = br.ReadUInt32();
                ulong npts = npts32;
                if (vm == 1 && vn >= 4 && npts == 0 && fs.Length >= 255) {
                    fs.Seek(247, SeekOrigin.Begin);
                    npts = br.ReadUInt64();
                }

                fs.Seek(131, SeekOrigin.Begin);
                double xs = br.ReadDouble();
                double ys = br.ReadDouble();
                double zs = br.ReadDouble();
                double xo = br.ReadDouble();
                double yo = br.ReadDouble();
                double zo = br.ReadDouble();

                fs.Seek(179, SeekOrigin.Begin);
                double maxX = br.ReadDouble();
                double minX = br.ReadDouble();
                double maxY = br.ReadDouble();
                double minY = br.ReadDouble();

                List<LasCellTarget66> hits = new List<LasCellTarget66>();
                foreach (var t in targets) {
                    if (maxX >= (t.Cx - 60.0) && minX <= (t.Cx + 60.0) &&
                        maxY >= (t.Cy - 60.0) && minY <= (t.Cy + 60.0)) {
                        hits.Add(t);
                        if (maxX >= (t.Cx - 15.0) && minX <= (t.Cx + 15.0) &&
                            maxY >= (t.Cy - 15.0) && minY <= (t.Cy + 15.0)) {
                            if (!t.MatchedTiles.Contains(fname)) t.MatchedTiles.Add(fname);
                        }
                    }
                }
                if (hits.Count == 0) continue;

                int rgbOff = -1;
                if (fmt == 2 && rlen >= 26) rgbOff = 20;
                else if ((fmt == 3 || fmt == 5) && rlen >= 34) rgbOff = 28;
                else if ((fmt == 7 || fmt == 8 || fmt == 10) && rlen >= 36) rgbOff = 30;
                else if (rlen >= 26) rgbOff = rlen - 6;

                fs.Seek(off, SeekOrigin.Begin);
                ulong remaining = npts;
                int batchPts = buf.Length / rlen;
                if (batchPts < 1) batchPts = 1;

                while (remaining > 0) {
                    int toRead = (int)Math.Min((ulong)batchPts, remaining);
                    int bytesNeeded = toRead * rlen;
                    int bytesRead = 0;
                    while (bytesRead < bytesNeeded) {
                        int n = fs.Read(buf, bytesRead, bytesNeeded - bytesRead);
                        if (n <= 0) break;
                        bytesRead += n;
                    }
                    int actualPts = bytesRead / rlen;
                    if (actualPts == 0) break;
                    remaining -= (ulong)actualPts;

                    for (int i = 0; i < actualPts; i++) {
                        int p = i * rlen;
                        int xi = BitConverter.ToInt32(buf, p);
                        int yi = BitConverter.ToInt32(buf, p + 4);
                        double x = xi * xs + xo;
                        double y = yi * ys + yo;

                        for (int h = 0; h < hits.Count; h++) {
                            LasCellTarget66 t = hits[h];
                            if (x >= t.Cx - 60.0 && x <= t.Cx + 60.0 &&
                                y >= t.Cy - 60.0 && y <= t.Cy + 60.0) {
                                int zi = BitConverter.ToInt32(buf, p + 8);
                                double z = zi * zs + zo;
                                byte r = 128, g = 180, b = 128;
                                if (rgbOff >= 0) {
                                    ushort r16 = BitConverter.ToUInt16(buf, p + rgbOff);
                                    ushort g16 = BitConverter.ToUInt16(buf, p + rgbOff + 2);
                                    ushort b16 = BitConverter.ToUInt16(buf, p + rgbOff + 4);
                                    if (r16 > 255 || g16 > 255 || b16 > 255) {
                                        r = (byte)(r16 >> 8);
                                        g = (byte)(g16 >> 8);
                                        b = (byte)(b16 >> 8);
                                    } else {
                                        r = (byte)r16;
                                        g = (byte)g16;
                                        b = (byte)b16;
                                    }
                                }

                                int wx = (int)((x - (t.Cx - 60.0)) / 120.0 * (LasCellTarget66.WideSize - 1));
                                int wy = (int)(((t.Cy + 60.0) - y) / 120.0 * (LasCellTarget66.WideSize - 1));
                                int rgbPacked = (r << 16) | (g << 8) | b;
                                for (int dx = 0; dx <= 1; dx++) {
                                    for (int dy = 0; dy <= 1; dy++) {
                                        int qx = wx + dx, qy = wy + dy;
                                        if (qx >= 0 && qx < LasCellTarget66.WideSize && qy >= 0 && qy < LasCellTarget66.WideSize) {
                                            int idx = qy * LasCellTarget66.WideSize + qx;
                                            if (z >= t.WideMaxZ[idx]) {
                                                t.WideMaxZ[idx] = z;
                                                t.WideRgb[idx] = rgbPacked;
                                            }
                                        }
                                    }
                                }

                                if (x >= t.Cx - 15.0 && x <= t.Cx + 15.0 &&
                                    y >= t.Cy - 15.0 && y <= t.Cy + 15.0) {
                                    t.Xs.Add(x);
                                    t.Ys.Add(y);
                                    t.Zs.Add(z);
                                    t.Rs.Add(r);
                                    t.Gs.Add(g);
                                    t.Bs.Add(b);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    public static void WriteCroppedLas(LasCellTarget66 t) {
        int n = t.Xs.Count;
        if (n == 0) return;

        double minX = double.MaxValue, maxX = double.MinValue;
        double minY = double.MaxValue, maxY = double.MinValue;
        double minZ = double.MaxValue, maxZ = double.MinValue;
        for (int i = 0; i < n; i++) {
            if (t.Xs[i] < minX) minX = t.Xs[i];
            if (t.Xs[i] > maxX) maxX = t.Xs[i];
            if (t.Ys[i] < minY) minY = t.Ys[i];
            if (t.Ys[i] > maxY) maxY = t.Ys[i];
            if (t.Zs[i] < minZ) minZ = t.Zs[i];
            if (t.Zs[i] > maxZ) maxZ = t.Zs[i];
        }

        using (FileStream fs = new FileStream(t.LasPath, FileMode.Create, FileAccess.Write))
        using (BinaryWriter bw = new BinaryWriter(fs)) {
            byte[] header = new byte[227];
            header[0] = (byte)'L'; header[1] = (byte)'A'; header[2] = (byte)'S'; header[3] = (byte)'F';
            header[24] = 1; header[25] = 2;
            byte[] gen = Encoding.ASCII.GetBytes("Antigravity66P99Inspector");
            Array.Copy(gen, 0, header, 58, Math.Min(gen.Length, 32));
            header[94] = 227;
            BitConverter.GetBytes((uint)227).CopyTo(header, 96);
            header[104] = 2;
            BitConverter.GetBytes((ushort)26).CopyTo(header, 105);
            BitConverter.GetBytes((uint)n).CopyTo(header, 107);
            BitConverter.GetBytes((uint)n).CopyTo(header, 111);
            BitConverter.GetBytes(0.001).CopyTo(header, 131);
            BitConverter.GetBytes(0.001).CopyTo(header, 139);
            BitConverter.GetBytes(0.001).CopyTo(header, 147);
            BitConverter.GetBytes(t.Cx).CopyTo(header, 155);
            BitConverter.GetBytes(t.Cy).CopyTo(header, 163);
            BitConverter.GetBytes(0.0).CopyTo(header, 171);
            BitConverter.GetBytes(maxX).CopyTo(header, 179);
            BitConverter.GetBytes(minX).CopyTo(header, 187);
            BitConverter.GetBytes(maxY).CopyTo(header, 195);
            BitConverter.GetBytes(minY).CopyTo(header, 203);
            BitConverter.GetBytes(maxZ).CopyTo(header, 211);
            BitConverter.GetBytes(minZ).CopyTo(header, 219);
            bw.Write(header);

            byte[] rec = new byte[26];
            for (int i = 0; i < n; i++) {
                int xi = (int)Math.Round((t.Xs[i] - t.Cx) / 0.001);
                int yi = (int)Math.Round((t.Ys[i] - t.Cy) / 0.001);
                int zi = (int)Math.Round(t.Zs[i] / 0.001);
                BitConverter.GetBytes(xi).CopyTo(rec, 0);
                BitConverter.GetBytes(yi).CopyTo(rec, 4);
                BitConverter.GetBytes(zi).CopyTo(rec, 8);
                rec[14] = 1;
                BitConverter.GetBytes((ushort)(t.Rs[i] << 8)).CopyTo(rec, 20);
                BitConverter.GetBytes((ushort)(t.Gs[i] << 8)).CopyTo(rec, 22);
                BitConverter.GetBytes((ushort)(t.Bs[i] << 8)).CopyTo(rec, 24);
                bw.Write(rec);
            }
        }
    }

    public static void RenderPreview(LasCellTarget66 t) {
        int W = 1080, H = 395;
        int panelSize = 320;
        int wideX = 25, midX = 380, rightX = 735;
        int topY = 42;

        using (Bitmap bmp = new Bitmap(W, H))
        using (Graphics g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.FromArgb(20, 24, 32));

            bool hasRgb = false;
            for (int i = 0; i < Math.Min(t.Rs.Count, 500); i++) {
                if (t.Rs[i] > 5 || t.Gs[i] > 5 || t.Bs[i] > 5) { hasRgb = true; break; }
            }

            double zMin = double.MaxValue, zMax = double.MinValue;
            int innerCount = 0;
            for (int i = 0; i < t.Xs.Count; i++) {
                if (t.Xs[i] >= t.Cx - 5.0 && t.Xs[i] <= t.Cx + 5.0 &&
                    t.Ys[i] >= t.Cy - 5.0 && t.Ys[i] <= t.Cy + 5.0) {
                    if (t.Zs[i] < zMin) zMin = t.Zs[i];
                    if (t.Zs[i] > zMax) zMax = t.Zs[i];
                    innerCount++;
                }
            }
            if (innerCount == 0) {
                for (int i = 0; i < t.Zs.Count; i++) {
                    if (t.Zs[i] < zMin) zMin = t.Zs[i];
                    if (t.Zs[i] > zMax) zMax = t.Zs[i];
                }
            }
            if (zMin > zMax) { zMin = 0; zMax = 30; }
            double zSpan = Math.Max(5.0, zMax - zMin);

            using (Bitmap wideBmp = new Bitmap(panelSize, panelSize)) {
                for (int wy = 0; wy < panelSize; wy++) {
                    for (int wx = 0; wx < panelSize; wx++) {
                        int idx = wy * panelSize + wx;
                        int packed = t.WideRgb[idx];
                        if (packed < 0) {
                            wideBmp.SetPixel(wx, wy, Color.FromArgb(30, 34, 44));
                        } else if (hasRgb) {
                            wideBmp.SetPixel(wx, wy, Color.FromArgb((packed >> 16) & 0xFF, (packed >> 8) & 0xFF, packed & 0xFF));
                        } else {
                            double frac = Math.Max(0, Math.Min(1, (t.WideMaxZ[idx] - zMin) / zSpan));
                            wideBmp.SetPixel(wx, wy, Color.FromArgb((int)(255 * frac), (int)(180 * (1 - Math.Abs(frac - 0.5) * 2) + 75), (int)(255 * (1 - frac))));
                        }
                    }
                }
                g.DrawImage(wideBmp, wideX, topY);
            }

            int zBoxStart = (int)(45.0 / 120.0 * panelSize);
            int zBoxLen   = (int)(30.0 / 120.0 * panelSize);
            using (Pen cyanPen = new Pen(Color.FromArgb(0, 220, 255), 1.5f) { DashStyle = DashStyle.Dash }) {
                g.DrawRectangle(cyanPen, wideX + zBoxStart, topY + zBoxStart, zBoxLen, zBoxLen);
            }

            int wBoxStart = (int)(55.0 / 120.0 * panelSize);
            int wBoxLen   = (int)(10.0 / 120.0 * panelSize);
            using (Pen yellowPen = new Pen(Color.FromArgb(255, 220, 0), 2.5f)) {
                g.DrawRectangle(yellowPen, wideX + wBoxStart, topY + wBoxStart, wBoxLen, wBoxLen);
            }

            int sbLen = (int)(30.0 / 120.0 * panelSize);
            using (Pen sbPen = new Pen(Color.White, 2.5f))
            using (Font sbFont = new Font("Segoe UI", 8f, FontStyle.Bold))
            using (SolidBrush sbBrush = new SolidBrush(Color.White)) {
                g.DrawLine(sbPen, wideX + 12, topY + panelSize - 14, wideX + 12 + sbLen, topY + panelSize - 14);
                g.DrawString("30m", sbFont, sbBrush, wideX + 12 + sbLen / 2 - 12, topY + panelSize - 30);
            }

            using (Bitmap topBmp = new Bitmap(panelSize, panelSize)) {
                double[,] maxZGrid = new double[panelSize, panelSize];
                for (int ix = 0; ix < panelSize; ix++)
                    for (int iy = 0; iy < panelSize; iy++)
                        maxZGrid[ix, iy] = double.MinValue;

                using (Graphics tg = Graphics.FromImage(topBmp)) {
                    tg.Clear(Color.FromArgb(30, 34, 44));
                }

                for (int i = 0; i < t.Xs.Count; i++) {
                    int px = (int)((t.Xs[i] - (t.Cx - 15.0)) / 30.0 * (panelSize - 1));
                    int py = (int)(((t.Cy + 15.0) - t.Ys[i]) / 30.0 * (panelSize - 1));
                    if (px < 0 || px >= panelSize || py < 0 || py >= panelSize) continue;

                    Color col;
                    if (hasRgb) {
                        col = Color.FromArgb(t.Rs[i], t.Gs[i], t.Bs[i]);
                    } else {
                        double frac = Math.Max(0, Math.Min(1, (t.Zs[i] - zMin) / zSpan));
                        col = Color.FromArgb((int)(255 * frac), (int)(180 * (1 - Math.Abs(frac - 0.5) * 2) + 75), (int)(255 * (1 - frac)));
                    }

                    for (int dx = 0; dx <= 1; dx++) {
                        for (int dy = 0; dy <= 1; dy++) {
                            int qx = px + dx, qy = py + dy;
                            if (qx < panelSize && qy < panelSize && t.Zs[i] >= maxZGrid[qx, qy]) {
                                maxZGrid[qx, qy] = t.Zs[i];
                                topBmp.SetPixel(qx, qy, col);
                            }
                        }
                    }
                }
                g.DrawImage(topBmp, midX, topY);
            }

            using (Pen gridPen = new Pen(Color.FromArgb(65, 255, 255, 255), 1f)) {
                for (int m = 5; m < 30; m += 5) {
                    int offset = (int)(m / 30.0 * panelSize);
                    g.DrawLine(gridPen, midX + offset, topY, midX + offset, topY + panelSize);
                    g.DrawLine(gridPen, midX, topY + offset, midX + panelSize, topY + offset);
                }
            }

            int boxStart = (int)(10.0 / 30.0 * panelSize);
            int boxLen   = (int)(10.0 / 30.0 * panelSize);
            using (Pen yellowPen = new Pen(Color.FromArgb(255, 220, 0), 2.5f)) {
                g.DrawRectangle(yellowPen, midX + boxStart, topY + boxStart, boxLen, boxLen);
            }

            using (SolidBrush bgBrush = new SolidBrush(Color.FromArgb(26, 30, 38))) {
                g.FillRectangle(bgBrush, rightX, topY, panelSize, panelSize);
            }
            using (Pen borderPen = new Pen(Color.FromArgb(80, 95, 115), 1.5f)) {
                g.DrawRectangle(borderPen, rightX, topY, panelSize, panelSize);
            }

            double zPlotMin = zMin - 1.0;
            double zPlotMax = zMax + 2.0;
            double zPlotSpan = Math.Max(6.0, zPlotMax - zPlotMin);

            using (Pen elevPen = new Pen(Color.FromArgb(60, 200, 220, 255), 1f) { DashStyle = DashStyle.Dash })
            using (Font smallFont = new Font("Segoe UI", 8f))
            using (SolidBrush lblBrush = new SolidBrush(Color.FromArgb(180, 200, 220))) {
                for (double hRel = 0; hRel <= (zPlotMax - zMin); hRel += 5.0) {
                    double zVal = zMin + hRel;
                    int py = topY + panelSize - (int)((zVal - zPlotMin) / zPlotSpan * panelSize);
                    if (py >= topY + 10 && py <= topY + panelSize - 5) {
                        g.DrawLine(elevPen, rightX, py, rightX + panelSize, py);
                        g.DrawString(string.Format("+{0:F0}m ({1:F1}m)", hRel, zVal), smallFont, lblBrush, rightX + 5, py - 14);
                    }
                }
            }

            if (t.MeanH > 0) {
                double zMeanH = zMin + t.MeanH;
                if (zMeanH <= zPlotMax) {
                    int pyH = topY + panelSize - (int)((zMeanH - zPlotMin) / zPlotSpan * panelSize);
                    using (Pen hPen = new Pen(Color.FromArgb(220, 255, 100, 100), 1.5f) { DashStyle = DashStyle.Dot })
                    using (Font smallFont = new Font("Segoe UI", 8f, FontStyle.Bold))
                    using (SolidBrush hBrush = new SolidBrush(Color.FromArgb(255, 130, 130))) {
                        g.DrawLine(hPen, rightX, pyH, rightX + panelSize, pyH);
                        g.DrawString(string.Format("Mean_H +{0:F1}m", t.MeanH), smallFont, hBrush, rightX + panelSize - 105, pyH - 15);
                    }
                }
            }

            for (int i = 0; i < t.Xs.Count; i++) {
                if (t.Xs[i] >= t.Cx - 5.0 && t.Xs[i] <= t.Cx + 5.0 &&
                    t.Ys[i] >= t.Cy - 5.0 && t.Ys[i] <= t.Cy + 5.0) {
                    int px = rightX + (int)((t.Xs[i] - (t.Cx - 5.0)) / 10.0 * (panelSize - 1));
                    int py = topY + panelSize - (int)((t.Zs[i] - zPlotMin) / zPlotSpan * (panelSize - 1));
                    if (px < rightX || px >= rightX + panelSize || py < topY || py >= topY + panelSize) continue;

                    Color col = hasRgb
                        ? Color.FromArgb(Math.Min(255, t.Rs[i] + 25), Math.Min(255, t.Gs[i] + 25), Math.Min(255, t.Bs[i] + 25))
                        : Color.LimeGreen;
                    using (SolidBrush pb = new SolidBrush(col)) {
                        g.FillRectangle(pb, px, py, 2, 2);
                    }
                }
            }

            using (Font titleFont = new Font("Segoe UI", 11f, FontStyle.Bold))
            using (Font subFont   = new Font("Segoe UI", 9f))
            using (SolidBrush whiteBrush = new SolidBrush(Color.White))
            using (SolidBrush cBrush     = new SolidBrush(Color.FromArgb(0, 220, 255)))
            using (SolidBrush yBrush     = new SolidBrush(Color.FromArgb(255, 220, 0))) {
                g.DrawString(string.Format("Rank #{0}/66 | {1} | Void: {2:N1} m3 ({3:F1}%) | Mean_H: {4:F1}m | EdgeDist: {5:F1}m",
                    t.Rank, t.Site, t.VoidVol, t.VoidPct, t.MeanH, t.EdgeDist), titleFont, whiteBrush, wideX, 11);
                g.DrawString("Wide Context (120m x 120m) | Cyan = 30m", subFont, cBrush, wideX, topY + panelSize + 6);
                g.DrawString("Zoom (30m x 30m) | Yellow = 10m Cell", subFont, yBrush, midX, topY + panelSize + 6);
                g.DrawString(string.Format("Side X-Z (10m Cell, {0:N0} pts, dZ={1:F1}m)", innerCount, zMax - zMin), subFont, whiteBrush, rightX, topY + panelSize + 6);
            }

            bmp.Save(t.PreviewPath, ImageFormat.Png);
        }
    }
}
'@

Add-Type -TypeDefinition $csharpCode -ReferencedAssemblies System.Drawing

$doneMarker = Join-Path $previewDir ".p99_66_ready"
$needExtract = -not (Test-Path $doneMarker)
foreach ($o in $allOutliers) {
    if (-not (Test-Path $o.PreviewPath) -or -not (Test-Path $o.LasPath)) {
        $needExtract = $true
        break
    }
}

if ($needExtract -or -not (Test-Path $metaCsv)) {
    Write-Host "[2/3] Extracting 120m wide + 30m zoom LAS & rendering 66 3-panel previews (1-pass)..." -ForegroundColor Cyan
    $targetsA = New-Object 'System.Collections.Generic.List[LasCellTarget66]'
    $targetsB = New-Object 'System.Collections.Generic.List[LasCellTarget66]'
    $allTargets = New-Object 'System.Collections.Generic.List[LasCellTarget66]'

    foreach ($o in $allOutliers) {
        $t = New-Object LasCellTarget66
        $t.Rank        = $o.Rank
        $t.Site        = $o.Site
        $t.Cx          = $o.UTM_X
        $t.Cy          = $o.UTM_Y
        $t.VoidVol     = $o.Void_Vol_m3
        $t.VoidPct     = $o.Void_Pct
        $t.MeanH       = $o.Mean_H_m
        $t.EdgeDist    = $o.Edge_Dist_m
        $t.PreviewPath = $o.PreviewPath
        $t.LasPath     = $o.LasPath
        $allTargets.Add($t)
        if ($o.Site -eq "SiteA_HiOmi") { $targetsA.Add($t) } else { $targetsB.Add($t) }
    }

    Write-Host "  -> Scanning Site A LAS tiles..." -ForegroundColor Gray
    [LasInspectorHelper66]::ProcessSiteLas($siteALasDir, $targetsA)
    Write-Host "  -> Scanning Site B LAS tiles..." -ForegroundColor Gray
    [LasInspectorHelper66]::ProcessSiteLas($siteBLasDir, $targetsB)

    Write-Host "  -> Rendering 66 PNG previews and cropped LAS files..." -ForegroundColor Gray
    foreach ($t in $allTargets) {
        [LasInspectorHelper66]::WriteCroppedLas($t)
        [LasInspectorHelper66]::RenderPreview($t)
        $o = $allOutliers[$t.Rank - 1]
        $o.Tiles = ($t.MatchedTiles -join "; ")
        $o.PointCount = $t.Xs.Count
    }

    $allOutliers | Export-Csv -Path $metaCsv -NoTypeInformation -Encoding UTF8
    "ready" | Out-File -FilePath $doneMarker -Encoding ASCII
    Write-Host "  -> Extraction & preview generation complete!" -ForegroundColor Green
} else {
    Write-Host "[2/3] Loading cached 66 previews & metadata..." -ForegroundColor Green
    $allOutliers = Import-Csv $metaCsv | Sort-Object { [int]$_.Rank }
}

# ------------------------------------------------------------------------------
# 3. Interactive 1-by-1 Objective Checklist GUI (66 Cells)
# ------------------------------------------------------------------------------
Write-Host "[3/3] Launching 66-cell Objective Checklist GUI..." -ForegroundColor Cyan

$answers = @{}
if (Test-Path $classCsv) {
    $prev = Import-Csv $classCsv
    foreach ($p in $prev) {
        $answers[[int]$p.Rank] = [PSCustomObject]@{
            Rank               = [int]$p.Rank
            Site               = $p.Site
            Void_Vol_m3        = $p.Void_Vol_m3
            Void_Pct           = $p.Void_Pct
            Mean_H_m           = $p.Mean_H_m
            Edge_Dist_m        = $p.Edge_Dist_m
            UTM_X              = $p.UTM_X
            UTM_Y              = $p.UTM_Y
            Q1_Forest          = $p.Q1_Forest
            Q2_NoPointEdge     = $p.Q2_NoPointEdge
            Q3_ValidDEM        = $p.Q3_ValidDEM
            Q4_SubcanopyPts    = $p.Q4_SubcanopyPts
            Q5_ContinuousStand = $p.Q5_ContinuousStand
            Q6_Coherent        = $p.Q6_Coherent
            YesCount           = [int]$p.YesCount
            Pattern            = $p.Pattern
            Cause              = $p.Cause
            Memo               = $p.Memo
        }
    }
}

function Save-ClassificationCsv {
    $rows = @()
    foreach ($o in $allOutliers) {
        $rk = [int]$o.Rank
        if ($answers.ContainsKey($rk)) { $rows += $answers[$rk] }
    }
    $rows | Sort-Object Rank | Export-Csv -Path $classCsv -NoTypeInformation -Encoding UTF8
}

function Write-SummaryReport {
    Save-ClassificationCsv
    $rows = $answers.Values | Sort-Object Rank
    $totalDone = $rows.Count
    $cntA1 = ($rows | Where-Object { $_.Cause -like "A1*" }).Count
    $cntA2 = ($rows | Where-Object { $_.Cause -like "A2*" }).Count
    $cntA3 = ($rows | Where-Object { $_.Cause -like "A3*" }).Count
    $cntB  = ($rows | Where-Object { $_.Pattern -eq "Pattern_B" }).Count
    $cntA  = ($rows | Where-Object { $_.Pattern -eq "Pattern_A" }).Count

    $maxEdgeA = 0.0
    $edgeDistsA = @($rows | Where-Object { $_.Pattern -eq "Pattern_A" } | ForEach-Object { [double]$_.Edge_Dist_m })
    if ($edgeDistsA.Count -gt 0) { $maxEdgeA = ($edgeDistsA | Measure-Object -Maximum).Maximum }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("======================================================================")
    [void]$sb.AppendLine("  Top 1% (P99: 66 Cells) Objective Checklist Summary")
    [void]$sb.AppendLine("======================================================================")
    [void]$sb.AppendLine(("Verified: {0} / {1} cells (Site A Top 44 + Site B Top 22)" -f $totalDone, $allOutliers.Count))
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[Pattern A: Excluded by Objective Checklist] Total = $cntA")
    [void]$sb.AppendLine("  - A1 (Non-forest: Building/Road):      $cntA1")
    [void]$sb.AppendLine("  - A2 (Non-forest/Edge: Clearcut/Edge): $cntA2")
    [void]$sb.AppendLine("  - A3 (Cliff/DEM/PointEdge/Sparse):     $cntA3")
    [void]$sb.AppendLine(("  - Max Edge_Dist among Pattern A:       {0:F1} m" -f $maxEdgeA))
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[Pattern B: Passed All 6 Criteria (Retained)] Total = $cntB")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("--- Detail Table ---")
    foreach ($r in $rows) {
        $flags = "{0}/{1}/{2}/{3}/{4}/{5}" -f $r.Q1_Forest, $r.Q2_NoPointEdge, $r.Q3_ValidDEM, $r.Q4_SubcanopyPts, $r.Q5_ContinuousStand, $r.Q6_Coherent
        [void]$sb.AppendLine(("Rank {0,2} | {1,-12} | {2,7} m3 | Edge {3,5}m | Yes={4}/6 ({5}) | {6} | {7}" -f $r.Rank, $r.Site, $r.Void_Vol_m3, $r.Edge_Dist_m, $r.YesCount, $flags, $r.Pattern, $r.Cause))
    }
    $sb.ToString() | Out-File -FilePath $summaryTxt -Encoding UTF8
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "Top 1% (P99: 66 Cells) Objective Checklist Verification"
$form.Size = New-Object System.Drawing.Size(1140, 825)
$form.StartPosition = "CenterScreen"
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 247, 250)
$form.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5)

$lblHeader = New-Object System.Windows.Forms.Label
$lblHeader.Location = New-Object System.Drawing.Point(20, 10)
$lblHeader.Size = New-Object System.Drawing.Size(1080, 26)
$lblHeader.Font = New-Object System.Drawing.Font("Meiryo UI", 12, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($lblHeader)

$lblMeta = New-Object System.Windows.Forms.Label
$lblMeta.Location = New-Object System.Drawing.Point(20, 38)
$lblMeta.Size = New-Object System.Drawing.Size(1080, 36)
$lblMeta.ForeColor = [System.Drawing.Color]::FromArgb(50, 60, 75)
$form.Controls.Add($lblMeta)

$picBox = New-Object System.Windows.Forms.PictureBox
$picBox.Location = New-Object System.Drawing.Point(20, 78)
$picBox.Size = New-Object System.Drawing.Size(1080, 385)
$picBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$picBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($picBox)

$grpCheck = New-Object System.Windows.Forms.GroupBox
$grpCheck.Text = "客観判定チェックリスト（Yes＝正常条件を満たす場合にチェック）"
$grpCheck.Location = New-Object System.Drawing.Point(20, 472)
$grpCheck.Size = New-Object System.Drawing.Size(590, 295)
$grpCheck.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($grpCheck)

$criteriaTexts = @(
    "1. [森林被覆] 建物・道路・伐採地・裸地ではなく森林である",
    "2. [点群連続] 周辺120m地図で点群の外縁・欠損境界に接していない",
    "3. [DEM妥当] 断面X-Zで地表が連続し、急崖・不自然な段差がない",
    "4. [林内構造] 樹冠下に幹・枝・下層・地表の点群が十分にある（スカスカでない）",
    "5. [林分連続] 林縁エッジ・崩壊地ではなく周囲と連続した林分の一部である",
    "6. [隣接整合] 孤立した1セルではなく隣接セルでも同様の開けた林冠がある"
)

$checks = @()
for ($i = 0; $i -lt $criteriaTexts.Count; $i++) {
    $cy = 28 + ($i * 34)
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Text = $criteriaTexts[$i]
    $cb.Location = New-Object System.Drawing.Point(16, $cy)
    $cb.Size = New-Object System.Drawing.Size(560, 28)
    $cb.Font = New-Object System.Drawing.Font("Meiryo UI", 9.2)
    $grpCheck.Controls.Add($cb)
    $checks += $cb
}

$btnAllYes = New-Object System.Windows.Forms.Button
$btnAllYes.Text = "全てYesにする"
$btnAllYes.Location = New-Object System.Drawing.Point(16, 242)
$btnAllYes.Size = New-Object System.Drawing.Size(130, 34)
$btnAllYes.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpCheck.Controls.Add($btnAllYes)

$lblGuide = New-Object System.Windows.Forms.Label
$lblGuide.Location = New-Object System.Drawing.Point(160, 246)
$lblGuide.Size = New-Object System.Drawing.Size(415, 28)
$lblGuide.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5, [System.Drawing.FontStyle]::Bold)
$grpCheck.Controls.Add($lblGuide)

$grpResult = New-Object System.Windows.Forms.GroupBox
$grpResult.Text = "最終分類・操作"
$grpResult.Location = New-Object System.Drawing.Point(625, 472)
$grpResult.Size = New-Object System.Drawing.Size(475, 295)
$grpResult.Font = New-Object System.Drawing.Font("Meiryo UI", 9.5, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($grpResult)

$choices = @(
    "A1: 建物・道路・人工構造物（非森林 → 除外）",
    "A2: 伐採地・草地・林縁エッジ（境界 → 除外）",
    "A3: 急崖・地形・点群端・下層欠損（ノイズ → 除外）",
    "B: 全6項目クリア・健全な広い林内空間（残す）"
)

$radios = @()
for ($i = 0; $i -lt $choices.Count; $i++) {
    $ry = 26 + ($i * 28)
    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Text = $choices[$i]
    $rb.Location = New-Object System.Drawing.Point(16, $ry)
    $rb.Size = New-Object System.Drawing.Size(445, 24)
    $rb.Font = New-Object System.Drawing.Font("Meiryo UI", 9.2)
    $grpResult.Controls.Add($rb)
    $radios += $rb
}

$lblMemo = New-Object System.Windows.Forms.Label
$lblMemo.Text = "メモ（任意）:"
$lblMemo.Location = New-Object System.Drawing.Point(16, 142)
$lblMemo.Size = New-Object System.Drawing.Size(100, 20)
$lblMemo.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpResult.Controls.Add($lblMemo)

$txtMemo = New-Object System.Windows.Forms.TextBox
$txtMemo.Location = New-Object System.Drawing.Point(120, 139)
$txtMemo.Size = New-Object System.Drawing.Size(338, 25)
$txtMemo.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpResult.Controls.Add($txtMemo)

$btnNext = New-Object System.Windows.Forms.Button
$btnNext.Text = "決定して次へ  →"
$btnNext.Location = New-Object System.Drawing.Point(16, 174)
$btnNext.Size = New-Object System.Drawing.Size(442, 40)
$btnNext.BackColor = [System.Drawing.Color]::FromArgb(25, 118, 210)
$btnNext.ForeColor = [System.Drawing.Color]::White
$btnNext.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnNext.Font = New-Object System.Drawing.Font("Meiryo UI", 10.5, [System.Drawing.FontStyle]::Bold)
$grpResult.Controls.Add($btnNext)

$btnPrev = New-Object System.Windows.Forms.Button
$btnPrev.Text = "← 前の地点"
$btnPrev.Location = New-Object System.Drawing.Point(16, 222)
$btnPrev.Size = New-Object System.Drawing.Size(135, 32)
$btnPrev.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpResult.Controls.Add($btnPrev)

$btnOpenLas = New-Object System.Windows.Forms.Button
$btnOpenLas.Text = "切り出しLASを表示 (CC用)"
$btnOpenLas.Location = New-Object System.Drawing.Point(160, 222)
$btnOpenLas.Size = New-Object System.Drawing.Size(180, 32)
$btnOpenLas.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpResult.Controls.Add($btnOpenLas)

$btnFinish = New-Object System.Windows.Forms.Button
$btnFinish.Text = "保存して終了"
$btnFinish.Location = New-Object System.Drawing.Point(348, 222)
$btnFinish.Size = New-Object System.Drawing.Size(110, 32)
$btnFinish.Font = New-Object System.Drawing.Font("Meiryo UI", 9)
$grpResult.Controls.Add($btnFinish)

function Update-Guide {
    $yesCnt = 0
    foreach ($cb in $checks) { if ($cb.Checked) { $yesCnt++ } }
    if ($yesCnt -eq 6) {
        $lblGuide.Text = "判定ガイド: 6/6 Yes → Pattern B（残す）推奨"
        $lblGuide.ForeColor = [System.Drawing.Color]::FromArgb(15, 125, 60)
        $radios[3].Checked = $true
    } else {
        $lblGuide.Text = ("判定ガイド: {0}/6 Yes → Pattern A（除外）推奨" -f $yesCnt)
        $lblGuide.ForeColor = [System.Drawing.Color]::FromArgb(190, 45, 45)
        if ($radios[3].Checked) { $radios[3].Checked = $false }
        if (-not $checks[0].Checked) { $radios[0].Checked = $true }
        elseif (-not $checks[4].Checked) { $radios[1].Checked = $true }
        elseif (-not ($radios[0].Checked -or $radios[1].Checked -or $radios[2].Checked)) { $radios[2].Checked = $true }
    }
}

foreach ($cb in $checks) { $cb.Add_CheckedChanged({ Update-Guide }) }
$btnAllYes.Add_Click({
    foreach ($cb in $checks) { $cb.Checked = $true }
    Update-Guide
})

$script:curIdx = 0
for ($i = 0; $i -lt $allOutliers.Count; $i++) {
    $rk = [int]$allOutliers[$i].Rank
    if (-not $answers.ContainsKey($rk)) { $script:curIdx = $i; break }
}

function Load-CurrentCell {
    $o = $allOutliers[$script:curIdx]
    $rk = [int]$o.Rank
    $doneCount = $answers.Count
    $lblHeader.Text = ("【第 {0} 位 / 全 {1} 地点 (P99)】 サイト: {2}  |  空隙体積: {3:N1} m3 ({4:F1}%)   [回答済み: {5}/{1}]" -f $rk, $allOutliers.Count, $o.Site, [double]$o.Void_Vol_m3, [double]$o.Void_Pct, $doneCount)
    $lblMeta.Text   = ("平均樹高: {0:F2} m  |  点群外縁までの距離: {1:F1} m  |  UTM(53N): X={2:F1}, Y={3:F1}  |  タイル: {4}" -f [double]$o.Mean_H_m, [double]$o.Edge_Dist_m, [double]$o.UTM_X, [double]$o.UTM_Y, $o.Tiles)

    if ($picBox.Image -ne $null) { $picBox.Image.Dispose() }
    if (Test-Path $o.PreviewPath) {
        $fs = [System.IO.File]::OpenRead($o.PreviewPath)
        $picBox.Image = [System.Drawing.Image]::FromStream($fs)
        $fs.Close()
    }

    foreach ($cb in $checks) { $cb.Checked = $false }
    foreach ($rb in $radios) { $rb.Checked = $false }
    $txtMemo.Text = ""

    if ($answers.ContainsKey($rk)) {
        $ans = $answers[$rk]
        $checks[0].Checked = ($ans.Q1_Forest -eq "Yes")
        $checks[1].Checked = ($ans.Q2_NoPointEdge -eq "Yes")
        $checks[2].Checked = ($ans.Q3_ValidDEM -eq "Yes")
        $checks[3].Checked = ($ans.Q4_SubcanopyPts -eq "Yes")
        $checks[4].Checked = ($ans.Q5_ContinuousStand -eq "Yes")
        $checks[5].Checked = ($ans.Q6_Coherent -eq "Yes")
        foreach ($rb in $radios) {
            if ($rb.Text -eq $ans.Cause) { $rb.Checked = $true }
        }
        $txtMemo.Text = $ans.Memo
    }
    Update-Guide
}

$btnNext.Add_Click({
    $selected = $null
    foreach ($rb in $radios) {
        if ($rb.Checked) { $selected = $rb.Text; break }
    }
    if ($null -eq $selected) {
        [System.Windows.Forms.MessageBox]::Show("最終分類を選択してください。", "未選択", "OK", "Warning") | Out-Null
        return
    }

    $o = $allOutliers[$script:curIdx]
    $rk = [int]$o.Rank
    $pat = if ($selected -like "B:*") { "Pattern_B" } else { "Pattern_A" }
    $yesCnt = 0
    foreach ($cb in $checks) { if ($cb.Checked) { $yesCnt++ } }

    $answers[$rk] = [PSCustomObject]@{
        Rank               = $rk
        Site               = $o.Site
        Void_Vol_m3        = $o.Void_Vol_m3
        Void_Pct           = $o.Void_Pct
        Mean_H_m           = $o.Mean_H_m
        Edge_Dist_m        = $o.Edge_Dist_m
        UTM_X              = $o.UTM_X
        UTM_Y              = $o.UTM_Y
        Q1_Forest          = $(if ($checks[0].Checked) { "Yes" } else { "No" })
        Q2_NoPointEdge     = $(if ($checks[1].Checked) { "Yes" } else { "No" })
        Q3_ValidDEM        = $(if ($checks[2].Checked) { "Yes" } else { "No" })
        Q4_SubcanopyPts    = $(if ($checks[3].Checked) { "Yes" } else { "No" })
        Q5_ContinuousStand = $(if ($checks[4].Checked) { "Yes" } else { "No" })
        Q6_Coherent        = $(if ($checks[5].Checked) { "Yes" } else { "No" })
        YesCount           = $yesCnt
        Pattern            = $pat
        Cause              = $selected
        Memo               = $txtMemo.Text.Trim()
    }
    Save-ClassificationCsv

    if ($script:curIdx -lt ($allOutliers.Count - 1)) {
        $script:curIdx++
        Load-CurrentCell
    } else {
        Write-SummaryReport
        [System.Windows.Forms.MessageBox]::Show("全66地点（P99上位1%）の判定が完了しました！`n`n結果CSV: $classCsv`n集計レポート: $summaryTxt", "完了", "OK", "Information") | Out-Null
        $form.Close()
    }
})

$btnPrev.Add_Click({
    if ($script:curIdx -gt 0) {
        $script:curIdx--
        Load-CurrentCell
    }
})

$btnOpenLas.Add_Click({
    $o = $allOutliers[$script:curIdx]
    if (Test-Path $o.LasPath) {
        Start-Process "explorer.exe" -ArgumentList "/select,`"$($o.LasPath)`""
    }
})

$btnFinish.Add_Click({
    Write-SummaryReport
    [System.Windows.Forms.MessageBox]::Show("ここまでの回答を保存しました。`n$summaryTxt", "保存完了", "OK", "Information") | Out-Null
    $form.Close()
})

$form.AcceptButton = $btnNext
Load-CurrentCell
[void]$form.ShowDialog()
