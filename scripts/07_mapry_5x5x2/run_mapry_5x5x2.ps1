$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "mapry_5x5x2_log.txt"
Start-Transcript -Path $logFile -Force

$VOXEL_SIZE    = 0.5   # 0.5m ボクセル (0.125 m^3)
$WIN_XY        = 5     # 5 -> 2.5m
$WIN_Z         = 2     # 2 -> 1.0m
$NEIGHBOR_MODE = 6     # 6近傍
$MIN_HAG       = 2.0   # ROI下限: 地上2.0m以上 (2.0m以下との接続は下端<=2.5mで判定)
$MIN_PTS_SOLID = 10    # 2m以上でも10点未満の微小枝葉ノイズは無視する

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " mapry 全8プロット 3D連続空隙ポケット解析 (5x5x2 = 2.5x2.5x1.0m)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class Mapry552Analyzer
{
    public struct LasPt {
        public double X, Y, Z; public ushort Intensity; public byte R, G, B;
        public LasPt(double x, double y, double z, ushort inten, byte r, byte g, byte b) {
            X = x; Y = y; Z = z; Intensity = inten; R = r; G = g; B = b;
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
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_MAPRY552"), sysId, 20); bw.Write(sysId);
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

    public static string ProcessPlot(string plotId, int plotNum, string rawLasPath,
        double vsize, int winXY, int winZ, int neighborMode, double minHag, int minPtsSolid,
        string outDir, StreamWriter sumSw, StreamWriter clusSw)
    {
        if (!File.Exists(rawLasPath)) return "  [Skip] Missing: " + rawLasPath;

        double minX = double.MaxValue, maxX = double.MinValue;
        double minY = double.MaxValue, maxY = double.MinValue;
        double minZ = double.MaxValue, maxZ = double.MinValue;
        long totalPts = 0;

        using (var fs = new FileStream(rawLasPath, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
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
            totalPts = (long)npts;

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
                    if (px < minX) minX = px; if (px > maxX) maxX = px;
                    if (py < minY) minY = py; if (py > maxY) maxY = py;
                    if (pz < minZ) minZ = pz; if (pz > maxZ) maxZ = pz;
                }
                rem -= (ulong)pc;
            }
        }

        int nx = (int)Math.Ceiling((maxX - minX) / vsize) + 2;
        int ny = (int)Math.Ceiling((maxY - minY) / vsize) + 2;
        int nz = (int)Math.Ceiling((maxZ - minZ) / vsize) + 2;

        var colZs = new List<double>[nx, ny];
        int[,,] voxCnt = new int[nx, ny, nz];
        bool[,,] solid = new bool[nx, ny, nz];
        bool[,] rawHasPt = new bool[nx, ny];

        using (var fs = new FileStream(rawLasPath, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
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
                    int ix = Math.Min(nx - 1, Math.Max(0, (int)Math.Floor((px - minX) / vsize)));
                    int iy = Math.Min(ny - 1, Math.Max(0, (int)Math.Floor((py - minY) / vsize)));
                    int iz = Math.Min(nz - 1, Math.Max(0, (int)Math.Floor((pz - minZ) / vsize)));
                    voxCnt[ix, iy, iz]++;
                    if (voxCnt[ix, iy, iz] >= minPtsSolid) solid[ix, iy, iz] = true;
                    rawHasPt[ix, iy] = true;
                    if (colZs[ix, iy] == null) colZs[ix, iy] = new List<double>();
                    colZs[ix, iy].Add(pz);
                }
                rem -= (ulong)pc;
            }
        }

        // プロット内XYマスク (内部小穴埋め) + DTM + CHM
        bool[,] inPlot = new bool[nx, ny];
        double[,] dtm = new double[nx, ny];
        double[,] chm = new double[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (rawHasPt[x, y]) inPlot[x, y] = true;
            else
            {
                int nb = 0;
                for (int dx = -1; dx <= 1; dx++) for (int dy = -1; dy <= 1; dy++)
                    if (x + dx >= 0 && x + dx < nx && y + dy >= 0 && y + dy < ny && rawHasPt[x + dx, y + dy]) nb++;
                if (nb >= 5) inPlot[x, y] = true;
            }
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
                dtm[x, y] = c > 0 ? s / c : minZ;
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

        // Step 1: ROIマスク
        bool[,,] air = new bool[nx, ny, nz];
        int totalAirVox = 0;
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (!inPlot[x, y]) continue;
            for (int z = 0; z < nz; z++)
            {
                double vz = minZ + (z + 0.5) * vsize;
                double hag = vz - dtm[x, y];
                if (hag >= minHag && vz <= chm[x, y] && !solid[x, y, z])
                {
                    air[x, y, z] = true;
                    totalAirVox++;
                }
            }
        }

        // Step 2: 3D収縮
        bool[,,] core = new bool[nx, ny, nz];
        for (int x = 0; x <= nx - winXY; x++)
        for (int y = 0; y <= ny - winXY; y++)
        for (int z = 0; z <= nz - winZ; z++)
        {
            bool ok = true;
            for (int dx = 0; dx < winXY && ok; dx++)
            for (int dy = 0; dy < winXY && ok; dy++)
            for (int dz = 0; dz < winZ && ok; dz++)
                if (!air[x + dx, y + dy, z + dz]) ok = false;
            if (ok) core[x, y, z] = true;
        }

        // Step 3: 6近傍ラベリング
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
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) for (int z = 0; z < nz; z++)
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
            var clus = clusters[ci];
            bool reach = false;
            foreach (var c in clus)
            {
                double vz = minZ + (c[2] + 0.5) * vsize;
                if ((vz - dtm[c[0], c[1]]) <= 2.5) { reach = true; break; }
            }
            if (reach) validClusterLabels.Add(ci + 1);
        }

        int[,,] unionDilatedLabel = new int[nx, ny, nz];
        int totalPassableVox = 0;
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) for (int z = 0; z < nz; z++)
        {
            int lbl = labels[x, y, z];
            if (lbl == 0 || !validClusterLabels.Contains(lbl)) continue;
            for (int dx = 0; dx < winXY; dx++) for (int dy = 0; dy < winXY; dy++) for (int dz = 0; dz < winZ; dz++)
            {
                int ax = x + dx, ay = y + dy, az = z + dz;
                if (ax < nx && ay < ny && az < nz)
                {
                    if (unionDilatedLabel[ax, ay, az] == 0) totalPassableVox++;
                    unionDilatedLabel[ax, ay, az] = lbl;
                }
            }
        }

        double maxClusterVol = 0;
        int groundReachCnt = 0;
        var coreLas = new List<LasPt>();
        var dilLas  = new List<LasPt>();

        for (int ci = 0; ci < clusters.Count; ci++)
        {
            int lbl = ci + 1;
            if (!validClusterLabels.Contains(lbl)) continue;
            var clus = clusters[ci];
            int minIx = int.MaxValue, maxIx = int.MinValue, minIy = int.MaxValue, maxIy = int.MinValue, minIz = int.MaxValue, maxIz = int.MinValue;
            double minHagC = double.MaxValue, maxHagC = double.MinValue;
            var xyZMap = new Dictionary<int, List<int>>();
            byte rCol, gCol, bCol;
            LabelToRgb(lbl, out rCol, out gCol, out bCol);

            foreach (var c in clus)
            {
                if (c[0] < minIx) minIx = c[0]; if (c[0] > maxIx) maxIx = c[0];
                if (c[1] < minIy) minIy = c[1]; if (c[1] > maxIy) maxIy = c[1];
                if (c[2] < minIz) minIz = c[2]; if (c[2] > maxIz) maxIz = c[2];
                double vz = minZ + (c[2] + 0.5) * vsize;
                double hag = vz - dtm[c[0], c[1]];
                if (hag < minHagC) minHagC = hag; if (hag > maxHagC) maxHagC = hag;
                int xyKey = (c[0] << 12) | c[1];
                List<int> zl;
                if (!xyZMap.TryGetValue(xyKey, out zl)) { zl = new List<int>(); xyZMap[xyKey] = zl; }
                zl.Add(c[2]);
                coreLas.Add(new LasPt(minX + (c[0] + 0.5) * vsize, minY + (c[1] + 0.5) * vsize, vz, (ushort)Math.Min(65535, lbl), rCol, gCol, bCol));
            }

            var dilSet = new HashSet<ulong>();
            foreach (var c in clus)
            {
                for (int dx = 0; dx < winXY; dx++) for (int dy = 0; dy < winXY; dy++) for (int dz = 0; dz < winZ; dz++)
                {
                    ulong k = ((ulong)(uint)(c[0] + dx) << 30) | ((ulong)(uint)(c[1] + dy) << 15) | (ulong)(uint)(c[2] + dz);
                    dilSet.Add(k);
                }
            }
            double realVol = dilSet.Count * (vsize * vsize * vsize);
            if (realVol > maxClusterVol) maxClusterVol = realVol;
            bool reachGnd = (minHagC <= 2.0);
            if (reachGnd) groundReachCnt++;

            int maxRun = 1;
            foreach (var kv in xyZMap)
            {
                var zl = kv.Value; zl.Sort();
                int run = 1;
                for (int k = 1; k < zl.Count; k++)
                {
                    if (zl[k] == zl[k - 1] + 1) { run++; if (run > maxRun) maxRun = run; }
                    else run = 1;
                }
            }
            double maxRunZ_m = (maxRun + winZ - 1) * vsize;
            double dX = (maxIx - minIx + winXY) * vsize, dY = (maxIy - minIy + winXY) * vsize, dZ = (maxIz - minIz + winZ) * vsize;
            clusSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "{0},{1},{2},{3},{4:F3},{5:F2},{6:F2},{7:F2},{8:F2},{9:F2},{10:F2},{11}",
                plotId, lbl, clus.Count, dilSet.Count, realVol, dX, dY, dZ, maxRunZ_m, minHagC, maxHagC, reachGnd ? 1 : 0));
        }

        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) for (int z = 0; z < nz; z++)
        {
            int lbl = unionDilatedLabel[x, y, z];
            if (lbl == 0) continue;
            byte rCol, gCol, bCol;
            LabelToRgb(lbl, out rCol, out gCol, out bCol);
            dilLas.Add(new LasPt(minX + (x + 0.5) * vsize, minY + (y + 0.5) * vsize, minZ + (z + 0.5) * vsize, (ushort)Math.Min(65535, lbl), rCol, gCol, bCol));
        }

        string lasDir = Path.Combine(outDir, "las_cloudcompare");
        if (!Directory.Exists(lasDir)) Directory.CreateDirectory(lasDir);
        WriteLas12Color(Path.Combine(lasDir, string.Format("Plot{0}_{1}_Mapry552_Core.las", plotNum, plotId)), coreLas, (ushort)plotNum);
        WriteLas12Color(Path.Combine(lasDir, string.Format("Plot{0}_{1}_Mapry552_Dilated.las", plotNum, plotId)), dilLas, (ushort)plotNum);

        double uVol = vsize * vsize * vsize;
        double totAirM3  = totalAirVox * uVol;
        double totPassM3 = totalPassableVox * uVol;
        double passPct   = totAirM3 > 0 ? totPassM3 * 100.0 / totAirM3 : 0;
        double top1Pct   = totPassM3 > 0 ? maxClusterVol * 100.0 / totPassM3 : 0;

        sumSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2:F1},{3:F1},{4:F1},{5},{6},{7:F1},{8:F1}",
            plotId, totalPts, totAirM3, totPassM3, passPct, clusters.Count, groundReachCnt, maxClusterVol, top1Pct));

        return string.Format(
            "  Plot {0}: 総空気={1:F1}m³ | 通過可能空隙={2:F1}m³ ({3:F1}%) | ポケット={4}個 (地表到達={5}個, 最大={6:F1}m³)",
            plotId, totAirM3, totPassM3, passPct, clusters.Count, groundReachCnt, maxClusterVol);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$sumCsv  = Join-Path $PSScriptRoot "mapry_5x5x2_summary.csv"
