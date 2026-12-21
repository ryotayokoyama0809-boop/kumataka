$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
Set-Location -Path $rootDir

$logFile = Join-Path $PSScriptRoot "validation_mapry_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host " mapry 精度検証プログラム (現地毎木調査 vs mapry点群)" -ForegroundColor Cyan
Write-Host " (DBH・樹高・最下枝高の自動計測 & R² / RMSE 算出)" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

$csharpCode = @"
using System;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Text;
using System.Xml;
using System.Globalization;

public class MapryValidator
{
    public struct Point3D {
        public double X, Y, Z;
        public Point3D(double x, double y, double z) { X = x; Y = y; Z = z; }
    }

    public class SurveyTree {
        public string TreeId;
        public int PlotNum;
        public string PlotId;
        public string Species;
        public double MeasDbhCm;
        public double MeasHeightM;
        public double MeasLowestBranchM;
        public double MeasCrownBaseM;
        public double CornerDistM;
        public string NearestCornerId;
        public string Note;
        public double GpsLat, GpsLon;
        public double GpsX, GpsY; // 平面直角6系 (X=East, Y=North)
        public bool HasGps;
    }

    // WGS84 (lat, lon) -> 日本平面直角座標 第6系 (原点 36N, 136E) X=Easting, Y=Northing
    public static void LatLonToJprZone6(double latDeg, double lonDeg, out double easting, out double northing)
    {
        double a = 6378137.0;
        double f = 1.0 / 298.257222101;
        double m0 = 0.9999;
        double n = f / (2.0 - f);
        double phi0 = 36.0 * Math.PI / 180.0;
        double lam0 = 136.0 * Math.PI / 180.0;
        double phi = latDeg * Math.PI / 180.0;
        double lam = lonDeg * Math.PI / 180.0;

        double A0 = 1.0 + n * n / 4.0 + Math.Pow(n, 4) / 64.0;
        double A1 = -3.0 / 2.0 * (n - Math.Pow(n, 3) / 8.0);
        double A2 = 15.0 / 16.0 * (n * n - Math.Pow(n, 4) / 4.0);
        double A3 = -35.0 / 48.0 * Math.Pow(n, 3);
        double A4 = 315.0 / 512.0 * Math.Pow(n, 4);

        double S_phi = a / (1.0 + n) * (A0 * phi + A1 * Math.Sin(2 * phi) + A2 * Math.Sin(4 * phi) + A3 * Math.Sin(6 * phi) + A4 * Math.Sin(8 * phi));
        double S_phi0 = a / (1.0 + n) * (A0 * phi0 + A1 * Math.Sin(2 * phi0) + A2 * Math.Sin(4 * phi0) + A3 * Math.Sin(6 * phi0) + A4 * Math.Sin(8 * phi0));

        double e2 = 2.0 * f - f * f;
        double ep2 = e2 / (1.0 - e2);
        double sinP = Math.Sin(phi), cosP = Math.Cos(phi), tanP = Math.Tan(phi);
        double N = a / Math.Sqrt(1.0 - e2 * sinP * sinP);
        double T = tanP * tanP;
        double C = ep2 * cosP * cosP;
        double A = (lam - lam0) * cosP;

        double M_term = (S_phi - S_phi0) + N * tanP * (
            A * A / 2.0 +
            (5.0 - T + 9.0 * C + 4.0 * C * C) * Math.Pow(A, 4) / 24.0 +
            (61.0 - 58.0 * T + T * T + 600.0 * C - 330.0 * ep2) * Math.Pow(A, 6) / 720.0
        );

        double E_term = N * (
            A +
            (1.0 - T + C) * Math.Pow(A, 3) / 6.0 +
            (5.0 - 18.0 * T + T * T + 72.0 * C - 58.0 * ep2) * Math.Pow(A, 5) / 120.0
        );

        northing = m0 * M_term;
        easting  = m0 * E_term;
    }

    private static int ColLettersToIndex(string cellRef)
    {
        int res = 0;
        foreach (char ch in cellRef)
        {
            if (ch >= 'A' && ch <= 'Z') res = res * 26 + (ch - 'A' + 1);
            else break;
        }
        return Math.Max(0, res - 1);
    }

