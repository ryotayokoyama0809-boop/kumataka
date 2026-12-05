$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "drone_void_comparison_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " ドローン(HiOmi/HiOmi1) vs mapry 連続林内空隙(2.0x2.0x0.5m) 比較" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class DroneVoidComparator
{
    public struct Pt2D { public double X, Y; public Pt2D(double x, double y) { X = x; Y = y; } }
    public struct Pt3D { public double X, Y, Z; public Pt3D(double x, double y, double z) { X = x; Y = y; Z = z; } }

    // WGS84 -> UTM Zone 53N (中央子午線 135°E)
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
                int nRec = br.ReadInt32();
                ushort hdrLen = br.ReadUInt16();
                ushort recLen = br.ReadUInt16();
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

    public static void WriteLas12(string path, List<Pt3D> pts, ushort plotNum, byte r, byte g, byte b)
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
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_DRONE"), sysId, 17); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("DRONE_VOID_20M"), genSw, 14); bw.Write(genSw);
            bw.Write((ushort)338); bw.Write((ushort)2026); bw.Write((ushort)227); bw.Write((uint)227);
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
                bw.Write((ushort)1000); bw.Write((byte)0x09); bw.Write((byte)1);
                bw.Write((sbyte)0); bw.Write((byte)0); bw.Write(plotNum);
                bw.Write((ushort)(r * 257)); bw.Write((ushort)(g * 257)); bw.Write((ushort)(b * 257));
            }
        }
    }

    public static string ProcessPlot(string plotId, int plotNum, List<Pt2D> poly, string[] droneLasFiles, string mapryVoxCsv, string outDir, StreamWriter sw)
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

        if (dronePts.Count < 100)
        {
            return string.Format("  Plot {0}: ドローン点群なし (pts={1})", plotId, dronePts.Count);
        }

        // 0.5m ボクセル空間構築 + DTM生成
        double vsize = 0.5;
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
        double[,] canopyMaxZ = new double[nx, ny];
        bool[,] inPlot = new bool[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            double cx = minX + (x + 0.5) * vsize, cy = minY + (y + 0.5) * vsize;
            inPlot[x, y] = PointInPoly(cx, cy, poly);
            if (colZs[x, y] != null && colZs[x, y].Count > 0)
            {
                colZs[x, y].Sort();
                dtm[x, y] = colZs[x, y][Math.Min(colZs[x, y].Count - 1, (int)(colZs[x, y].Count * 0.02))];
                canopyMaxZ[x, y] = colZs[x, y][colZs[x, y].Count - 1];
            }
            else { dtm[x, y] = double.MaxValue; canopyMaxZ[x, y] = double.MinValue; }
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
            if (canopyMaxZ[x, y] == double.MinValue)
            {
                double s = 0; int c = 0;
                for (int dx = -2; dx <= 2; dx++) for (int dy = -2; dy <= 2; dy++)
                {
                    int nx1 = x + dx, ny1 = y + dy;
                    if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && canopyMaxZ[nx1, ny1] > double.MinValue) { s += canopyMaxZ[nx1, ny1]; c++; }
                }
                canopyMaxZ[x, y] = c > 0 ? s / c : dtm[x, y];
            }
        }

        // 2.0m x 2.0m x 0.5m (4x4x1 ボクセル) 空隙判定 + 地表(0.2-2.0m)からの3D連結BFS
        // ※ 各柱の樹冠上端 (canopyMaxZ) より上（空）は除外し、樹林内のみを評価
        bool[,,] isOpen20 = new bool[nx, ny, nz];
        bool[,,] isReach = new bool[nx, ny, nz];
        var q = new Queue<int[]>();
        int totalAir = 0;

        for (int x = 0; x <= nx - 4; x++) for (int y = 0; y <= ny - 4; y++) for (int z = 0; z < nz; z++)
        {
            double vz = dMinZ + (z + 0.5) * vsize;
            bool allInAndEmpty = true;
            for (int dx = 0; dx < 4 && allInAndEmpty; dx++) for (int dy = 0; dy < 4 && allInAndEmpty; dy++)
            {
                if (!inPlot[x + dx, y + dy] || solid[x + dx, y + dy, z] || vz > canopyMaxZ[x + dx, y + dy]) allInAndEmpty = false;
            }
            if (allInAndEmpty)
            {
                for (int dx = 0; dx < 4; dx++) for (int dy = 0; dy < 4; dy++) isOpen20[x + dx, y + dy, z] = true;
            }
        }

        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (!inPlot[x, y]) continue;
            for (int z = 0; z < nz; z++)
            {
                double vz = dMinZ + (z + 0.5) * vsize;
                double hag = vz - dtm[x, y];
                if (hag >= 0.2 && vz <= canopyMaxZ[x, y] && !solid[x, y, z]) totalAir++;
                if (isOpen20[x, y, z] && hag >= 0.2 && hag <= 2.0)
                {
                    isReach[x, y, z] = true;
                    q.Enqueue(new[] { x, y, z });
                }
            }
        }

        int[] dxs = { 1, -1, 0, 0, 0, 0 }, dys = { 0, 0, 1, -1, 0, 0 }, dzs = { 0, 0, 0, 0, 1, -1 };
        while (q.Count > 0)
        {
            var cur = q.Dequeue();
            for (int k = 0; k < 6; k++)
            {
                int nx1 = cur[0] + dxs[k], ny1 = cur[1] + dys[k], nz1 = cur[2] + dzs[k];
                if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && nz1 >= 0 && nz1 < nz)
                {
                    if (isOpen20[nx1, ny1, nz1] && !isReach[nx1, ny1, nz1])
                    {
                        isReach[nx1, ny1, nz1] = true;
                        q.Enqueue(new[] { nx1, ny1, nz1 });
                    }
                }
            }
        }

        int droneReachVox = 0;
        var voidPts = new List<Pt3D>();
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) for (int z = 0; z < nz; z++)
        {
            if (isReach[x, y, z])
            {
                droneReachVox++;
                voidPts.Add(new Pt3D(minX + (x + 0.5) * vsize, minY + (y + 0.5) * vsize, dMinZ + (z + 0.5) * vsize));
            }
        }
        string lasOut = Path.Combine(outDir, "las_cloudcompare");
        if (!Directory.Exists(lasOut)) Directory.CreateDirectory(lasOut);
        // CloudCompareでmapryと重ねて見やすいように、平面直角座標第6系(JPR6)に変換＋ジオイド高(-37.0m)補正して書き出す
        var droneJpr = new List<Pt3D>(dronePts.Count);
        foreach (var p in dronePts) { double jx, jy; Utm53NToJpr6(p.X, p.Y, out jx, out jy); droneJpr.Add(new Pt3D(jx, jy, p.Z - 37.0)); }
        var voidJpr = new List<Pt3D>(voidPts.Count);
        foreach (var p in voidPts) { double jx, jy; Utm53NToJpr6(p.X, p.Y, out jx, out jy); voidJpr.Add(new Pt3D(jx, jy, p.Z - 37.0)); }
        WriteLas12(Path.Combine(lasOut, string.Format("Plot{0}_{1}_Drone_Cropped_JPR6.las", plotNum, plotId)), droneJpr, (ushort)plotNum, 200, 200, 200);
        WriteLas12(Path.Combine(lasOut, string.Format("Plot{0}_{1}_Drone_Void20m_JPR6.las", plotNum, plotId)), voidJpr, (ushort)plotNum, 0, 220, 255);

        // mapry の v8 結果を読み込み
        int mapryAir = 0, mapryReach = 0;
        if (File.Exists(mapryVoxCsv))
        {
            using (var sr = new StreamReader(mapryVoxCsv))
            {
                sr.ReadLine();
                string line;
                while ((line = sr.ReadLine()) != null)
                {
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    var sp = line.Split(',');
                    if (sp.Length >= 6)
                    {
                        mapryAir++;
                        if (sp[5].Trim() == "1") mapryReach++;
                    }
                }
            }
        }

        double dVol = droneReachVox * 0.125;
        double mVol = mapryReach * 0.125;
        double dPct = totalAir > 0 ? droneReachVox * 100.0 / totalAir : 0;
        double mPct = mapryAir > 0 ? mapryReach * 100.0 / mapryAir : 0;

        sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2},{3},{4:F1},{5:F1},{6},{7},{8:F1},{9:F1}",
            plotId, dronePts.Count, totalAir, droneReachVox, dVol, dPct, mapryAir, mapryReach, mVol, mPct));

        return string.Format(
            "  Plot {0}: ドローン={1:N0}点, 連続空隙={2:F1}m³ ({3:F1}%) | mapry=連続空隙={4:F1}m³ ({5:F1}%)",
            plotId, dronePts.Count, dVol, dPct, mVol, mPct);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$shps = @(
    (Join-Path $rootDir "gps\kimigahata_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani2_gps.shp")
)
$gpsDict = [DroneVoidComparator]::LoadAllGpsUtm53N($shps)