$clusCsv = Join-Path $PSScriptRoot "mapry_5x5x2_clusters.csv"
$sumSw   = New-Object System.IO.StreamWriter($sumCsv, $false, [System.Text.Encoding]::UTF8)
$clusSw  = New-Object System.IO.StreamWriter($clusCsv, $false, [System.Text.Encoding]::UTF8)

$sumSw.WriteLine("Plot,Mapry_Pts,Total_Air_m3,Passable_Void_m3,Passable_Void_Pct,Cluster_Count,GroundReach_Clusters,Max_Cluster_Vol_m3,Top1_Share_Pct")
$clusSw.WriteLine("Plot,ClusterID,Core_Vox,Dilated_Vox,Real_Vol_m3,Delta_X_m,Delta_Y_m,Delta_Z_m,Max_Z_RunLength_m,Min_HAG_m,Max_HAG_m,Reaches_Ground_2m")

$plots = @(
    @{ Id = "1-1"; Num = 1; Las = "1-1sumicutfinal.las" },
    @{ Id = "1-2"; Num = 2; Las = "1-2sumicutfinal.las" },
    @{ Id = "1-3"; Num = 3; Las = "1-3sumicutfinal.las" },
    @{ Id = "1-4"; Num = 4; Las = "1-4sumicutfinal.las" },
    @{ Id = "2-1"; Num = 5; Las = "2-1-2sumicutfinal.las" },
    @{ Id = "2-2"; Num = 6; Las = "2-2sumicutfinal.las" },
    @{ Id = "2-3"; Num = 7; Las = "2-3sumicutfinal.las" },
    @{ Id = "2-4"; Num = 8; Las = "2-4sumicutfinal.las" }
)

foreach ($p in $plots) {
    $msg = [Mapry552Analyzer]::ProcessPlot($p.Id, $p.Num, (Join-Path $rootDir $p.Las), `
        $VOXEL_SIZE, $WIN_XY, $WIN_Z, $NEIGHBOR_MODE, $MIN_HAG, $MIN_PTS_SOLID, $PSScriptRoot, $sumSw, $clusSw)
    Write-Host $msg -ForegroundColor Green
    [System.GC]::Collect()
}

$sumSw.Close(); $clusSw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " mapry 5x5x2 解析完了！ 結果: $sumCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
