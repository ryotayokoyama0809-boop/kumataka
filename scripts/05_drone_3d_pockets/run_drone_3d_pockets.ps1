$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "drone_3d_pockets_log.txt"
Start-Transcript -Path $logFile -Force

# ==========================================================
# 基本パラメータ (感度分析用にここを変更可能)
# ==========================================================
$VOXEL_SIZE    = 0.5   # 最小ボクセルサイズ (m) -> 0.125 m^3
$WIN_XY        = 5     # 通過可能ウィンドウ水平サイズ (5 -> 2.5m, 4 -> 2.0m)
$WIN_Z         = 2     # 通過可能ウィンドウ垂直サイズ (2 -> 1.0m, 1 -> 0.5m)
$NEIGHBOR_MODE = 6     # 連結近傍 (6 = 面接触のみ, 18 = 辺接触含む)
$MIN_HAG       = 2.0   # ROI下限: 地上2.0m以上 (2.0m以下との接続は下端<=2.5mで判定)

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " UAV LiDAR 3D連続空隙ポケット解析 (Configuration Space方式)" -ForegroundColor Cyan
Write-Host (" パラメータ: Voxel={0}m | Window={1}x{1}x{2} ({3:F1}x{3:F1}x{4:F1}m) | {5}近傍 | 下限HAG>={6}m" -f `
    $VOXEL_SIZE, $WIN_XY, $WIN_Z, ($WIN_XY*$VOXEL_SIZE), ($WIN_Z*$VOXEL_SIZE), $NEIGHBOR_MODE, $MIN_HAG) -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class VoidPocketAnalyzer
{
    public struct Pt2D { public double X, Y; public Pt2D(double x, double y) { X = x; Y = y; } }
    public struct Pt3D { public double X, Y, Z; public Pt3D(double x, double y, double z) { X = x; Y = y; Y = y; Z = z; } }
    public struct LasPt {
        public double X, Y, Z; public ushort Intensity; public byte R, G, B;
        public LasPt(double x, double y, double z, ushort inten, byte r, byte g, byte b) {
            X = x; Y = y; Z = z; Intensity = inten; R = r; G = g; B = b;
        }
    }

    public static void LatLonToUtm53N(double latDeg, double lonDeg, out double easting, out double northing)
    {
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

    public static void LatLonToJprZone6(double latDeg, double lonDeg, out double eastingX, out double northingY)
    {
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

    public static void Utm53NToJpr6(double utmE, double utmN, out double jprX, out double jprY)
    {
        double a = 6378137.0, f = 1.0 / 298.257223563, k0 = 0.9996;
        double e2 = f * (2.0 - f), e1 = (1.0 - Math.Sqrt(1.0 - e2)) / (1.0 + Math.Sqrt(1.0 - e2));
        double x = utmE - 500000.0, y = utmN;
        double M = y / k0;
        double mu = M / (a * (1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0));
        double phi1 = mu + (3.0 * e1 / 2.0 - 27.0 * Math.Pow(e1, 3) / 32.0) * Math.Sin(2 * mu)
                         + (21.0 * e1 * e1 / 16.0 - 55.0 * Math.Pow(e1, 4) / 32.0) * Math.Sin(4 * mu)
                         + (151.0 * Math.Pow(e1, 3) / 96.0) * Math.Sin(6 * mu);
        double ep2 = e2 / (1.0 - e2);
        double C1 = ep2 * Math.Pow(Math.Cos(phi1), 2), T1 = Math.Pow(Math.Tan(phi1), 2);
        double N1 = a / Math.Sqrt(1.0 - e2 * Math.Sin(phi1) * Math.Sin(phi1));
        double R1 = a * (1.0 - e2) / Math.Pow(1.0 - e2 * Math.Sin(phi1) * Math.Sin(phi1), 1.5);
        double D = x / (N1 * k0);
        double lat = phi1 - (N1 * Math.Tan(phi1) / R1) * (D * D / 2.0 - (5.0 + 3.0 * T1 + 10.0 * C1 - 4.0 * C1 * C1 - 9.0 * ep2) * Math.Pow(D, 4) / 24.0);
        double lon = (135.0 * Math.PI / 180.0) + (D - (1.0 + 2.0 * T1 + C1) * Math.Pow(D, 3) / 6.0 + (5.0 - 2.0 * C1 + 28.0 * T1 - 3.0 * C1 * C1 + 8.0 * ep2 + 24.0 * T1 * T1) * Math.Pow(D, 5) / 120.0) / Math.Cos(phi1);
        LatLonToJprZone6(lat * 180.0 / Math.PI, lon * 180.0 / Math.PI, out jprX, out jprY);
    }

    public static Dictionary<string, Pt2D> LoadAllGpsUtm53N(string[] shpPaths)
    {
        var dict = new Dictionary<string, Pt2D>();
        foreach (var shpPath in shpPaths)
        {
            string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
            if (!File.Exists(shpPath) || !File.Exists(dbfPath)) continue;
            var pts = new List<double[]>();
            using (var fs = new FileStream(shpPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(100, SeekOrigin.Begin);
                while (fs.Position < fs.Length)
                {
                    br.ReadBytes(8);
                    int st = br.ReadInt32();
                    if (st == 1 || st == 11 || st == 21)
                    {
                        double lon = br.ReadDouble(), lat = br.ReadDouble();
                        if (st == 11) br.ReadBytes(16); else if (st == 21) br.ReadBytes(8);
                        pts.Add(new[] { lat, lon });
                    }
                    else break;
                }
            }
            using (var fs = new FileStream(dbfPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(4, SeekOrigin.Begin);
                int nRec = br.ReadInt32(); ushort hdrLen = br.ReadUInt16(); ushort recLen = br.ReadUInt16();
                fs.Seek(32, SeekOrigin.Begin);
                int fOff = 1, nameOff = -1, nameLen = 0;
                while (fs.Position < hdrLen - 1)
                {
                    byte[] fd = br.ReadBytes(32);
                    if (fd[0] == 0x0D) break;
                    string fn = Encoding.ASCII.GetString(fd, 0, 11).TrimEnd('\0').Trim();
                    int flen = fd[16];
                    if (fn.Equals("name", StringComparison.OrdinalIgnoreCase)) { nameOff = fOff; nameLen = flen; }
                    fOff += flen;
                }
                fs.Seek(hdrLen, SeekOrigin.Begin);
                for (int i = 0; i < Math.Min(nRec, pts.Count); i++)
                {
                    byte[] rec = br.ReadBytes(recLen);
                    string nm = (nameOff >= 0) ? Encoding.UTF8.GetString(rec, nameOff, nameLen).Trim() : "";
                    if (!string.IsNullOrEmpty(nm))
                    {
                        double e, n;
                        LatLonToUtm53N(pts[i][0], pts[i][1], out e, out n);
                        dict[nm] = new Pt2D(e, n);
                    }
                }
            }
        }
        return dict;
    }

    private static bool PointInPoly(double x, double y, List<Pt2D> poly)
    {
        bool inside = false;
        int n = poly.Count;
        for (int i = 0, j = n - 1; i < n; j = i++)
        {
            if (((poly[i].Y > y) != (poly[j].Y > y)) &&
                (x < (poly[j].X - poly[i].X) * (y - poly[i].Y) / (poly[j].Y - poly[i].Y + 1e-12) + poly[i].X))
                inside = !inside;
        }
        return inside;
    }

    public static void WriteLas12Color(string path, List<LasPt> pts, ushort plotNum)
    {
        if (pts == null || pts.Count == 0) return;
        double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
        double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;
        foreach (var p in pts)
        {
            if (p.X < minX) minX = p.X; if (p.X > maxX) maxX = p.X;
            if (p.Y < minY) minY = p.Y; if (p.Y > maxY) maxY = p.Y;
            if (p.Z < minZ) minZ = p.Z; if (p.Z > maxZ) maxZ = p.Z;
        }
        double xScale = 0.001, yScale = 0.001, zScale = 0.001;
        double xOffset = Math.Floor(minX), yOffset = Math.Floor(minY), zOffset = Math.Floor(minZ);
        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
        using (var bw = new BinaryWriter(fs))
        {
            bw.Write(new byte[] { 0x4C, 0x41, 0x53, 0x46 });
            bw.Write(plotNum); bw.Write((ushort)0); bw.Write(new byte[16]);
            bw.Write((byte)1); bw.Write((byte)2);
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_3DVOID"), sysId, 18); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("KUMATAKA_POCKETS"), genSw, 16); bw.Write(genSw);
            bw.Write((ushort)339); bw.Write((ushort)2026); bw.Write((ushort)227); bw.Write((uint)227);
            bw.Write((uint)0); bw.Write((byte)2); bw.Write((ushort)26);
            uint count = (uint)pts.Count;
            bw.Write(count); bw.Write(count); bw.Write((uint)0); bw.Write((uint)0); bw.Write((uint)0); bw.Write((uint)0);
            bw.Write(xScale); bw.Write(yScale); bw.Write(zScale);
            bw.Write(xOffset); bw.Write(yOffset); bw.Write(zOffset);
            bw.Write(maxX); bw.Write(minX); bw.Write(maxY); bw.Write(minY); bw.Write(maxZ); bw.Write(minZ);
            foreach (var p in pts)
            {
                bw.Write((int)Math.Round((p.X - xOffset) / xScale));
                bw.Write((int)Math.Round((p.Y - yOffset) / yScale));
                bw.Write((int)Math.Round((p.Z - zOffset) / zScale));
                bw.Write(p.Intensity); bw.Write((byte)0x09); bw.Write((byte)1);
                bw.Write((sbyte)0); bw.Write((byte)0); bw.Write(plotNum);
                bw.Write((ushort)(p.R * 257)); bw.Write((ushort)(p.G * 257)); bw.Write((ushort)(p.B * 257));
            }
        }
    }

    private static void LabelToRgb(int lbl, out byte r, out byte g, out byte b)
    {
        int h = (lbl * 73) % 360;
        double c = 220, x = c * (1 - Math.Abs((h / 60.0) % 2 - 1));
        double r1 = 0, g1 = 0, b1 = 0;
        if (h < 60) { r1 = c; g1 = x; }
        else if (h < 120) { r1 = x; g1 = c; }
        else if (h < 180) { g1 = c; b1 = x; }
        else if (h < 240) { g1 = x; b1 = c; }
        else if (h < 300) { r1 = x; b1 = c; }
        else { r1 = c; b1 = x; }
        r = (byte)(35 + r1); g = (byte)(35 + g1); b = (byte)(35 + b1);
    }

    public static string ProcessPlot(string plotId, int plotNum, List<Pt2D> poly, string[] droneLasFiles,
        double vsize, int winXY, int winZ, int neighborMode, double minHag,
        string outDir, StreamWriter sumSw, StreamWriter clusSw)
    {
        double minX = double.MaxValue, maxX = double.MinValue, minY = double.MaxValue, maxY = double.MinValue;
        foreach (var p in poly)
        {
            if (p.X < minX) minX = p.X; if (p.X > maxX) maxX = p.X;
            if (p.Y < minY) minY = p.Y; if (p.Y > maxY) maxY = p.Y;
        }

        var dronePts = new List<Pt3D>();
        foreach (var lasPath in droneLasFiles)
        {
            using (var fs = new FileStream(lasPath, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(24, SeekOrigin.Begin); byte vm = br.ReadByte(), vn = br.ReadByte();
                fs.Seek(96, SeekOrigin.Begin); uint off = br.ReadUInt32();
                fs.Seek(104, SeekOrigin.Begin); br.ReadByte(); ushort rlen = br.ReadUInt16();
                ulong npts = br.ReadUInt32();
                fs.Seek(131, SeekOrigin.Begin);
                double xs = br.ReadDouble(), ys = br.ReadDouble(), zs = br.ReadDouble();
                double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
                double lMaxX = br.ReadDouble(), lMinX = br.ReadDouble();
                double lMaxY = br.ReadDouble(), lMinY = br.ReadDouble();
                if (lMaxX < minX - 1.0 || lMinX > maxX + 1.0 || lMaxY < minY - 1.0 || lMinY > maxY + 1.0) continue;
                if (vm == 1 && vn >= 4 && npts == 0) { fs.Seek(247, SeekOrigin.Begin); npts = br.ReadUInt64(); }
                long act = (fs.Length - off) / rlen;
                if ((ulong)act < npts || npts == 0) npts = (ulong)act;

                byte[] chunk = new byte[rlen * 4096];
                fs.Seek(off, SeekOrigin.Begin);
                ulong rem = npts;
                while (rem > 0)
                {
                    int tr = (int)Math.Min(4096UL, rem);
                    int rd = fs.Read(chunk, 0, tr * rlen);
                    int pc = rd / rlen;
                    if (pc == 0) break;
                    for (int i = 0; i < pc; i++)
                    {
                        int o = i * rlen;
                        double px = BitConverter.ToInt32(chunk, o) * xs + xo;
                        if (px < minX || px > maxX) continue;
                        double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                        if (py < minY || py > maxY) continue;
                        if (!PointInPoly(px, py, poly)) continue;
                        double pz = BitConverter.ToInt32(chunk, o + 8) * zs + zo;
                        dronePts.Add(new Pt3D(px, py, pz));
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        if (dronePts.Count < 100) return string.Format("  Plot {0}: ドローン点群なし (pts={1})", plotId, dronePts.Count);

        // Step 1: 3Dボクセル化 (軸順: [x, y, z]) & ROIマスキング
        double dMinZ = double.MaxValue, dMaxZ = double.MinValue;
        foreach (var p in dronePts) { if (p.Z < dMinZ) dMinZ = p.Z; if (p.Z > dMaxZ) dMaxZ = p.Z; }

        int nx = (int)Math.Ceiling((maxX - minX) / vsize) + 2;
        int ny = (int)Math.Ceiling((maxY - minY) / vsize) + 2;
        int nz = (int)Math.Ceiling((dMaxZ - dMinZ) / vsize) + 2;

        var colZs = new List<double>[nx, ny];
        bool[,,] solid = new bool[nx, ny, nz];
        foreach (var p in dronePts)
        {
            int ix = Math.Min(nx - 1, Math.Max(0, (int)Math.Floor((p.X - minX) / vsize)));
            int iy = Math.Min(ny - 1, Math.Max(0, (int)Math.Floor((p.Y - minY) / vsize)));
            int iz = Math.Min(nz - 1, Math.Max(0, (int)Math.Floor((p.Z - dMinZ) / vsize)));
            solid[ix, iy, iz] = true;
            if (colZs[ix, iy] == null) colZs[ix, iy] = new List<double>();
            colZs[ix, iy].Add(p.Z);
        }

        double[,] dtm = new double[nx, ny];
        double[,] chm = new double[nx, ny];
        bool[,] inPlot = new bool[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            inPlot[x, y] = PointInPoly(minX + (x + 0.5) * vsize, minY + (y + 0.5) * vsize, poly);
            if (colZs[x, y] != null && colZs[x, y].Count > 0)
            {
                colZs[x, y].Sort();
                dtm[x, y] = colZs[x, y][Math.Min(colZs[x, y].Count - 1, (int)(colZs[x, y].Count * 0.02))];
                chm[x, y] = colZs[x, y][colZs[x, y].Count - 1];
            }
            else { dtm[x, y] = double.MaxValue; chm[x, y] = double.MinValue; }
        }
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (dtm[x, y] == double.MaxValue)
            {
                double s = 0; int c = 0;
                for (int dx = -2; dx <= 2; dx++) for (int dy = -2; dy <= 2; dy++)
                {
                    int nx1 = x + dx, ny1 = y + dy;
                    if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && dtm[nx1, ny1] < double.MaxValue) { s += dtm[nx1, ny1]; c++; }
                }
                dtm[x, y] = c > 0 ? s / c : dMinZ;
            }
            if (chm[x, y] == double.MinValue)
            {
                double s = 0; int c = 0;
                for (int dx = -2; dx <= 2; dx++) for (int dy = -2; dy <= 2; dy++)
                {
                    int nx1 = x + dx, ny1 = y + dy;
                    if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && chm[nx1, ny1] > double.MinValue) { s += chm[nx1, ny1]; c++; }
                }
                chm[x, y] = c > 0 ? s / c : dtm[x, y];
            }
        }

        // ROI内かつ空のボクセルのみ air[x,y,z] = true (ROI外や地面以下・樹冠上空は障害物扱い)
        bool[,,] air = new bool[nx, ny, nz];
        int totalAirVox = 0;
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (!inPlot[x, y]) continue;
            for (int z = 0; z < nz; z++)
            {
                double vz = dMinZ + (z + 0.5) * vsize;
                double hag = vz - dtm[x, y];
                if (hag >= minHag && vz <= chm[x, y] && !solid[x, y, z])
                {
                    air[x, y, z] = true;
                    totalAirVox++;
                }
            }
        }

        // Step 2: 収縮 (Configuration Space の代表点配列 core[x, y, z])
        // 原点オフセット整合: [x..x+winXY-1, y..y+winXY-1, z..z+winZ-1] がすべて air なら core[x,y,z] = true
        bool[,,] core = new bool[nx, ny, nz];
        for (int x = 0; x <= nx - winXY; x++)
        for (int y = 0; y <= ny - winXY; y++)
        for (int z = 0; z <= nz - winZ; z++)
        {
            bool ok = true;
            for (int dx = 0; dx < winXY && ok; dx++)
            for (int dy = 0; dy < winXY && ok; dy++)
            for (int dz = 0; dz < winZ && ok; dz++)
            {
                if (!air[x + dx, y + dy, z + dz]) ok = false;
            }
            if (ok) core[x, y, z] = true;
        }

        // Step 3: 代表点配列 core に対する 3D連結成分ラベリング (6近傍 or 18近傍)
        var nbrs = new List<int[]>();
        for (int dx = -1; dx <= 1; dx++)
        for (int dy = -1; dy <= 1; dy++)
        for (int dz = -1; dz <= 1; dz++)
        {
            int m = Math.Abs(dx) + Math.Abs(dy) + Math.Abs(dz);
            if (m == 0) continue;
            if (neighborMode == 6 && m == 1) nbrs.Add(new[] { dx, dy, dz });
            else if (neighborMode == 18 && m <= 2) nbrs.Add(new[] { dx, dy, dz });
        }

        int[,,] labels = new int[nx, ny, nz];
        var clusters = new List<List<int[]>>();
        var q = new Queue<int[]>();
        int curLabel = 0;

        for (int x = 0; x < nx; x++)
        for (int y = 0; y < ny; y++)
        for (int z = 0; z < nz; z++)
        {
            if (!core[x, y, z] || labels[x, y, z] != 0) continue;
            curLabel++;
            var clus = new List<int[]>();
            labels[x, y, z] = curLabel;
            q.Enqueue(new[] { x, y, z });
            while (q.Count > 0)
            {
                var c = q.Dequeue();
                clus.Add(c);
                foreach (var d in nbrs)
                {
                    int nx1 = c[0] + d[0], ny1 = c[1] + d[1], nz1 = c[2] + d[2];
                    if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && nz1 >= 0 && nz1 < nz)
                    {
                        if (core[nx1, ny1, nz1] && labels[nx1, ny1, nz1] == 0)
                        {
                            labels[nx1, ny1, nz1] = curLabel;
                            q.Enqueue(new[] { nx1, ny1, nz1 });
                        }
                    }
                }
            }
            clusters.Add(clus);
        }

        // Step 4: 地表(0.2~2.0m)に到達している連結成分のみを「連続林内空隙」として膨張復元 (樹冠上層の孤立ポケットは除外)
        var validClusterLabels = new HashSet<int>();
        for (int ci = 0; ci < clusters.Count; ci++)
        {
            bool reach = false;
            foreach (var c in clusters[ci])
            {
                double vz = dMinZ + (c[2] + 0.5) * vsize;
                if ((vz - dtm[c[0], c[1]]) <= 2.5) { reach = true; break; }
            }
            if (reach) validClusterLabels.Add(ci + 1);
        }

        int[,,] unionDilatedLabel = new int[nx, ny, nz];
        int totalPassableVox = 0;
        for (int x = 0; x < nx; x++)
        for (int y = 0; y < ny; y++)
        for (int z = 0; z < nz; z++)
        {
            int lbl = labels[x, y, z];
            if (lbl == 0 || !validClusterLabels.Contains(lbl)) continue;
            for (int dx = 0; dx < winXY; dx++)
            for (int dy = 0; dy < winXY; dy++)
            for (int dz = 0; dz < winZ; dz++)
            {
                int ax = x + dx, ay = y + dy, az = z + dz;
                if (ax < nx && ay < ny && az < nz)
                {
                    if (unionDilatedLabel[ax, ay, az] == 0) totalPassableVox++;
                    unionDilatedLabel[ax, ay, az] = lbl;
                }
            }
        }

        // 各クラスタの指標算出 (地表到達クラスタのみ)
        double maxClusterVol = 0, groundConnVol = 0;
        var coreLas = new List<LasPt>();
        var dilLas  = new List<LasPt>();

        for (int ci = 0; ci < clusters.Count; ci++)
        {
            int lbl = ci + 1;
            if (!validClusterLabels.Contains(lbl)) continue;
            var clus = clusters[ci];
            int minIx = int.MaxValue, maxIx = int.MinValue;
            int minIy = int.MaxValue, maxIy = int.MinValue;
            int minIz = int.MaxValue, maxIz = int.MinValue;
            double minHagC = double.MaxValue, maxHagC = double.MinValue;

            var xyZMap = new Dictionary<int, List<int>>();
            byte rCol, gCol, bCol;
            LabelToRgb(lbl, out rCol, out gCol, out bCol);

            foreach (var c in clus)
            {
                if (c[0] < minIx) minIx = c[0]; if (c[0] > maxIx) maxIx = c[0];
                if (c[1] < minIy) minIy = c[1]; if (c[1] > maxIy) maxIy = c[1];
                if (c[2] < minIz) minIz = c[2]; if (c[2] > maxIz) maxIz = c[2];
                double vz = dMinZ + (c[2] + 0.5) * vsize;
                double hag = vz - dtm[c[0], c[1]];
                if (hag < minHagC) minHagC = hag;
                if (hag > maxHagC) maxHagC = hag;

                int xyKey = (c[0] << 12) | c[1];
                List<int> zl;
                if (!xyZMap.TryGetValue(xyKey, out zl)) { zl = new List<int>(); xyZMap[xyKey] = zl; }
                zl.Add(c[2]);

                double jx, jy;
                Utm53NToJpr6(minX + (c[0] + 0.5) * vsize, minY + (c[1] + 0.5) * vsize, out jx, out jy);
                coreLas.Add(new LasPt(jx, jy, vz - 37.0, (ushort)Math.Min(65535, lbl), rCol, gCol, bCol));
            }

            // 独立膨張して実体積を算出
            var dilSet = new HashSet<ulong>();
            foreach (var c in clus)
            {
                for (int dx = 0; dx < winXY; dx++)
                for (int dy = 0; dy < winXY; dy++)
                for (int dz = 0; dz < winZ; dz++)
                {
                    ulong k = ((ulong)(uint)(c[0] + dx) << 30) | ((ulong)(uint)(c[1] + dy) << 15) | (ulong)(uint)(c[2] + dz);
                    dilSet.Add(k);
                }
            }
            double realVol = dilSet.Count * (vsize * vsize * vsize);
            if (realVol > maxClusterVol) maxClusterVol = realVol;
            bool reachGnd = (minHagC <= 2.0);
            if (reachGnd) groundConnVol += realVol;

            double dX = (maxIx - minIx + winXY) * vsize;
            double dY = (maxIy - minIy + winXY) * vsize;
            double dZ = (maxIz - minIz + winZ) * vsize;

            // Z軸ランレングス (真下に連続降下できる最大距離)
            int maxRun = 1;
            var xyPts = new List<int[]>();
            foreach (var kv in xyZMap)
            {
                xyPts.Add(new[] { kv.Key >> 12, kv.Key & 0xFFF });
                var zl = kv.Value; zl.Sort();
                int run = 1;
                for (int k = 1; k < zl.Count; k++)
                {
                    if (zl[k] == zl[k - 1] + 1) { run++; if (run > maxRun) maxRun = run; }
                    else run = 1;
                }
            }
            double maxRunZ_m = (maxRun + winZ - 1) * vsize;

            // XY投影の最大水平径
            double maxHorizDist = 0;
            for (int a = 0; a < xyPts.Count; a++) for (int b = a + 1; b < xyPts.Count; b++)
            {
                double dx = (xyPts[a][0] - xyPts[b][0]) * vsize;
                double dy = (xyPts[a][1] - xyPts[b][1]) * vsize;
                double d = Math.Sqrt(dx * dx + dy * dy);
                if (d > maxHorizDist) maxHorizDist = d;
            }
            maxHorizDist += (winXY - 1) * vsize;

            clusSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "{0},{1},{2},{3},{4:F3},{5:F2},{6:F2},{7:F2},{8:F2},{9:F2},{10:F2},{11:F2},{12}",
                plotId, lbl, clus.Count, dilSet.Count, realVol, dX, dY, dZ, maxHorizDist, maxRunZ_m, minHagC, maxHagC, reachGnd ? 1 : 0));
        }

        // 膨張復元後LAS書き出し
        for (int x = 0; x < nx; x++)
        for (int y = 0; y < ny; y++)
        for (int z = 0; z < nz; z++)
        {
            int lbl = unionDilatedLabel[x, y, z];
            if (lbl == 0) continue;
            byte rCol, gCol, bCol;
            LabelToRgb(lbl, out rCol, out gCol, out bCol);
            double jx, jy;
            Utm53NToJpr6(minX + (x + 0.5) * vsize, minY + (y + 0.5) * vsize, out jx, out jy);
            double vz = dMinZ + (z + 0.5) * vsize;
            dilLas.Add(new LasPt(jx, jy, vz - 37.0, (ushort)Math.Min(65535, lbl), rCol, gCol, bCol));
        }

        string lasDir = Path.Combine(outDir, "las_cloudcompare");
        if (!Directory.Exists(lasDir)) Directory.CreateDirectory(lasDir);
        WriteLas12Color(Path.Combine(lasDir, string.Format("Plot{0}_{1}_Core_Labeled_JPR6.las", plotNum, plotId)), coreLas, (ushort)plotNum);
        WriteLas12Color(Path.Combine(lasDir, string.Format("Plot{0}_{1}_Dilated_Labeled_JPR6.las", plotNum, plotId)), dilLas, (ushort)plotNum);

        double unitVol = vsize * vsize * vsize;
        double totalAirVol = totalAirVox * unitVol;
        double totalPassVol = totalPassableVox * unitVol;
        double passPct = totalAirVol > 0 ? totalPassVol * 100.0 / totalAirVol : 0;
        double top1Pct = totalPassVol > 0 ? maxClusterVol * 100.0 / totalPassVol : 0;

        sumSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2:F1},{3:F1},{4:F1},{5},{6:F1},{7:F1}",
            plotId, dronePts.Count, totalAirVol, totalPassVol, passPct, clusters.Count, maxClusterVol, top1Pct));

        return string.Format(
            "  Plot {0}: 総空気={1:F1}m³ | 通過可能空隙={2:F1}m³ ({3:F1}%) | クラスタ数={4}個 (最大ポケット={5:F1}m³, 占有率={6:F1}%)",
            plotId, totalAirVol, totalPassVol, passPct, clusters.Count, maxClusterVol, top1Pct);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$shps = @(
    (Join-Path $rootDir "gps\kimigahata_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani2_gps.shp")
)
$gpsDict = [VoidPocketAnalyzer]::LoadAllGpsUtm53N($shps)

$droneLasFiles = @()
foreach ($sub in @("HiOmi", "HiOmi1")) {
    $tdir = Join-Path $rootDir "$sub\lidars\terra_las_1_4"
    if (Test-Path $tdir) {
        $droneLasFiles += (Get-ChildItem -Path $tdir -Filter "*.las" | Select-Object -ExpandProperty FullName)
    }
}

$sumCsv  = Join-Path $PSScriptRoot "plot_pockets_summary.csv"
$clusCsv = Join-Path $PSScriptRoot "clusters_detail.csv"
$sumSw   = New-Object System.IO.StreamWriter($sumCsv, $false, [System.Text.Encoding]::UTF8)
$clusSw  = New-Object System.IO.StreamWriter($clusCsv, $false, [System.Text.Encoding]::UTF8)

$sumSw.WriteLine("Plot,Drone_Pts,Total_Air_m3,Passable_Void_m3,Passable_Void_Pct,Cluster_Count,Max_Cluster_Vol_m3,Top1_Share_Pct")
$clusSw.WriteLine("Plot,ClusterID,Core_Vox,Dilated_Vox,Real_Vol_m3,Delta_X_m,Delta_Y_m,Delta_Z_m,Max_Horiz_Span_m,Max_Z_RunLength_m,Min_HAG_m,Max_HAG_m,Reaches_Ground_2m")

$plotDefs = @(
    @{ Id = "1-1"; Num = 1; Corners = @("10001","10002","10003","10004") },
    @{ Id = "1-2"; Num = 2; Corners = @("20001","20002","20003","20004") },
    @{ Id = "1-3"; Num = 3; Corners = @("30001","30002","30003","30004") },
    @{ Id = "1-4"; Num = 4; Corners = @("40001","40002","40003","40004") },
    @{ Id = "2-2"; Num = 6; Corners = @("21001","21002","21003","21004") },
    @{ Id = "2-3"; Num = 7; Corners = @("31001","31002","31003","31004") },
    @{ Id = "2-4"; Num = 8; Corners = @("41001","41002","41003","41004") }
)

foreach ($p in $plotDefs) {
    $poly = New-Object 'System.Collections.Generic.List[VoidPocketAnalyzer+Pt2D]'
    foreach ($c in $p.Corners) { if ($gpsDict.ContainsKey($c)) { $poly.Add($gpsDict[$c]) } }
    if ($poly.Count -eq 4) {
        $msg = [VoidPocketAnalyzer]::ProcessPlot($p.Id, $p.Num, $poly, $droneLasFiles, `
            $VOXEL_SIZE, $WIN_XY, $WIN_Z, $NEIGHBOR_MODE, $MIN_HAG, $PSScriptRoot, $sumSw, $clusSw)
        Write-Host $msg -ForegroundColor Green
    }
}

$sumSw.Close(); $clusSw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 3D空隙ポケット解析完了！" -ForegroundColor Green
Write-Host " サマリーCSV : $sumCsv" -ForegroundColor Green
Write-Host " クラスタ詳細: $clusCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
