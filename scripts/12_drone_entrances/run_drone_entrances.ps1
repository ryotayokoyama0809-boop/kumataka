$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$logFile = Join-Path $PSScriptRoot "drone_entrances_log.txt"
Start-Transcript -Path $logFile -Force

$VOXEL_SIZE    = 0.5   # 0.5m ボクセル
$WIN_XY        = 4     # 4 -> 2.0m
$WIN_Z         = 2     # 2 -> 1.0m
$NEIGHBOR_MODE = 6     # 6近傍
$MIN_HAG       = 0.2   # 0.2m ~ 樹冠

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " 広域ドローン 4x4x2 full 林内入り口（樹冠ギャップ + 斜面横向き）抽出" -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class DroneEntranceAnalyzer
{
    public struct LasPt {
        public double X, Y, Z; public ushort Intensity; public byte R, G, B;
        public LasPt(double x, double y, double z, ushort inten, byte r, byte g, byte b) {
            X = x; Y = y; Z = z; Intensity = inten; R = r; G = g; B = b;
        }
    }

    public static void WriteLas12Color(string path, List<LasPt> pts, ushort siteId)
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
            bw.Write(siteId); bw.Write((ushort)0); bw.Write(new byte[16]);
            bw.Write((byte)1); bw.Write((byte)2);
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_ENTRANCE"), sysId, 20); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("KUMATAKA_GATEWAY"), genSw, 16); bw.Write(genSw);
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
                bw.Write((sbyte)0); bw.Write((byte)0); bw.Write(siteId);
                bw.Write((ushort)(p.R * 257)); bw.Write((ushort)(p.G * 257)); bw.Write((ushort)(p.B * 257));
            }
        }
    }

    public static void Jpr6ToUtm53N(double xEast, double yNorth, out double utmE, out double utmN)
    {
        double a = 6378137.0, f = 1.0 / 298.257222101, m0 = 0.9999;
        double lat0 = 36.0 * Math.PI / 180.0, lon0 = 136.0 * Math.PI / 180.0;
        double e2 = f * (2.0 - f), ep2 = e2 / (1.0 - e2);
        double c0 = 1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0;
        double c2 = 3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c4 = 15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0;
        double c6 = 35.0 * e2 * e2 * e2 / 3072.0;
        double M0 = a * (c0 * lat0 - c2 * Math.Sin(2 * lat0) + c4 * Math.Sin(4 * lat0) - c6 * Math.Sin(6 * lat0));
        double M = M0 + yNorth / m0;
        double mu = M / (a * c0);
        double e1 = (1.0 - Math.Sqrt(1.0 - e2)) / (1.0 + Math.Sqrt(1.0 - e2));
        double phi1 = mu + (3.0 * e1 / 2.0 - 27.0 * e1 * e1 * e1 / 32.0) * Math.Sin(2 * mu)
                         + (21.0 * e1 * e1 / 16.0 - 55.0 * e1 * e1 * e1 * e1 / 32.0) * Math.Sin(4 * mu)
                         + (151.0 * e1 * e1 * e1 / 96.0) * Math.Sin(6 * mu);
        double sin1 = Math.Sin(phi1), cos1 = Math.Cos(phi1), tan1 = Math.Tan(phi1);
        double N1 = a / Math.Sqrt(1.0 - e2 * sin1 * sin1);
        double R1 = a * (1.0 - e2) / Math.Pow(1.0 - e2 * sin1 * sin1, 1.5);
        double T1 = tan1 * tan1, C1 = ep2 * cos1 * cos1;
        double D = xEast / (N1 * m0);
        double lat = phi1 - (N1 * tan1 / R1) * (D * D / 2.0 - (5.0 + 3.0 * T1 + 10.0 * C1 - 4.0 * C1 * C1 - 9.0 * ep2) * Math.Pow(D, 4) / 24.0);
        double lon = lon0 + (D - (1.0 + 2.0 * T1 + C1) * D * D * D / 6.0 + (5.0 - 2.0 * C1 + 28.0 * T1 - 3.0 * C1 * C1 + 8.0 * ep2 + 24.0 * T1 * T1) * Math.Pow(D, 5) / 120.0) / cos1;

        double k0 = 0.9996, uLon0 = 135.0 * Math.PI / 180.0;
        double fW = 1.0 / 298.257223563, e2W = fW * (2.0 - fW), ep2W = e2W / (1.0 - e2W);
        double sinL = Math.Sin(lat), cosL = Math.Cos(lat), tanL = Math.Tan(lat);
        double NW = a / Math.Sqrt(1.0 - e2W * sinL * sinL), TW = tanL * tanL, CW = ep2W * cosL * cosL, AW = (lon - uLon0) * cosL;
        double MW = a * ((1.0 - e2W / 4.0 - 3.0 * e2W * e2W / 64.0) * lat - (3.0 * e2W / 8.0 + 3.0 * e2W * e2W / 32.0) * Math.Sin(2 * lat) + (15.0 * e2W * e2W / 256.0) * Math.Sin(4 * lat));
        utmE = 500000.0 + k0 * NW * (AW + (1 - TW + CW) * AW * AW * AW / 6.0 + (5 - 18 * TW + TW * TW + 72 * CW - 58 * ep2W) * Math.Pow(AW, 5) / 120.0);
        utmN = k0 * (MW + NW * tanL * (AW * AW / 2.0 + (5 - TW + 9 * CW + 4 * CW * CW) * Math.Pow(AW, 4) / 24.0));
    }

    public static string ProcessSite(string siteName, ushort siteId, string[] lasFiles,
        double vsize, int winXY, int winZ, int neighborMode, double minHag,
        string outDir, StreamWriter sumSw)
    {
        Console.WriteLine("  [" + siteName + "] タイル数=" + lasFiles.Length + " を読み込み中...");
        double gMinX = double.MaxValue, gMaxX = double.MinValue;
        double gMinY = double.MaxValue, gMaxY = double.MinValue;
        double gMinZ = double.MaxValue, gMaxZ = double.MinValue;

        foreach (var path in lasFiles)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(179, SeekOrigin.Begin);
                double maxX = br.ReadDouble(), minX = br.ReadDouble();
                double maxY = br.ReadDouble(), minY = br.ReadDouble();
                double maxZ = br.ReadDouble(), minZ = br.ReadDouble();
                if (minX < gMinX) gMinX = minX; if (maxX > gMaxX) gMaxX = maxX;
                if (minY < gMinY) gMinY = minY; if (maxY > gMaxY) gMaxY = maxY;
                if (minZ < gMinZ) gMinZ = minZ; if (maxZ > gMaxZ) gMaxZ = maxZ;
            }
        }

        int nx = (int)Math.Ceiling((gMaxX - gMinX) / vsize) + 2;
        int ny = (int)Math.Ceiling((gMaxY - gMinY) / vsize) + 2;

        float[,] rawMinZ = new float[nx, ny];
        float[,] rawMaxZ = new float[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) { rawMinZ[x, y] = float.MaxValue; rawMaxZ[x, y] = float.MinValue; }

        int tileIdx = 0;
        foreach (var path in lasFiles)
        {
            tileIdx++;
            Console.WriteLine(string.Format("    Pass 1 (DTM/CHM): Tile {0}/{1}", tileIdx, lasFiles.Length));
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
                        double pz = BitConverter.ToInt32(chunk, o + 8) * zs + zo;
                        int ix = Math.Min(nx - 1, Math.Max(0, (int)Math.Floor((px - gMinX) / vsize)));
                        int iy = Math.Min(ny - 1, Math.Max(0, (int)Math.Floor((py - gMinY) / vsize)));
                        float fz = (float)pz;
                        if (fz < rawMinZ[ix, iy]) rawMinZ[ix, iy] = fz;
                        if (fz > rawMaxZ[ix, iy]) rawMaxZ[ix, iy] = fz;
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        bool[,] hasPt = new bool[nx, ny];
        float[,] dtm = new float[nx, ny];
        float[,] chm = new float[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (rawMinZ[x, y] < float.MaxValue) { hasPt[x, y] = true; dtm[x, y] = rawMinZ[x, y]; chm[x, y] = rawMaxZ[x, y]; }
            else { dtm[x, y] = float.MaxValue; chm[x, y] = float.MinValue; }
        }
        float[,] smoothDtm = new float[nx, ny];
        bool[,] validArea = new bool[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            float minLocal = float.MaxValue;
            float sumChm = 0; int cntNb = 0;
            for (int dx = -3; dx <= 3; dx++) for (int dy = -3; dy <= 3; dy++)
            {
                int nx1 = x + dx, ny1 = y + dy;
                if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && hasPt[nx1, ny1])
                {
                    if (dtm[nx1, ny1] < minLocal) minLocal = dtm[nx1, ny1];
                    sumChm += chm[nx1, ny1];
                    cntNb++;
                }
            }
            smoothDtm[x, y] = minLocal;
            if (!hasPt[x, y] && cntNb >= 25) chm[x, y] = sumChm / cntNb;
            if (cntNb >= 20) validArea[x, y] = true;
        }
        bool[,] inRoiXY = new bool[nx, ny];
        for (int x = 20; x < nx - 20; x++) for (int y = 20; y < ny - 20; y++)
        {
            if (!validArea[x, y]) continue;
            bool edge = false;
            for (int dx = -20; dx <= 20 && !edge; dx++) for (int dy = -20; dy <= 20 && !edge; dy++)
                if (!validArea[x + dx, y + dy]) edge = true;
            if (!edge) inRoiXY[x, y] = true;
        }

        int[,] zBase = new int[nx, ny];
        byte[,] zLen = new byte[nx, ny];
        ulong[,] solidLo = new ulong[nx, ny];
        ulong[,] solidHi = new ulong[nx, ny];

        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (!inRoiXY[x, y] || smoothDtm[x, y] == float.MaxValue || chm[x, y] <= smoothDtm[x, y] + minHag) continue;
            int zb = (int)Math.Floor((smoothDtm[x, y] + minHag - gMinZ) / vsize);
            int ze = (int)Math.Floor((chm[x, y] - gMinZ) / vsize);
            int len = Math.Min(128, Math.Max(0, ze - zb + 1));
            zBase[x, y] = zb;
            zLen[x, y] = (byte)len;
        }

        tileIdx = 0;
        foreach (var path in lasFiles)
        {
            tileIdx++;
            Console.WriteLine(string.Format("    Pass 2 (3Dボクセル化): Tile {0}/{1}", tileIdx, lasFiles.Length));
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
                        int ix = (int)Math.Floor((px - gMinX) / vsize);
                        int iy = (int)Math.Floor((py - gMinY) / vsize);
                        if (ix < 0 || ix >= nx || iy < 0 || iy >= ny) continue;
                        int len = zLen[ix, iy];
                        if (len == 0) continue;
                        double pz = BitConverter.ToInt32(chunk, o + 8) * zs + zo;
                        int iz = (int)Math.Floor((pz - gMinZ) / vsize);
                        int b = iz - zBase[ix, iy];
                        if (b >= 0 && b < len)
                        {
                            if (b < 64) solidLo[ix, iy] |= (1UL << b);
                            else solidHi[ix, iy] |= (1UL << (b - 64));
                        }
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        // 各XY列の最上端solidボクセル (iz) を記録 (樹冠ギャップ判定用)
        int[,] topSolidIz = new int[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            topSolidIz[x, y] = -1;
            int len = zLen[x, y];
            if (len == 0) continue;
            int zb = zBase[x, y];
            for (int b = len - 1; b >= 0; b--)
            {
                bool s = (b < 64) ? ((solidLo[x, y] & (1UL << b)) != 0) : ((solidHi[x, y] & (1UL << (b - 64))) != 0);
                if (s) { topSolidIz[x, y] = zb + b; break; }
            }
        }

        Func<int, int, int, bool> isAirWorld = (x, y, iz) => {
            int len = zLen[x, y];
            if (len == 0) return false;
            int b = iz - zBase[x, y];
            if (b < 0 || b >= len) return false;
            if (b < 64) return (solidLo[x, y] & (1UL << b)) == 0;
            return (solidHi[x, y] & (1UL << (b - 64))) == 0;
        };

        // 外部の開放空間 (上空・森林外) かどうか判定: inRoiXY外 または iz > CHM(ze)
        Func<int, int, int, bool> isOpenSkyAt = (x, y, iz) => {
            if (x < 0 || x >= nx || y < 0 || y >= ny) return true;
            if (!inRoiXY[x, y]) return true;
            int len = zLen[x, y];
            if (len == 0) return true; // 樹高0.2m以下の裸地
            int ze = zBase[x, y] + len - 1;
            return iz > ze;
        };

        // Step 2: 収縮 (4x4x2)
        Console.WriteLine("    Step 2: 3D Binary Erosion (4x4x2)...");
        ulong[,] coreLo = new ulong[nx, ny];
        ulong[,] coreHi = new ulong[nx, ny];
        for (int x = 0; x <= nx - winXY; x++)
        for (int y = 0; y <= ny - winXY; y++)
        {
            int len0 = zLen[x, y];
            if (len0 == 0) continue;
            int zb0 = zBase[x, y];
            for (int b = 0; b <= len0 - winZ; b++)
            {
                int iz0 = zb0 + b;
                bool ok = true;
                for (int dx = 0; dx < winXY && ok; dx++)
                for (int dy = 0; dy < winXY && ok; dy++)
                for (int dz = 0; dz < winZ && ok; dz++)
                {
                    if (!isAirWorld(x + dx, y + dy, iz0 + dz)) ok = false;
                }
                if (ok)
                {
                    if (b < 64) coreLo[x, y] |= (1UL << b);
                    else coreHi[x, y] |= (1UL << (b - 64));
                }
            }
        }

        // Step 3: 6近傍ラベリング & 地表(<=2.0m)接続フィルタ
        Console.WriteLine("    Step 3: Connected Component Labeling & 地表到達フィルタ...");
        var nbrs = new[] {
            new[] {1,0,0}, new[] {-1,0,0},
            new[] {0,1,0}, new[] {0,-1,0},
            new[] {0,0,1}, new[] {0,0,-1}
        };
        ulong[,] visLo = new ulong[nx, ny];
        ulong[,] visHi = new ulong[nx, ny];
        ulong[,] validCoreLo = new ulong[nx, ny];
        ulong[,] validCoreHi = new ulong[nx, ny];
        ulong[,] dilUnionLo  = new ulong[nx, ny];
        ulong[,] dilUnionHi  = new ulong[nx, ny];

        Func<int, int, int, bool> isUnvisitedCore = (x, y, iz) => {
            if (x < 0 || x >= nx || y < 0 || y >= ny) return false;
            int len = zLen[x, y];
            if (len == 0) return false;
            int b = iz - zBase[x, y];
            if (b < 0 || b >= len) return false;
            if (b < 64) return ((coreLo[x, y] & (1UL << b)) != 0) && ((visLo[x, y] & (1UL << b)) == 0);
            return ((coreHi[x, y] & (1UL << (b - 64))) != 0) && ((visHi[x, y] & (1UL << (b - 64))) == 0);
        };
        Action<int, int, int> markVis = (x, y, iz) => {
            int b = iz - zBase[x, y];
            if (b < 64) visLo[x, y] |= (1UL << b);
            else visHi[x, y] |= (1UL << (b - 64));
        };

        var q = new Queue<int[]>();
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (coreLo[x, y] == 0 && coreHi[x, y] == 0) continue;
            int len = zLen[x, y], zb = zBase[x, y];
            for (int b = 0; b < len; b++)
            {
                int iz0 = zb + b;
                if (!isUnvisitedCore(x, y, iz0)) continue;
                var clus = new List<int[]>();
                markVis(x, y, iz0);
                q.Enqueue(new[] { x, y, iz0 });
                while (q.Count > 0)
                {
                    var c = q.Dequeue();
                    clus.Add(c);
                    foreach (var d in nbrs)
                    {
                        int nx1 = c[0] + d[0], ny1 = c[1] + d[1], nz1 = c[2] + d[2];
                        if (isUnvisitedCore(nx1, ny1, nz1)) { markVis(nx1, ny1, nz1); q.Enqueue(new[] { nx1, ny1, nz1 }); }
                    }
                }
                bool reachesGround = false;
                foreach (var c in clus)
                {
                    double wz = gMinZ + (c[2] + 0.5) * vsize;
                    if ((wz - smoothDtm[c[0], c[1]]) <= 2.0) { reachesGround = true; break; }
                }
                if (!reachesGround) continue;

                foreach (var c in clus)
                {
                    int bc = c[2] - zBase[c[0], c[1]];
                    if (bc < 64) validCoreLo[c[0], c[1]] |= (1UL << bc);
                    else validCoreHi[c[0], c[1]] |= (1UL << (bc - 64));

                    for (int dx = 0; dx < winXY; dx++)
                    for (int dy = 0; dy < winXY; dy++)
                    for (int dz = 0; dz < winZ; dz++)
                    {
                        int ax = c[0] + dx, ay = c[1] + dy, az = c[2] + dz;
                        if (ax < nx && ay < ny)
                        {
                            int bd = az - zBase[ax, ay];
                            if (bd >= 0 && bd < zLen[ax, ay])
                            {
                                if (bd < 64) dilUnionLo[ax, ay] |= (1UL << bd);
                                else dilUnionHi[ax, ay] |= (1UL << (bd - 64));
                            }
                        }
                    }
                }
            }
        }

        // Step 4: 林内への入り口 (①樹冠ギャップ入口 / ②斜面・林縁の横向き入口) を抽出
        Console.WriteLine("    Step 4: 林内入り口 (樹冠ギャップ + 斜面横向き開口) 抽出...");
        bool[,] gapCol     = new bool[nx, ny]; // 2D XY ギャップ入口フラグ
        bool[,] lateralCol = new bool[nx, ny]; // 2D XY 横向き入口フラグ
        bool[,] hasVoidCol = new bool[nx, ny]; // 2D XY 連続空隙あり

        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (dilUnionLo[x, y] != 0 || dilUnionHi[x, y] != 0) hasVoidCol[x, y] = true;
        }

        var gapLas  = new List<LasPt>();
        var latLas  = new List<LasPt>();
        var combLas = new List<LasPt>();

        // ① 樹冠ギャップ入口: 2.0m×2.0m(4×4)全体で上空に樹冠(地上4.0m超のsolid)がなく、かつ連続空隙(hasVoidCol)に隣接・接続している箇所
        long gapCoreCount = 0, latCoreCount = 0;
        for (int x = 1; x <= nx - winXY - 1; x++)
        for (int y = 1; y <= ny - winXY - 1; y++)
        {
            bool allInRoi = true, isLowGap = true;
            double sumDtm = 0;
            for (int dx = 0; dx < winXY && allInRoi && isLowGap; dx++)
            for (int dy = 0; dy < winXY && allInRoi && isLowGap; dy++)
            {
                int cx = x + dx, cy = y + dy;
                if (!inRoiXY[cx, cy]) { allInRoi = false; break; }
                sumDtm += smoothDtm[cx, cy];
                if (topSolidIz[cx, cy] >= 0)
                {
                    double topHag = (gMinZ + (topSolidIz[cx, cy] + 0.5) * vsize) - smoothDtm[cx, cy];
                    if (topHag > 4.0) isLowGap = false;
                }
            }
            if (!allInRoi || !isLowGap) continue;

            // 周囲(または直下)が連続林内空隙(hasVoidCol)に接続しているか確認
            bool adjVoid = false;
            for (int dx = -1; dx <= winXY && !adjVoid; dx++)
            for (int dy = -1; dy <= winXY && !adjVoid; dy++)
            {
                if (hasVoidCol[x + dx, y + dy]) adjVoid = true;
            }
            if (!adjVoid) continue;

            gapCoreCount++;
            for (int dx = 0; dx < winXY; dx++) for (int dy = 0; dy < winXY; dy++) gapCol[x + dx, y + dy] = true;
            double wx = gMinX + (x + winXY * 0.5) * vsize;
            double wy = gMinY + (y + winXY * 0.5) * vsize;
            double wz = (sumDtm / (winXY * winXY)) + 2.5;
            gapLas.Add(new LasPt(wx, wy, wz, 1, 0, 220, 255));
            combLas.Add(new LasPt(wx, wy, wz, 1, 0, 220, 255));
        }

        // ② 斜面・林縁の横向き入口: 樹冠下にあるが、横方向先が外部開放空間(iz > CHM)に抜ける
        int[,] hDirs = new int[,] { {1,0}, {-1,0}, {0,1}, {0,-1} };
        for (int x = 0; x <= nx - winXY; x++)
        for (int y = 0; y <= ny - winXY; y++)
        {
            if (validCoreLo[x, y] == 0 && validCoreHi[x, y] == 0) continue;
            int len = zLen[x, y], zb = zBase[x, y];
            int maxTopSolid = -1;
            for (int dx = 0; dx < winXY; dx++)
            for (int dy = 0; dy < winXY; dy++)
            {
                if (topSolidIz[x + dx, y + dy] > maxTopSolid) maxTopSolid = topSolidIz[x + dx, y + dy];
            }

            for (int b = 0; b < len; b++)
            {
                bool vc = (b < 64) ? ((validCoreLo[x, y] & (1UL << b)) != 0) : ((validCoreHi[x, y] & (1UL << (b - 64))) != 0);
                if (!vc) continue;
                int iz = zb + b;
                if (maxTopSolid < iz + winZ) continue; // 上空に樹冠がない場合は①側

                bool isLat = false;
                for (int d = 0; d < 4 && !isLat; d++)
                {
                    int sx = x + hDirs[d, 0] * winXY;
                    int sy = y + hDirs[d, 1] * winXY;
                    bool openNeighbor = true;
                    for (int dx = 0; dx < winXY && openNeighbor; dx++)
                    for (int dy = 0; dy < winXY && openNeighbor; dy++)
                    {
                        int nx2 = sx + dx, ny2 = sy + dy;
                        // 計測範囲外(エッジ)は除外し、計測範囲内の実地形・林冠ギャップへの開口のみを抽出
                        if (nx2 < 0 || nx2 >= nx || ny2 < 0 || ny2 >= ny || !inRoiXY[nx2, ny2]) { openNeighbor = false; break; }
                        for (int dz = 0; dz < winZ && openNeighbor; dz++)
                        {
                            if (!isOpenSkyAt(nx2, ny2, iz + dz)) openNeighbor = false;
                        }
                    }
                    if (openNeighbor) isLat = true;
                }
                if (!isLat) continue;

                latCoreCount++;
                for (int dx = 0; dx < winXY; dx++) for (int dy = 0; dy < winXY; dy++) lateralCol[x + dx, y + dy] = true;
                double wx = gMinX + (x + winXY * 0.5) * vsize;
                double wy = gMinY + (y + winXY * 0.5) * vsize;
                double wz = gMinZ + (iz + winZ * 0.5) * vsize;
                latLas.Add(new LasPt(wx, wy, wz, 2, 255, 80, 20));
                combLas.Add(new LasPt(wx, wy, wz, 2, 255, 80, 20));
            }
        }

        // Step 5: 10m×10m メッシュ集計 CSV 出力
        int step10 = (int)Math.Round(10.0 / vsize);
        string gridCsv = Path.Combine(outDir, siteName + "_entrances_10m.csv");
        long totalForestCells10m = 0, gapCells10m = 0, latCells10m = 0, bothCells10m = 0;

        using (var gSw = new StreamWriter(gridCsv, false, Encoding.UTF8))
        {
            gSw.WriteLine("Grid10m_Center_UTM_X,Grid10m_Center_UTM_Y,Valid_Area_m2,Void_Cover_Pct,Gap_Entrance_Area_m2,Gap_Entrance_Pct,Lateral_Entrance_Area_m2,Lateral_Entrance_Pct,Any_Entrance_Pct,Dominant_Type");
            for (int gx = 0; gx < nx; gx += step10)
            for (int gy = 0; gy < ny; gy += step10)
            {
                int cntValid = 0, cntVoid = 0, cntGap = 0, cntLat = 0, cntAny = 0;
                for (int dx = 0; dx < step10 && gx + dx < nx; dx++)
                for (int dy = 0; dy < step10 && gy + dy < ny; dy++)
                {
                    int x = gx + dx, y = gy + dy;
                    if (!inRoiXY[x, y]) continue;
                    cntValid++;
                    if (hasVoidCol[x, y]) cntVoid++;
                    bool g = gapCol[x, y], l = lateralCol[x, y];
                    if (g) cntGap++;
                    if (l) cntLat++;
                    if (g || l) cntAny++;
                }
                if (cntValid >= 100) // 10m×10mの25%以上が有効森林
                {
                    totalForestCells10m++;
                    double vArea = cntValid * vsize * vsize;
                    double voidPct = cntVoid * 100.0 / cntValid;
                    double gArea = cntGap * vsize * vsize, gPct = cntGap * 100.0 / cntValid;
                    double lArea = cntLat * vsize * vsize, lPct = cntLat * 100.0 / cntValid;
                    double aPct  = cntAny * 100.0 / cntValid;

                    string dom = "None";
                    if (gPct >= 1.0 && lPct >= 1.0) { dom = "Both"; bothCells10m++; }
                    else if (gPct >= 1.0) { dom = "Gap"; gapCells10m++; }
                    else if (lPct >= 1.0) { dom = "Lateral"; latCells10m++; }

                    double ux = gMinX + (gx + step10 * 0.5) * vsize;
                    double uy = gMinY + (gy + step10 * 0.5) * vsize;
                    gSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                        "{0:F2},{1:F2},{2:F1},{3:F2},{4:F1},{5:F2},{6:F1},{7:F2},{8:F2},{9}",
                        ux, uy, vArea, voidPct, gArea, gPct, lArea, lPct, aPct, dom));
                }
            }
        }

        string lasDir = Path.Combine(outDir, "las_cloudcompare");
        if (!Directory.Exists(lasDir)) Directory.CreateDirectory(lasDir);
        WriteLas12Color(Path.Combine(lasDir, siteName + "_Gap_Entrances_UTM53N.las"), gapLas, siteId);
        WriteLas12Color(Path.Combine(lasDir, siteName + "_Lateral_Entrances_UTM53N.las"), latLas, siteId);
        WriteLas12Color(Path.Combine(lasDir, siteName + "_Combined_Entrances_UTM53N.las"), combLas, siteId);

        sumSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2},{3},{4},{5},{6}",
            siteName, totalForestCells10m, gapCells10m, latCells10m, bothCells10m, gapCoreCount, latCoreCount));

        return string.Format(
            "  [{0} 完了] 森林10mメッシュ={1}個 | ギャップ入口あり={2} | 横向き入口あり={3} | 両方={4} (Gapボクセル={5:N0}, Latボクセル={6:N0})",
            siteName, totalForestCells10m, gapCells10m + bothCells10m, latCells10m + bothCells10m, bothCells10m, gapCoreCount, latCoreCount);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$sumCsv = Join-Path $PSScriptRoot "entrances_sites_summary.csv"