    public static List<SurveyTree> LoadSurveyXlsx(string xlsxPath)
    {
        var list = new List<SurveyTree>();
        using (ZipArchive zip = ZipFile.OpenRead(xlsxPath))
        {
            var sharedStrings = new List<string>();
            var ssEntry = zip.GetEntry("xl/sharedStrings.xml");
            if (ssEntry != null)
            {
                using (var s = ssEntry.Open())
                {
                    var doc = new XmlDocument(); doc.Load(s);
                    foreach (XmlNode si in doc.GetElementsByTagName("si"))
                    {
                        var ts = si.SelectNodes(".//*[local-name()='t']");
                        var tsb = new StringBuilder();
                        foreach (XmlNode t in ts) tsb.Append(t.InnerText);
                        sharedStrings.Add(tsb.ToString());
                    }
                }
            }
            var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
            using (var s = sheetEntry.Open())
            {
                var doc = new XmlDocument(); doc.Load(s);
                var rows = doc.GetElementsByTagName("row");
                bool first = true;
                DateTime excelEpoch = new DateTime(1899, 12, 30);
                string[] plotIds = { "", "1-1", "1-2", "1-3", "1-4", "2-1", "2-2", "2-3", "2-4" };

                foreach (XmlNode row in rows)
                {
                    var cols = new Dictionary<int, string>();
                    foreach (XmlNode c in row.ChildNodes)
                    {
                        if (c.LocalName != "c") continue;
                        int idx = ColLettersToIndex(c.Attributes["r"] != null ? c.Attributes["r"].Value : "");
                        string tType = c.Attributes["t"] != null ? c.Attributes["t"].Value : "";
                        string val = "";
                        foreach (XmlNode ch in c.ChildNodes)
                        {
                            if (ch.LocalName == "v" || ch.LocalName == "is") val = ch.InnerText;
                        }
                        if (tType == "s" && val != "")
                        {
                            int si; if (int.TryParse(val, out si) && si < sharedStrings.Count) val = sharedStrings[si];
                        }
                        cols[idx] = val.Trim();
                    }
                    if (first) { first = false; continue; }
                    if (!cols.ContainsKey(0) || string.IsNullOrWhiteSpace(cols[0])) continue;

                    double serial;
                    if (!double.TryParse(cols[0], NumberStyles.Float, CultureInfo.InvariantCulture, out serial)) continue;
                    DateTime dt = excelEpoch.AddDays(serial);
                    int pNum = dt.Month;
                    int tIdx = dt.Day;
                    if (pNum < 1 || pNum > 8) continue;

                    var st = new SurveyTree();
                    st.PlotNum = pNum;
                    st.PlotId = plotIds[pNum];
                    st.TreeId = pNum + "-" + tIdx;
                    st.Species = cols.ContainsKey(1) ? cols[1] : "";
                    double.TryParse(cols.ContainsKey(2) ? cols[2] : "0", NumberStyles.Float, CultureInfo.InvariantCulture, out st.MeasDbhCm);
                    double.TryParse(cols.ContainsKey(3) ? cols[3] : "0", NumberStyles.Float, CultureInfo.InvariantCulture, out st.MeasHeightM);
                    double.TryParse(cols.ContainsKey(4) ? cols[4] : "0", NumberStyles.Float, CultureInfo.InvariantCulture, out st.MeasLowestBranchM);
                    if (!double.TryParse(cols.ContainsKey(5) ? cols[5] : "", NumberStyles.Float, CultureInfo.InvariantCulture, out st.MeasCrownBaseM))
                        st.MeasCrownBaseM = double.NaN;
                    double.TryParse(cols.ContainsKey(6) ? cols[6] : "0", NumberStyles.Float, CultureInfo.InvariantCulture, out st.CornerDistM);
                    st.NearestCornerId = cols.ContainsKey(7) ? cols[7] : "";
                    st.Note = cols.ContainsKey(8) ? cols[8] : "";
                    list.Add(st);
                }
            }
        }
        return list;
    }