$droneLasFiles = @()
foreach ($sub in @("HiOmi", "HiOmi1")) {
    $tdir = Join-Path $rootDir "$sub\lidars\terra_las_1_4"
    if (Test-Path $tdir) {
        $droneLasFiles += (Get-ChildItem -Path $tdir -Filter "*.las" | Select-Object -ExpandProperty FullName)
    }
}
Write-Host "Loaded $($droneLasFiles.Count) drone LAS tiles." -ForegroundColor Gray

$outCsv = Join-Path $PSScriptRoot "drone_vs_mapry_void_comparison.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,Drone_Pts,Drone_AirVox,Drone_Reach20mVox,Drone_VoidVol_m3,Drone_VoidPct,Mapry_AirVox,Mapry_Reach20mVox,Mapry_VoidVol_m3,Mapry_VoidPct")

$plotDefs = @(
    @{ Id = "1-1"; Num = 1; Corners = @("10001","10002","10003","10004") },
    @{ Id = "1-2"; Num = 2; Corners = @("20001","20002","20003","20004") },
    @{ Id = "1-3"; Num = 3; Corners = @("30001","30002","30003","30004") },
    @{ Id = "1-4"; Num = 4; Corners = @("40001","40002","40003","40004") },
    @{ Id = "2-2"; Num = 6; Corners = @("21001","21002","21003","21004") },
    @{ Id = "2-3"; Num = 7; Corners = @("31001","31002","31003","31004") },
    @{ Id = "2-4"; Num = 8; Corners = @("41001","41002","41003","41004") }
)

$v8Dir = Join-Path $rootDir "analysis_v8_20m_square"
foreach ($p in $plotDefs) {
    $poly = New-Object 'System.Collections.Generic.List[DroneVoidComparator+Pt2D]'
    foreach ($c in $p.Corners) {
        if ($gpsDict.ContainsKey($c)) { $poly.Add($gpsDict[$c]) }
    }
    if ($poly.Count -eq 4) {
        $mapryCsv = Join-Path $v8Dir "$($p.Id)_voxel_v8_20m.csv"
        $msg = [DroneVoidComparator]::ProcessPlot($p.Id, $p.Num, $poly, $droneLasFiles, $mapryCsv, $PSScriptRoot, $sw)
        Write-Host $msg -ForegroundColor Green
    }
}

$sw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 比較完了！ 結果CSV: $outCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