$sumSw  = New-Object System.IO.StreamWriter($sumCsv, $false, [System.Text.Encoding]::UTF8)
$sumSw.WriteLine("Site,Total_Forest_10m_Cells,GapOnly_Cells,LateralOnly_Cells,Both_Cells,Gap_Core_Vox,Lateral_Core_Vox")

$sites = @(
    @{ Name = "HiOmi_SiteA";  Id = 1; Dir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4" },
    @{ Name = "HiOmi1_SiteB"; Id = 2; Dir = Join-Path $rootDir "HiOmi1\lidars\terra_las_1_4" }
)

foreach ($s in $sites) {
    if (Test-Path $s.Dir) {
        $tiles = @(Get-ChildItem -Path $s.Dir -Filter "*.las" | Where-Object { $_.Name -ne "cloud0_cut.las" } | Select-Object -ExpandProperty FullName)
        if ($s.Name -eq "HiOmi_SiteA") {
            $cutFile = @((Join-Path $s.Dir "cloud0_cut.las"), (Join-Path $rootDir "cloud0_cut.las")) | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($cutFile) {
                Write-Host "[OK] HiOmi_SiteA 用に cloud0_cut.las を採用 (cloud0.las を差し替え)" -ForegroundColor Green
                $tiles = @($tiles | Where-Object { [System.IO.Path]::GetFileName($_) -ne "cloud0.las" })
                $tiles += $cutFile
            }
        }
        $msg = [DroneEntranceAnalyzer]::ProcessSite($s.Name, [uint16]$s.Id, $tiles, `
            $VOXEL_SIZE, $WIN_XY, $WIN_Z, $NEIGHBOR_MODE, $MIN_HAG, $PSScriptRoot, $sumSw)
        Write-Host "`n$msg`n" -ForegroundColor Green
        [System.GC]::Collect()
    }
}
$sumSw.Close()

# ==============================================================================
# マップ描画 (①ギャップ単独 / ②横向き単独 / ③1枚統合)
# ==============================================================================
Add-Type -AssemblyName System.Drawing

function Draw-SingleEntranceMap($rows, $valSelector, $cLow, $cHigh, $title, $unitLabel, $outPng) {
    if ($rows.Count -eq 0) { return }
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum; $maxX = ($xs | Measure-Object -Maximum).Maximum
    $minY = ($ys | Measure-Object -Minimum).Minimum; $maxY = ($ys | Measure-Object -Maximum).Maximum
    $cols = [int][Math]::Round(($maxX - $minX) / 10.0) + 1
    $rowsN = [int][Math]::Round(($maxY - $minY) / 10.0) + 1

    $cellPx = 10
    $padL = 80; $padR = 170; $padT = 70; $padB = 70
    $w = $padL + $cols * $cellPx + $padR
    $h = $padT + $rowsN * $cellPx + $padB
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)

    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 245, 245))
    $g.FillRectangle($bgBrush, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
    $bgBrush.Dispose()

    foreach ($r in $rows) {
        $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
        $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
        $val = & $valSelector $r
        $t = [Math]::Max(0.0, [Math]::Min(1.0, $val / 50.0)) # 0~50% でストレッチ
        if ($val -le 0.1) {
            $col = [System.Drawing.Color]::FromArgb(220, 225, 232) # 入口なし(薄灰)
        } else {
            $rC = [int]($cLow[0] + ($cHigh[0] - $cLow[0]) * $t)
            $gC = [int]($cLow[1] + ($cHigh[1] - $cLow[1]) * $t)
            $bC = [int]($cLow[2] + ($cHigh[2] - $cLow[2]) * $t)
            $col = [System.Drawing.Color]::FromArgb($rC, $gC, $bC)
        }
        $br = New-Object System.Drawing.SolidBrush($col)
        $g.FillRectangle($br, $padL + $cx * $cellPx, $padT + $cy * $cellPx, $cellPx, $cellPx)
        $br.Dispose()
    }

    $penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1)
    $g.DrawRectangle($penBorder, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
    $fontTitle = New-Object System.Drawing.Font("Meiryo UI", 13, [System.Drawing.FontStyle]::Bold)
    $fontLbl   = New-Object System.Drawing.Font("Meiryo UI", 9)
    $g.DrawString($title, $fontTitle, [System.Drawing.Brushes]::Black, $padL, 22)
    $g.DrawString(("UTM Easting: {0:F0} ~ {1:F0} m    Northing: {2:F0} ~ {3:F0} m" -f $minX, $maxX, $minY, $maxY), $fontLbl, [System.Drawing.Brushes]::Black, $padL, $h - 42)

    # カラーバー
    $cbX = $padL + $cols * $cellPx + 24; $cbY = $padT; $cbW = 20; $cbH = 220
    $g.DrawString($unitLabel, $fontLbl, [System.Drawing.Brushes]::Black, $cbX - 10, $cbY - 22)
    for ($i = 0; $i -lt $cbH; $i++) {
        $t = 1.0 - ($i / [double]$cbH)
        $col = [System.Drawing.Color]::FromArgb([int]($cLow[0]+($cHigh[0]-$cLow[0])*$t), [int]($cLow[1]+($cHigh[1]-$cLow[1])*$t), [int]($cLow[2]+($cHigh[2]-$cLow[2])*$t))
        $pC = New-Object System.Drawing.Pen($col)
        $g.DrawLine($pC, $cbX, $cbY + $i, $cbX + $cbW, $cbY + $i)
        $pC.Dispose()
    }
    $g.DrawRectangle($penBorder, $cbX, $cbY, $cbW, $cbH)
    $g.DrawString("50%+", $fontLbl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, $cbY - 6)
    $g.DrawString("25%",  $fontLbl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, $cbY + $cbH/2 - 6)
    $g.DrawString("0%",   $fontLbl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, $cbY + $cbH - 8)

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved: $outPng" -ForegroundColor Green
}

function Draw-CombinedEntranceMap($rows, $title, $outPng) {
    if ($rows.Count -eq 0) { return }
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum; $maxX = ($xs | Measure-Object -Maximum).Maximum
    $minY = ($ys | Measure-Object -Minimum).Minimum; $maxY = ($ys | Measure-Object -Maximum).Maximum
    $cols = [int][Math]::Round(($maxX - $minX) / 10.0) + 1
    $rowsN = [int][Math]::Round(($maxY - $minY) / 10.0) + 1

    $cellPx = 10
    $padL = 80; $padR = 230; $padT = 70; $padB = 70
    $w = $padL + $cols * $cellPx + $padR
    $h = $padT + $rowsN * $cellPx + $padB
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)

    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 245, 245))
    $g.FillRectangle($bgBrush, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
    $bgBrush.Dispose()

    foreach ($r in $rows) {
        $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
        $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
        $dom = $r.Dominant_Type
        $voidPct = [double]$r.Void_Cover_Pct

        if ($dom -eq "Both") {
            $col = [System.Drawing.Color]::FromArgb(250, 200, 20)   # 輝黄: 両方(ギャップ+横向き)
        } elseif ($dom -eq "Gap") {
            $col = [System.Drawing.Color]::FromArgb(0, 185, 240)    # シアン: 樹冠ギャップ入口
        } elseif ($dom -eq "Lateral") {
            $col = [System.Drawing.Color]::FromArgb(240, 65, 45)    # 赤オレンジ: 斜面・林縁横向き入口
        } elseif ($voidPct -ge 5.0) {
            $col = [System.Drawing.Color]::FromArgb(165, 215, 175)  # 薄緑: 連続空隙あり(閉鎖林内)
        } else {
            $col = [System.Drawing.Color]::FromArgb(25, 45, 95)     # 濃紺: 密林(空隙なし)
        }
        $br = New-Object System.Drawing.SolidBrush($col)
        $g.FillRectangle($br, $padL + $cx * $cellPx, $padT + $cy * $cellPx, $cellPx, $cellPx)
        $br.Dispose()
    }

    $penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1)
    $g.DrawRectangle($penBorder, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
    $fontTitle = New-Object System.Drawing.Font("Meiryo UI", 13, [System.Drawing.FontStyle]::Bold)
    $fontLbl   = New-Object System.Drawing.Font("Meiryo UI", 9.5)
    $g.DrawString($title, $fontTitle, [System.Drawing.Brushes]::Black, $padL, 22)
    $g.DrawString(("UTM Easting: {0:F0} ~ {1:F0} m    Northing: {2:F0} ~ {3:F0} m" -f $minX, $maxX, $minY, $maxY), $fontLbl, [System.Drawing.Brushes]::Black, $padL, $h - 42)

    # 凡例
    $lgX = $padL + $cols * $cellPx + 22; $lgY = $padT + 10
    $legends = @(
        @{ Col = [System.Drawing.Color]::FromArgb(0, 185, 240);   Txt = "樹冠ギャップ入口 (上空)" },
        @{ Col = [System.Drawing.Color]::FromArgb(240, 65, 45);   Txt = "斜面・林縁 横向き入口" },
        @{ Col = [System.Drawing.Color]::FromArgb(250, 200, 20);  Txt = "両方あり (ギャップ+横向き)" },
        @{ Col = [System.Drawing.Color]::FromArgb(165, 215, 175); Txt = "林内連続空隙 (閉鎖林冠下)" },
        @{ Col = [System.Drawing.Color]::FromArgb(25, 45, 95);    Txt = "密林 (連続空隙なし)" }
    )
    for ($i = 0; $i -lt $legends.Count; $i++) {
        $br = New-Object System.Drawing.SolidBrush($legends[$i].Col)
        $yPos = $lgY + $i * 30
        $g.FillRectangle($br, $lgX, $yPos, 18, 18)
        $g.DrawRectangle($penBorder, $lgX, $yPos, 18, 18)
        $g.DrawString($legends[$i].Txt, $fontLbl, [System.Drawing.Brushes]::Black, $lgX + 26, $yPos + 1)
        $br.Dispose()
    }

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved: $outPng" -ForegroundColor Green
}

foreach ($s in @(@{P="HiOmi_SiteA"; L="HiOmi (サイトA)"}, @{P="HiOmi1_SiteB"; L="HiOmi1 (サイトB)"})) {
    $csv = Join-Path $PSScriptRoot "$($s.P)_entrances_10m.csv"
    if (!(Test-Path $csv)) { continue }
    $rows = Import-Csv $csv
    Draw-SingleEntranceMap $rows { param($r) [double]$r.Gap_Entrance_Pct }     @(180,235,255) @(0,110,220) "$($s.L) ① 樹冠ギャップ入口 占有率 (%)" "面積率 (%)" (Join-Path $PSScriptRoot "$($s.P)_gap_entrance_map.png")
    Draw-SingleEntranceMap $rows { param($r) [double]$r.Lateral_Entrance_Pct } @(255,220,180) @(220,35,20) "$($s.L) ② 斜面・林縁 横向き入口 占有率 (%)" "面積率 (%)" (Join-Path $PSScriptRoot "$($s.P)_lateral_entrance_map.png")
    Draw-CombinedEntranceMap $rows "$($s.L) 林内進入入口 統合マップ (ギャップ + 斜面横向き)" (Join-Path $PSScriptRoot "$($s.P)_combined_entrance_map.png")
}

Write-Host "`n==================================================================" -ForegroundColor Green
Write-Host " 入り口抽出＆全マップ・LAS出力完了！ ($PSScriptRoot)" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Green
Stop-Transcript