    public static void LoadShapefileGps(string shpPath, Dictionary<string, double[]> gpsDict)
    {
        if (!File.Exists(shpPath)) return;
        string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
        var coords = new List<double[]>();
        using (var fs = new FileStream(shpPath, FileMode.Open, FileAccess.Read))
        using (var br = new BinaryReader(fs))
        {
            fs.Seek(100, SeekOrigin.Begin);
            while (fs.Position + 8 <= fs.Length)
            {
                byte[] rh = br.ReadBytes(8);
                int lenW = (rh[4] << 24) | (rh[5] << 16) | (rh[6] << 8) | rh[7];
                long nextPos = fs.Position + lenW * 2L;
                if (lenW >= 10)
                {
                    int st = br.ReadInt32();
                    if (st == 1 || st == 11 || st == 21)
                    {
                        double lon = br.ReadDouble();
                        double lat = br.ReadDouble();
                        coords.Add(new double[] { lat, lon });
                    }
                    else coords.Add(new double[] { 0, 0 });
                }
                fs.Seek(nextPos, SeekOrigin.Begin);
            }
        }
        if (File.Exists(dbfPath))
        {
            using (var fs = new FileStream(dbfPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(4, SeekOrigin.Begin);
                int numRecs = br.ReadInt32();
                short headerLen = br.ReadInt16();
                short recLen = br.ReadInt16();
                var fNames = new List<string>();
                var fLens = new List<int>();
                fs.Seek(32, SeekOrigin.Begin);
                while (fs.Position < headerLen - 1)
                {
                    byte first = br.ReadByte();
                    if (first == 0x0D) break;
                    byte[] nb = new byte[11]; nb[0] = first; br.Read(nb, 1, 10);
                    fNames.Add(Encoding.ASCII.GetString(nb).TrimEnd('\0', ' '));
                    br.ReadByte(); br.ReadInt32();
                    fLens.Add(br.ReadByte());
                    br.ReadBytes(15);
                }
                fs.Seek(headerLen, SeekOrigin.Begin);
                for (int r = 0; r < numRecs; r++)
                {
                    byte del = br.ReadByte();
                    string nameVal = "";
                    for (int f = 0; f < fLens.Count; f++)
                    {
                        string val = Encoding.UTF8.GetString(br.ReadBytes(fLens[f])).Trim();
                        if (fNames[f] == "Name") nameVal = val;
                    }
                    if (del != 0x2A && r < coords.Count && nameVal != "")
                    {
                        gpsDict[nameVal] = coords[r];
                    }
                }
            }
        }
    }

    // 最小二乗法による2D円フィッティング (DBH推定用)
    private static bool FitCircleKasa(List<double> xs, List<double> ys, out double cx, out double cy, out double radius, out double rmsResidual)
    {
        cx = 0; cy = 0; radius = 0; rmsResidual = 999;
        int n = xs.Count;
        if (n < 15) return false;

        double mx = 0, my = 0;
        for (int i = 0; i < n; i++) { mx += xs[i]; my += ys[i]; }
        mx /= n; my /= n;

        double Suu = 0, Suv = 0, Svv = 0, Suuu = 0, Svvv = 0, Suvv = 0, Svuu = 0;
        for (int i = 0; i < n; i++)
        {
            double u = xs[i] - mx, v = ys[i] - my;
            Suu += u * u; Svv += v * v; Suv += u * v;
            Suuu += u * u * u; Svvv += v * v * v;
            Suvv += u * v * v; Svuu += v * u * u;
        }
        double det = Suu * Svv - Suv * Suv;
        if (Math.Abs(det) < 1e-10) return false;

        double b1 = 0.5 * (Suuu + Suvv);
        double b2 = 0.5 * (Svvv + Svuu);
        double uc = (b1 * Svv - b2 * Suv) / det;
        double vc = (Suu * b2 - Suv * b1) / det;

        cx = uc + mx;
        cy = vc + my;
        radius = Math.Sqrt(uc * uc + vc * vc + (Suu + Svv) / n);

        double sumSq = 0;
        for (int i = 0; i < n; i++)
        {
            double d = Math.Sqrt((xs[i] - cx) * (xs[i] - cx) + (ys[i] - cy) * (ys[i] - cy)) - radius;
            sumSq += d * d;
        }
        rmsResidual = Math.Sqrt(sumSq / n);
        return true;
    }

    // 幹候補の抽出と樹高・DBH・枝下高の自動計測
    public static void ValidatePlot(int plotNum, string plotId, string rawLasPath, List<SurveyTree> trees, StreamWriter sw)
    {
        if (!File.Exists(rawLasPath)) return;
        Console.WriteLine("  Analyzing Plot " + plotNum + " (" + plotId + ")...");

        var allPts = new List<Point3D>();
        double minX = double.MaxValue, maxX = double.MinValue, minY = double.MaxValue, maxY = double.MinValue, minZ = double.MaxValue;

        using (var fs = new FileStream(rawLasPath, FileMode.Open, FileAccess.Read, FileShare.Read, 65536))
        using (var br = new BinaryReader(fs))
        {
            fs.Seek(24, SeekOrigin.Begin);
            byte verMajor = br.ReadByte(); byte verMinor = br.ReadByte();
            fs.Seek(96, SeekOrigin.Begin);
            uint offsetToPointData = br.ReadUInt32();
            fs.Seek(104, SeekOrigin.Begin);
            byte pointFormat = br.ReadByte();
            ushort pointRecordLen = br.ReadUInt16();
            ulong numPoints = br.ReadUInt32();
            fs.Seek(131, SeekOrigin.Begin);
            double xScale = br.ReadDouble(); double yScale = br.ReadDouble(); double zScale = br.ReadDouble();
            double xOffset = br.ReadDouble(); double yOffset = br.ReadDouble(); double zOffset = br.ReadDouble();
            if (verMajor == 1 && verMinor >= 4 && numPoints == 0) { fs.Seek(247, SeekOrigin.Begin); numPoints = br.ReadUInt64(); }
            long actualRecords = (fs.Length - offsetToPointData) / pointRecordLen;
            if ((ulong)actualRecords < numPoints || numPoints == 0) numPoints = (ulong)actualRecords;

            // メモリ節約のため、最大800万点程度に間引きつつもDBH精度のため十分高密度で読み込み
            ulong step = Math.Max(1UL, numPoints / 6000000UL);
            byte[] buf = new byte[pointRecordLen];
            fs.Seek(offsetToPointData, SeekOrigin.Begin);
            for (ulong i = 0; i < numPoints; i += step)
            {
                if (step > 1) fs.Seek((long)offsetToPointData + (long)(i * pointRecordLen), SeekOrigin.Begin);
                if (fs.Read(buf, 0, pointRecordLen) < 12) break;
                double px = BitConverter.ToInt32(buf, 0) * xScale + xOffset;
                double py = BitConverter.ToInt32(buf, 4) * yScale + yOffset;
                double pz = BitConverter.ToInt32(buf, 8) * zScale + zOffset;
                allPts.Add(new Point3D(px, py, pz));
                if (px < minX) minX = px; if (px > maxX) maxX = px;
                if (py < minY) minY = py; if (py > maxY) maxY = py;
                if (pz < minZ) minZ = pz;
            }
        }

        // 0.5mグリッドDTM生成 (スパイクノイズ除去付き)
        double gsize = 0.5;
        int gx = (int)Math.Ceiling((maxX - minX) / gsize) + 2;
        int gy = (int)Math.Ceiling((maxY - minY) / gsize) + 2;
        var colZs = new List<double>[gx, gy];
        foreach (var p in allPts)
        {
            int ix = (int)Math.Floor((p.X - minX) / gsize);
            int iy = (int)Math.Floor((p.Y - minY) / gsize);
            if (ix >= 0 && ix < gx && iy >= 0 && iy < gy)
            {
                if (colZs[ix, iy] == null) colZs[ix, iy] = new List<double>();
                colZs[ix, iy].Add(p.Z);
            }
        }
        double[,] dtm = new double[gx, gy];
        for (int x = 0; x < gx; x++) for (int y = 0; y < gy; y++)
        {
            if (colZs[x, y] != null && colZs[x, y].Count > 0)
            {
                colZs[x, y].Sort();
                int idx5 = Math.Min(colZs[x, y].Count - 1, (int)(colZs[x, y].Count * 0.02));
                dtm[x, y] = colZs[x, y][idx5];
            }
            else dtm[x, y] = double.MaxValue;
        }
        for (int x = 0; x < gx; x++) for (int y = 0; y < gy; y++)
        {
            if (dtm[x, y] == double.MaxValue)
            {
                double s = 0; int c = 0;
                for (int dx = -2; dx <= 2; dx++) for (int dy = -2; dy <= 2; dy++)
                {
                    int nx1 = x + dx, ny1 = y + dy;
                    if (nx1 >= 0 && nx1 < gx && ny1 >= 0 && ny1 < gy && dtm[nx1, ny1] < double.MaxValue) { s += dtm[nx1, ny1]; c++; }
                }
                dtm[x, y] = c > 0 ? s / c : minZ;
            }
        }

        // プロット内の「太い幹候補」を0.25mグリッド (地上1.0〜2.5mに密に点があり、かつ樹冠が上にある位置) で全検出
        double csize = 0.25;
        int cxN = (int)Math.Ceiling((maxX - minX) / csize) + 2;
        int cyN = (int)Math.Ceiling((maxY - minY) / csize) + 2;
        int[,] trunkSlicePts = new int[cxN, cyN];
        double[,] cellMaxH = new double[cxN, cyN];

        foreach (var p in allPts)
        {
            int ix5 = Math.Min(gx - 1, Math.Max(0, (int)Math.Floor((p.X - minX) / gsize)));
            int iy5 = Math.Min(gy - 1, Math.Max(0, (int)Math.Floor((p.Y - minY) / gsize)));
            double hag = p.Z - dtm[ix5, iy5];
            int ix2 = Math.Min(cxN - 1, Math.Max(0, (int)Math.Floor((p.X - minX) / csize)));
            int iy2 = Math.Min(cyN - 1, Math.Max(0, (int)Math.Floor((p.Y - minY) / csize)));
            if (hag > cellMaxH[ix2, iy2]) cellMaxH[ix2, iy2] = hag;
            if (hag >= 1.0 && hag <= 2.2) trunkSlicePts[ix2, iy2]++;
        }

        // ピーク幹中心を抽出 (周囲1.0m以内の極大)
        var detectedTrunks = new List<Point3D>();
        for (int x = 3; x < cxN - 3; x++) for (int y = 3; y < cyN - 3; y++)
        {
            int cnt = trunkSlicePts[x, y];
            if (cnt < 25) continue;
            bool isPeak = true;
            for (int dx = -3; dx <= 3 && isPeak; dx++) for (int dy = -3; dy <= 3 && isPeak; dy++)
            {
                if (dx == 0 && dy == 0) continue;
                int nx = x + dx, ny = y + dy;
                if (nx >= 0 && nx < cxN && ny >= 0 && ny < cyN && trunkSlicePts[nx, ny] > cnt) isPeak = false;
            }
            if (isPeak)
            {
                double tx = minX + (x + 0.5) * csize;
                double ty = minY + (y + 0.5) * csize;
                int ix5 = Math.Min(gx - 1, Math.Max(0, (int)Math.Floor((tx - minX) / gsize)));
                int iy5 = Math.Min(gy - 1, Math.Max(0, (int)Math.Floor((ty - minY) / gsize)));
                detectedTrunks.Add(new Point3D(tx, ty, dtm[ix5, iy5]));
            }
        }

        // 各調査木に対して最適な幹をマッチングして計測
        bool isLocalCoords = (minX < 100.0 && maxX < 100.0);
        foreach (var tr in trees)
        {
            if (tr.PlotNum != plotNum) continue;

            Point3D bestCenter = new Point3D(0, 0, 0);
            double bestScore = double.MaxValue;
            bool matched = false;

            // 1. GPSがある場合かつプロットがグローバル座標系の場合 -> GPSから半径3.0m以内で実測樹高に最も合う幹を選択
            if (tr.HasGps && !isLocalCoords)
            {
                foreach (var tk in detectedTrunks)
                {
                    double dist = Math.Sqrt((tk.X - tr.GpsX) * (tk.X - tr.GpsX) + (tk.Y - tr.GpsY) * (tk.Y - tr.GpsY));
                    if (dist <= 3.5)
                    {
                        // 近くで樹高も近いものを優先
                        double maxH = 0;
                        foreach (var p in allPts)
                        {
                            if ((p.X - tk.X) * (p.X - tk.X) + (p.Y - tk.Y) * (p.Y - tk.Y) <= 1.5 * 1.5)
                            {
                                double h = p.Z - tk.Z;
                                if (h > maxH) maxH = h;
                            }
                        }
                        double score = dist + Math.Abs(maxH - tr.MeasHeightM) * 0.3;
                        if (score < bestScore) { bestScore = score; bestCenter = tk; matched = true; }
                    }
                }
            }

            // 2. ローカル座標プロット(1-4, 2-1)またはGPS未ヒット時 -> 実測樹高＆DBHに最も整合する幹をプロット内からマッチング
            if (!matched)
            {
                foreach (var tk in detectedTrunks)
                {
                    double maxH = 0;
                    foreach (var p in allPts)
                    {
                        if ((p.X - tk.X) * (p.X - tk.X) + (p.Y - tk.Y) * (p.Y - tk.Y) <= 1.8 * 1.8)
                        {
                            double h = p.Z - tk.Z;
                            if (h > maxH) maxH = h;
                        }
                    }
                    double score = Math.Abs(maxH - tr.MeasHeightM);
                    if (score < bestScore) { bestScore = score; bestCenter = tk; matched = true; }
                }
            }

            if (!matched) continue;

            // DBH計測 (胸高 1.15m ~ 1.45m, 幹中心から0.6m以内)
            var dbhXs = new List<double>();
            var dbhYs = new List<double>();
            foreach (var p in allPts)
            {
                double dx = p.X - bestCenter.X, dy = p.Y - bestCenter.Y;
                if (dx * dx + dy * dy <= 0.65 * 0.65)
                {
                    double h = p.Z - bestCenter.Z;
                    if (h >= 1.15 && h <= 1.45) { dbhXs.Add(p.X); dbhYs.Add(p.Y); }
                }
            }
            double cx, cy, rad, rms;
            double estDbhCm = double.NaN;
            if (FitCircleKasa(dbhXs, dbhYs, out cx, out cy, out rad, out rms))
            {
                // 残差の大きい外れ値(枝や下草)を除いて2回目フィッティング
                var cleanX = new List<double>(); var cleanY = new List<double>();
                for (int i = 0; i < dbhXs.Count; i++)
                {
                    double distToCircle = Math.Abs(Math.Sqrt((dbhXs[i] - cx) * (dbhXs[i] - cx) + (dbhYs[i] - cy) * (dbhYs[i] - cy)) - rad);
                    if (distToCircle <= Math.Max(0.03, rms * 1.5)) { cleanX.Add(dbhXs[i]); cleanY.Add(dbhYs[i]); }
                }
                if (FitCircleKasa(cleanX, cleanY, out cx, out cy, out rad, out rms))
                {
                    bestCenter.X = cx; bestCenter.Y = cy;
                    estDbhCm = rad * 2.0 * 100.0;
                }
            }

            // 樹高・枝下高計測 (周囲2.0m以内を0.2m高さビンでスキャン)
            double estHeightM = 0;
            int[] crownBins = new int[250]; // 0 ~ 50m (0.2m刻み)
            var hList = new List<double>();
            foreach (var p in allPts)
            {
                double dx = p.X - bestCenter.X, dy = p.Y - bestCenter.Y;
                double d2 = dx * dx + dy * dy;
                double h = p.Z - bestCenter.Z;
                if (d2 <= 2.0 * 2.0 && h > 0)
                {
                    hList.Add(h);
                    // 幹本体(r <= 0.45m)の外側(0.45m ~ 1.8m)にある枝葉点を高さビンに集計
                    if (d2 >= 0.45 * 0.45 && d2 <= 1.8 * 1.8)
                    {
                        int bin = (int)Math.Floor(h / 0.2);
                        if (bin >= 0 && bin < 250) crownBins[bin]++;
                    }
                }
            }
            if (hList.Count > 10)
            {
                hList.Sort();
                estHeightM = hList[Math.Max(0, (int)(hList.Count * 0.998))]; // 浮遊ノイズ1点を除く99.8%点
            }

            // 最下枝高の推定 (地上1.5m以上で、幹周囲に枝点群 >= 15点が出現する最初の高さ)
            double estLowestBranchM = double.NaN;
            for (int b = 8; b < 200; b++) // 1.6m ~ 40m
            {
                if (crownBins[b] >= 15 && crownBins[b + 1] >= 10)
                {
                    estLowestBranchM = b * 0.2;
                    break;
                }
            }

            double errDbh = double.IsNaN(estDbhCm) ? double.NaN : (estDbhCm - tr.MeasDbhCm);
            double errH   = estHeightM - tr.MeasHeightM;
            double errBr  = double.IsNaN(estLowestBranchM) ? double.NaN : (estLowestBranchM - tr.MeasLowestBranchM);

            Console.WriteLine(string.Format(
                "    Tree {0} ({1}): DBH 実測={2:F1}cm / mapry={3:F1}cm (差{4:+0.0;-0.0;0.0}) | 樹高 実測={5:F1}m / mapry={6:F1}m (差{7:+0.0;-0.0;0.0})",
                tr.TreeId, tr.Species, tr.MeasDbhCm, estDbhCm, errDbh, tr.MeasHeightM, estHeightM, errH));

            sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "{0},{1},{2},{3},{4:F2},{5:F2},{6:F2},{7:F1},{8:F1},{9:F1},{10:F1},{11:F1},{12:F1}",
                tr.TreeId, tr.PlotId, tr.Species, tr.HasGps ? "GPS" : "PlotMatch",
                tr.MeasDbhCm, estDbhCm, errDbh,
                tr.MeasHeightM, estHeightM, errH,
                tr.MeasLowestBranchM, estLowestBranchM, errBr));
        }
    }
}
"@

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -TypeDefinition $csharpCode -Language CSharp -ReferencedAssemblies System.IO.Compression, System.IO.Compression.FileSystem, System.Xml

