$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "wide_area_pockets_log.txt"
Start-Transcript -Path $logFile -Force

# ==========================================================
# 広域ドローン (HiOmi / HiOmi1 全体) 3D連続空隙ポケット解析
# 基本パラメータ (定数化・変更可能)
# ==========================================================
$VOXEL_SIZE    = 0.5   # 最小ボクセルサイズ (m) -> 単位体積 0.125 m^3
$WIN_XY        = 5     # 通過可能ウィンドウ水平サイズ (5 -> 2.5m, 4 -> 2.0m)
$WIN_Z         = 2     # 通過可能ウィンドウ垂直サイズ (2 -> 1.0m, 1 -> 0.5m)
$NEIGHBOR_MODE = 6     # 連結近傍 (6 = 面接触のみ, 18 = 辺接触含む)
$MIN_HAG       = 2.0   # ROI下限: 地上2.0m以上 (2.0m以下との接続は下端<=2.5mで判定)
$MIN_SAVE_VOL  = 10.0  # 膨張LASに書き出す最小ポケット体積 (m^3) ※巨大ファイル化防止用(CSVには全クラスタ出力)

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " 広域UAV LiDAR (HiOmi / HiOmi1 全域) 3D連続空隙ポケット解析" -ForegroundColor Cyan
Write-Host (" 設定: Voxel={0}m | Window={1}x{1}x{2} ({3:F1}x{3:F1}x{4:F1}m) | {5}近傍 | HAG>={6}m" -f `
    $VOXEL_SIZE, $WIN_XY, $WIN_Z, ($WIN_XY*$VOXEL_SIZE), ($WIN_Z*$VOXEL_SIZE), $NEIGHBOR_MODE, $MIN_HAG) -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class WideAreaVoidAnalyzer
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

    public static void WriteLas12Color(string path, List<LasPt> pts, ushort srcId)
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
        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None, 262144))
        using (var bw = new BinaryWriter(fs))
        {
            bw.Write(new byte[] { 0x4C, 0x41, 0x53, 0x46 });
            bw.Write(srcId); bw.Write((ushort)0); bw.Write(new byte[16]);
            bw.Write((byte)1); bw.Write((byte)2);
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_WIDE3D"), sysId, 18); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("HIOMI_3D_POCKETS"), genSw, 16); bw.Write(genSw);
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
                bw.Write((sbyte)0); bw.Write((byte)0); bw.Write(srcId);
                bw.Write((ushort)(p.R * 257)); bw.Write((ushort)(p.G * 257)); bw.Write((ushort)(p.B * 257));
            }
        }
    }

    // 標高差300m超の広域山岳データでもメモリ溢れせず、かつ「正規化しない実3DワールドZ座標」で厳密計算する柱別128ビット(最大樹高64m)スパース構造
    public static string ProcessSite(string siteName, ushort siteId, string[] lasFiles,
        double vsize, int winXY, int winZ, int neighborMode, double minHag, double minSaveVol,
        string outDir, StreamWriter sumSw)
    {
        if (lasFiles == null || lasFiles.Length == 0) return "  [Skip] No LAS files for " + siteName;

        // 0. 全タイルのヘッダから全体バウンディングボックスを取得
        double gMinX = double.MaxValue, gMaxX = double.MinValue;
        double gMinY = double.MaxValue, gMaxY = double.MinValue;
        double gMinZ = double.MaxValue, gMaxZ = double.MinValue;
        long totalPtsAll = 0;

        foreach (var path in lasFiles)
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(24, SeekOrigin.Begin); byte vm = br.ReadByte(), vn = br.ReadByte();
                fs.Seek(96, SeekOrigin.Begin); uint off = br.ReadUInt32();
                fs.Seek(104, SeekOrigin.Begin); br.ReadByte(); ushort rlen = br.ReadUInt16();
                ulong npts = br.ReadUInt32();
                fs.Seek(179, SeekOrigin.Begin);
                double maxX = br.ReadDouble(), minX = br.ReadDouble();
                double maxY = br.ReadDouble(), minY = br.ReadDouble();
                double maxZ = br.ReadDouble(), minZ = br.ReadDouble();
                if (vm == 1 && vn >= 4 && npts == 0) { fs.Seek(247, SeekOrigin.Begin); npts = br.ReadUInt64(); }
                if (minX < gMinX) gMinX = minX; if (maxX > gMaxX) gMaxX = maxX;
                if (minY < gMinY) gMinY = minY; if (maxY > gMaxY) gMaxY = maxY;
                if (minZ < gMinZ) gMinZ = minZ; if (maxZ > gMaxZ) gMaxZ = maxZ;
                totalPtsAll += (long)npts;
            }
        }

        int nx = (int)Math.Ceiling((gMaxX - gMinX) / vsize) + 2;
        int ny = (int)Math.Ceiling((gMaxY - gMinY) / vsize) + 2;
        Console.WriteLine(string.Format("  [{0}] タイル数={1}, 総点数={2:N0}, グリッド={3}x{4} ({5:F0}m x {6:F0}m)",
            siteName, lasFiles.Length, totalPtsAll, nx, ny, nx * vsize, ny * vsize));

        // Pass 1: 各0.5m柱の最低Z(DTM原案)と最高Z(CHM)を高速走査
        float[,] rawMinZ = new float[nx, ny];
        float[,] rawMaxZ = new float[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) { rawMinZ[x, y] = float.MaxValue; rawMaxZ[x, y] = float.MinValue; }

        int tileIdx = 0;
        foreach (var path in lasFiles)
        {
            tileIdx++;
            Console.WriteLine(string.Format("    Pass 1 (DTM/CHM構築): Tile {0}/{1} ({2})", tileIdx, lasFiles.Length, Path.GetFileName(path)));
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
                        float pz  = (float)(BitConverter.ToInt32(chunk, o + 8) * zs + zo);
                        int ix = (int)Math.Floor((px - gMinX) / vsize);
                        int iy = (int)Math.Floor((py - gMinY) / vsize);
                        if (ix >= 0 && ix < nx && iy >= 0 && iy < ny)
                        {
                            if (pz < rawMinZ[ix, iy]) rawMinZ[ix, iy] = pz;
                            if (pz > rawMaxZ[ix, iy]) rawMaxZ[ix, iy] = pz;
                        }
                    }
                    rem -= (ulong)pc;
                }
            }
        }

        // DTMのロバスト補間 (樹冠遮蔽で地面が抜けた0.5mセルは近傍最小値でDTM補間し、外周エッジ2.0mは除外)
        float[,] dtm = new float[nx, ny];
        float[,] chm = new float[nx, ny];
        bool[,] hasPt = new bool[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (rawMinZ[x, y] < float.MaxValue) { hasPt[x, y] = true; dtm[x, y] = rawMinZ[x, y]; chm[x, y] = rawMaxZ[x, y]; }
            else { dtm[x, y] = float.MaxValue; chm[x, y] = float.MinValue; }
        }
        // 近傍5x5(2.5m)の最低値を地面基準として平滑補間 (中層止まりのセルが地面と誤認されるのを防ぐ)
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
        // 外周4セル(2.0m)のエッジ効果を除外
        bool[,] inRoiXY = new bool[nx, ny];
        for (int x = 4; x < nx - 4; x++) for (int y = 4; y < ny - 4; y++)
        {
            if (!validArea[x, y]) continue;
            bool edge = false;
            for (int dx = -4; dx <= 4 && !edge; dx++) for (int dy = -4; dy <= 4 && !edge; dy++)
                if (!validArea[x + dx, y + dy]) edge = true;
            if (!edge) inRoiXY[x, y] = true;
        }

        // 各XY柱のワールドZ基準インデックス zBase[x,y] と有効高さビット数 zCount[x,y] (最大128ボクセル = 地上64m)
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

        // Pass 2: 3Dボクセル障害物マーキング (正規化しない実ワールドZインデックス iz)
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

        Func<int, int, int, bool> isAirWorld = (x, y, iz) => {
            int len = zLen[x, y];
            if (len == 0) return false;
            int b = iz - zBase[x, y];
            if (b < 0 || b >= len) return false;
            if (b < 64) return (solidLo[x, y] & (1UL << b)) == 0;
            return (solidHi[x, y] & (1UL << (b - 64))) == 0;
        };

        long totalAirVox = 0;
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            int len = zLen[x, y];
            for (int b = 0; b < len; b++)
            {
                bool s = (b < 64) ? ((solidLo[x, y] & (1UL << b)) != 0) : ((solidHi[x, y] & (1UL << (b - 64))) != 0);
                if (!s) totalAirVox++;
            }
        }

        // Step 2: 収縮 (Configuration Space 代表点抽出)
        Console.WriteLine("    Step 2: 3D Binary Erosion (代表点抽出)...");
        ulong[,] coreLo = new ulong[nx, ny];
        ulong[,] coreHi = new ulong[nx, ny];
        long totalCoreVox = 0;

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
                    totalCoreVox++;
                }
            }
        }

        // Step 3: 3D連結成分ラベリング (6近傍 / 18近傍)
        Console.WriteLine("    Step 3: 3D Connected Component Labeling (core=" + totalCoreVox + ")...");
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

        ulong[,] visLo = new ulong[nx, ny];
        ulong[,] visHi = new ulong[nx, ny];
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
        int curLabel = 0;
        double maxClusterVol = 0;
        int groundReachClusters = 0;

        // プロット全体の和集合膨張ビットセット (重複なし総通過可能体積用)
        ulong[,] dilUnionLo = new ulong[nx, ny];
        ulong[,] dilUnionHi = new ulong[nx, ny];

        var coreLas = new List<LasPt>();
        var dilLas  = new List<LasPt>();

        string clusCsvPath = Path.Combine(outDir, siteName + "_clusters_detail.csv");
        using (var clusSw = new StreamWriter(clusCsvPath, false, Encoding.UTF8))
        {
            clusSw.WriteLine("Site,ClusterID,Core_Vox,Dilated_Vox,Real_Vol_m3,Center_UTM_X,Center_UTM_Y,Delta_X_m,Delta_Y_m,Delta_Z_m,Max_Z_RunLength_m,Min_HAG_m,Max_HAG_m,Reaches_Ground_2m");

            for (int x = 0; x < nx; x++)
            for (int y = 0; y < ny; y++)
            {
                if (coreLo[x, y] == 0 && coreHi[x, y] == 0) continue;
                int len = zLen[x, y];
                int zb = zBase[x, y];
                for (int b = 0; b < len; b++)
                {
                    int iz0 = zb + b;
                    if (!isUnvisitedCore(x, y, iz0)) continue;

                    curLabel++;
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
                            if (isUnvisitedCore(nx1, ny1, nz1))
                            {
                                markVis(nx1, ny1, nz1);
                                q.Enqueue(new[] { nx1, ny1, nz1 });
                            }
                        }
                    }

                    // 地表(0.2~2.0m)に到達しない樹冠中・上層の孤立ポケットは「連続林内空隙」から除外する
                    bool reachesGround = false;
                    foreach (var c in clus)
                    {
                        double wz = gMinZ + (c[2] + 0.5) * vsize;
                        if ((wz - smoothDtm[c[0], c[1]]) <= 2.5) { reachesGround = true; break; }
                    }
                    if (!reachesGround) continue;

                    // Step 4: 地表到達クラスタの指標 & 膨張復元
                    int minIx = int.MaxValue, maxIx = int.MinValue;
                    int minIy = int.MaxValue, maxIy = int.MinValue;
                    int minIz = int.MaxValue, maxIz = int.MinValue;
                    double sumCx = 0, sumCy = 0;
                    double minHagC = double.MaxValue, maxHagC = double.MinValue;
                    var xyZMap = new Dictionary<int, List<int>>();
                    var dilSet = new HashSet<ulong>();

                    byte rCol, gCol, bCol;
                    LabelToRgb(curLabel, out rCol, out gCol, out bCol);

                    foreach (var c in clus)
                    {
                        if (c[0] < minIx) minIx = c[0]; if (c[0] > maxIx) maxIx = c[0];
                        if (c[1] < minIy) minIy = c[1]; if (c[1] > maxIy) maxIy = c[1];
                        if (c[2] < minIz) minIz = c[2]; if (c[2] > maxIz) maxIz = c[2];
                        double wx = gMinX + (c[0] + 0.5) * vsize;
                        double wy = gMinY + (c[1] + 0.5) * vsize;
                        double wz = gMinZ + (c[2] + 0.5) * vsize;
                        sumCx += wx; sumCy += wy;
                        double hag = wz - smoothDtm[c[0], c[1]];
                        if (hag < minHagC) minHagC = hag;
                        if (hag > maxHagC) maxHagC = hag;

                        int xyKey = (c[0] << 14) | c[1];
                        List<int> zl;
                        if (!xyZMap.TryGetValue(xyKey, out zl)) { zl = new List<int>(); xyZMap[xyKey] = zl; }
                        zl.Add(c[2]);

                        if (coreLas.Count < 8000000)
                            coreLas.Add(new LasPt(wx, wy, wz, (ushort)(curLabel % 65535), rCol, gCol, bCol));

                        for (int dx = 0; dx < winXY; dx++)
                        for (int dy = 0; dy < winXY; dy++)
                        for (int dz = 0; dz < winZ; dz++)
                        {
                            int ax = c[0] + dx, ay = c[1] + dy, az = c[2] + dz;
                            ulong key = ((ulong)(uint)ax << 32) | ((ulong)(uint)ay << 16) | (ulong)(uint)(az + 1000);
                            dilSet.Add(key);
                            if (ax < nx && ay < ny)
                            {
                                int ab = az - zBase[ax, ay];
                                if (ab >= 0 && ab < 128)
                                {
                                    if (ab < 64) dilUnionLo[ax, ay] |= (1UL << ab);
                                    else dilUnionHi[ax, ay] |= (1UL << (ab - 64));
                                }
                            }
                        }
                    }

                    double realVol = dilSet.Count * (vsize * vsize * vsize);
                    if (realVol > maxClusterVol) maxClusterVol = realVol;
                    bool reachGnd = (minHagC <= 2.0);
                    if (reachGnd) groundReachClusters++;

                    // 大きい主要空間ポケットは膨張復元点群もLASに保存
                    if (realVol >= minSaveVol && dilLas.Count < 8000000)
                    {
                        foreach (ulong key in dilSet)
                        {
                            int ax = (int)(key >> 32);
                            int ay = (int)((key >> 16) & 0xFFFF);
                            int az = (int)(key & 0xFFFF) - 1000;
                            if (dilLas.Count >= 8000000) break;
                            dilLas.Add(new LasPt(gMinX + (ax + 0.5) * vsize, gMinY + (ay + 0.5) * vsize, gMinZ + (az + 0.5) * vsize,
                                (ushort)(curLabel % 65535), rCol, gCol, bCol));
                        }
                    }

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
                    double dX = (maxIx - minIx + winXY) * vsize;
                    double dY = (maxIy - minIy + winXY) * vsize;
                    double dZ = (maxIz - minIz + winZ) * vsize;

                    clusSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                        "{0},{1},{2},{3},{4:F3},{5:F2},{6:F2},{7:F2},{8:F2},{9:F2},{10:F2},{11:F2},{12:F2},{13}",
                        siteName, curLabel, clus.Count, dilSet.Count, realVol,
                        sumCx / clus.Count, sumCy / clus.Count, dX, dY, dZ, maxRunZ_m, minHagC, maxHagC, reachGnd ? 1 : 0));
                }
            }
        }

        // 重複なし総通過可能体積 & 10m×10m広域グリッドマップCSV出力
        long totalPassVox = 0;
        string grid10mCsv = Path.Combine(outDir, siteName + "_10m_grid_map.csv");
        using (var gSw = new StreamWriter(grid10mCsv, false, Encoding.UTF8))
        {
            gSw.WriteLine("Grid10m_Center_UTM_X,Grid10m_Center_UTM_Y,Air_Vol_m3,Passable_Void_Vol_m3,Passable_Void_Pct,Mean_CanopyH_m");
            int step10 = (int)Math.Round(10.0 / vsize); // 20 voxels = 10m
            for (int gx = 0; gx < nx; gx += step10)
            for (int gy = 0; gy < ny; gy += step10)
            {
                long cellAir = 0, cellPass = 0;
                double sumH = 0; int cntH = 0;
                for (int dx = 0; dx < step10 && gx + dx < nx; dx++)
                for (int dy = 0; dy < step10 && gy + dy < ny; dy++)
                {
                    int x = gx + dx, y = gy + dy;
                    int len = zLen[x, y];
                    if (len == 0) continue;
                    sumH += (chm[x, y] - smoothDtm[x, y]); cntH++;
                    for (int b = 0; b < len; b++)
                    {
                        bool s = (b < 64) ? ((solidLo[x, y] & (1UL << b)) != 0) : ((solidHi[x, y] & (1UL << (b - 64))) != 0);
                        if (!s) cellAir++;
                        bool p = (b < 64) ? ((dilUnionLo[x, y] & (1UL << b)) != 0) : ((dilUnionHi[x, y] & (1UL << (b - 64))) != 0);
                        if (p) { cellPass++; totalPassVox++; }
                    }
                }
                if (cntH >= 100) // 10m×10m(400セル)の25%以上が有効森林
                {
                    double aVol = cellAir * (vsize * vsize * vsize);
                    double pVol = cellPass * (vsize * vsize * vsize);
                    double pct = aVol > 0 ? pVol * 100.0 / aVol : 0;
                    gSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
                        "{0:F2},{1:F2},{2:F2},{3:F2},{4:F2},{5:F2}",
                        gMinX + (gx + step10 * 0.5) * vsize, gMinY + (gy + step10 * 0.5) * vsize,
                        aVol, pVol, pct, sumH / cntH));
                }
            }
        }

        // 端数セルも含めた厳密な totalPassVox 再集計
        totalPassVox = 0;
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            for (int b = 0; b < 64; b++) if ((dilUnionLo[x, y] & (1UL << b)) != 0) totalPassVox++;
            for (int b = 0; b < 64; b++) if ((dilUnionHi[x, y] & (1UL << b)) != 0) totalPassVox++;
        }

        string lasDir = Path.Combine(outDir, "las_wide_cloudcompare");
        if (!Directory.Exists(lasDir)) Directory.CreateDirectory(lasDir);
        WriteLas12Color(Path.Combine(lasDir, siteName + "_Core_Labeled_UTM53N.las"), coreLas, siteId);
        WriteLas12Color(Path.Combine(lasDir, siteName + "_Dilated_Labeled_UTM53N.las"), dilLas, siteId);

        double uVol = vsize * vsize * vsize;
        double totAirM3  = totalAirVox * uVol;
        double totPassM3 = totalPassVox * uVol;
        double passPct   = totAirM3 > 0 ? totPassM3 * 100.0 / totAirM3 : 0;

        sumSw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2},{3:F1},{4:F1},{5:F2},{6},{7},{8:F1}",
            siteName, lasFiles.Length, totalPtsAll, totAirM3, totPassM3, passPct, curLabel, groundReachClusters, maxClusterVol));

        return string.Format(
            "  [{0} 完了] 総林内空気={1:N1}m³ | 通過可能空隙={2:N1}m³ ({3:F2}%) | 全ポケット数={4:N0}個 (地表到達={5:N0}個, 最大ポケット={6:N1}m³)",
            siteName, totAirM3, totPassM3, passPct, curLabel, groundReachClusters, maxClusterVol);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$sumCsv = Join-Path $PSScriptRoot "wide_area_sites_summary.csv"
$sumSw  = New-Object System.IO.StreamWriter($sumCsv, $false, [System.Text.Encoding]::UTF8)
$sumSw.WriteLine("Site,Tile_Count,Total_Pts,Total_ForestAir_m3,Total_PassableVoid_m3,PassableVoid_Pct,Total_Clusters,GroundReach_Clusters,Max_Cluster_Vol_m3")

$sites = @(
    @{ Name = "HiOmi_SiteA";  Id = 1; Dir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4" },
    @{ Name = "HiOmi1_SiteB"; Id = 2; Dir = Join-Path $rootDir "HiOmi1\lidars\terra_las_1_4" }
)

foreach ($s in $sites) {
    if (Test-Path $s.Dir) {
        $tiles = @(Get-ChildItem -Path $s.Dir -Filter "*.las" | Select-Object -ExpandProperty FullName)
        $msg = [WideAreaVoidAnalyzer]::ProcessSite($s.Name, [uint16]$s.Id, $tiles, `
            $VOXEL_SIZE, $WIN_XY, $WIN_Z, $NEIGHBOR_MODE, $MIN_HAG, $MIN_SAVE_VOL, $PSScriptRoot, $sumSw)
        Write-Host "`n$msg`n" -ForegroundColor Green
        [System.GC]::Collect()
    }
}

$sumSw.Close()
Write-Host "==================================================================" -ForegroundColor Green
Write-Host " 広域ドローン (HiOmi / HiOmi1 全域) 解析完了！" -ForegroundColor Green
Write-Host " 全体サマリー: $sumCsv" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Green
Stop-Transcript