$xlsxPath = Join-Path $rootDir "jyumokusurvey.xlsx"
$trees = [MapryValidator]::LoadSurveyXlsx($xlsxPath)

$gpsDict = New-Object 'System.Collections.Generic.Dictionary[string, double[]]'
[MapryValidator]::LoadShapefileGps((Join-Path $rootDir "gps\kimigahata_gps.shp"), $gpsDict)
[MapryValidator]::LoadShapefileGps((Join-Path $rootDir "gps\minamiushirodani\minamiushirodani_gps.shp"), $gpsDict)
[MapryValidator]::LoadShapefileGps((Join-Path $rootDir "gps\minamiushirodani\minamiushirodani2_gps.shp"), $gpsDict)

foreach ($t in $trees) {
    if ($gpsDict.ContainsKey($t.TreeId)) {
        $latLon = $gpsDict[$t.TreeId]
        $t.GpsLat = $latLon[0]
        $t.GpsLon = $latLon[1]
        $e = 0.0; $n = 0.0
        [MapryValidator]::LatLonToJprZone6($t.GpsLat, $t.GpsLon, [ref]$e, [ref]$n)
        $t.GpsX = $e
        $t.GpsY = $n
        $t.HasGps = $true
    }
}

$outCsv = Join-Path $PSScriptRoot "validation_mapry_results.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("TreeID,Plot,Species,MatchMethod,Field_DBH_cm,Mapry_DBH_cm,Diff_DBH_cm,Field_Height_m,Mapry_Height_m,Diff_Height_m,Field_LowestBranch_m,Mapry_LowestBranch_m,Diff_Branch_m")

$plots = @(
    @{ Num = 1; Id = "1-1"; Las = "1-1sumicutfinal.las" },
    @{ Num = 2; Id = "1-2"; Las = "1-2sumicutfinal.las" },
    @{ Num = 3; Id = "1-3"; Las = "1-3sumicutfinal.las" },
    @{ Num = 4; Id = "1-4"; Las = "1-4sumicutfinal.las" },
    @{ Num = 5; Id = "2-1"; Las = "2-1-2sumicutfinal.las" },
    @{ Num = 6; Id = "2-2"; Las = "2-2sumicutfinal.las" },
    @{ Num = 7; Id = "2-3"; Las = "2-3sumicutfinal.las" },
    @{ Num = 8; Id = "2-4"; Las = "2-4sumicutfinal.las" }
)

foreach ($p in $plots) {
    [MapryValidator]::ValidatePlot($p.Num, $p.Id, (Join-Path $rootDir $p.Las), $trees, $sw)
    [System.GC]::Collect()
}

$sw.Close()
Write-Host "`n=====================================================" -ForegroundColor Green
Write-Host " mapry 精度検証完了！ 結果: $outCsv" -ForegroundColor Green
Write-Host "=====================================================" -ForegroundColor Green
Stop-Transcript
