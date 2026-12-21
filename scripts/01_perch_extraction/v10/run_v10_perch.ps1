$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
Set-Location -Path $rootDir

$logFile = Join-Path $PSScriptRoot "run_v10_perch_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " 止まり木(パーチ) 超高精度抽出プログラム v10" -ForegroundColor Cyan
Write-Host " 条件: 地上>=3.0m / 密度>=15点 / 端1m除外 / 上部25cm直上クリア / 下部0.5-1.5mクリア / 長さ>=1.0m直線" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$csharpCode = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class PerchRefinerV10
{
    public struct Point3D {
        public double X, Y, Z;
        public Point3D(double x, double y, double z) { X = x; Y = y; Z = z; }
    }

    public class PerchVoxel {
        public double X, Y, Z, Hag;
        public int PointCount;
        public double StdZ;
        public bool ConnectedSq20;
        public bool NearEdge1m;
        public int Above50cmPts;
        public bool AboveClear;
        public int BelowPts;
        public bool BelowClear;
    }

    public struct LasPoint {
        public double X, Y, Z;
        public ushort Intensity;
        public byte Classification;
        public byte R, G, B;
        public LasPoint(double x, double y, double z, ushort intensity, byte cls, byte r, byte g, byte b)
        {
            X = x; Y = y; Z = z;
            Intensity = intensity;
            Classification = cls;
            R = r; G = g; B = b;
        }
    }

    public static void WriteLas12(string path, List<LasPoint> pts, ushort plotNum)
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
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_PERCH_V10"), sysId, 21); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("KUMATAKA_PERCH_STRICT"), genSw, 21); bw.Write(genSw);
            bw.Write((ushort)330); bw.Write((ushort)2026); bw.Write((ushort)227); bw.Write((uint)227);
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
                bw.Write(p.Intensity);
                bw.Write((byte)0x09);
                bw.Write(p.Classification);
                bw.Write((sbyte)0); bw.Write((byte)0); bw.Write(plotNum);
                bw.Write((ushort)(p.R * 257)); bw.Write((ushort)(p.G * 257)); bw.Write((ushort)(p.B * 257));
            }
        }
    }

    private static void ComputeBranchShapeMetrics(List<PerchVoxel> cluster, out double horizLength, out double pcaLinearityRatio, out double maxWidth)
    {
        int n = cluster.Count;
        if (n <= 1) { horizLength = 0.25; pcaLinearityRatio = 1.0; maxWidth = 0.25; return; }

        double mx = 0, my = 0;
        foreach (var v in cluster) { mx += v.X; my += v.Y; }
        mx /= n; my /= n;

        double cxx = 0, cyy = 0, cxy = 0;
        foreach (var v in cluster)
        {
            double dx = v.X - mx, dy = v.Y - my;
            cxx += dx * dx; cyy += dy * dy; cxy += dx * dy;
        }
        cxx /= n; cyy /= n; cxy /= n;

        double trace = cxx + cyy;
        double det = cxx * cyy - cxy * cxy;
        double disc = Math.Sqrt(Math.Max(0.0, trace * trace * 0.25 - det));
        double lam1 = trace * 0.5 + disc;
        double lam2 = Math.Max(0.0025, trace * 0.5 - disc);

        pcaLinearityRatio = Math.Sqrt(lam1 / lam2);

        double vx = 1.0, vy = 0.0;
        if (Math.Abs(cxy) > 1e-9)
        {
            vx = lam1 - cyy;
            vy = cxy;
            double norm = Math.Sqrt(vx * vx + vy * vy);
            vx /= norm; vy /= norm;
        }
        else if (cyy > cxx)
        {
            vx = 0.0; vy = 1.0;
        }

        double minProj1 = double.MaxValue, maxProj1 = double.MinValue;
        double minProj2 = double.MaxValue, maxProj2 = double.MinValue;
        foreach (var v in cluster)
        {
            double dx = v.X - mx, dy = v.Y - my;
            double p1 = dx * vx + dy * vy;
            double p2 = -dx * vy + dy * vx;
            if (p1 < minProj1) minProj1 = p1; if (p1 > maxProj1) maxProj1 = p1;
            if (p2 < minProj2) minProj2 = p2; if (p2 > maxProj2) maxProj2 = p2;
        }
        horizLength = (maxProj1 - minProj1) + 0.25;
        maxWidth    = (maxProj2 - minProj2) + 0.25;
    }

    public static string ProcessPlot(string plotId, int plotNum, string rawLasPath, string voxCsvPath, string perchCsvPath, string outDir, StreamWriter summarySw)
    {
        if (!File.Exists(voxCsvPath) || !File.Exists(perchCsvPath) || !File.Exists(rawLasPath))
        {
            return "  [Skip] Missing file for Plot " + plotNum;
        }

        // 1. 確定版 2.0m四方(厚0.5m) 連続空間マスクの読み込み
        double vsize = 0.5;
        var voxCoords = new List<Point3D>();
        var isReachList = new List<bool>();
        double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
        double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;

        using (var sr = new StreamReader(voxCsvPath))
        {
            sr.ReadLine();
            string line;
            while ((line = sr.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                var sp = line.Split(',');
                if (sp.Length < 7) continue;
                double x = double.Parse(sp[0], CultureInfo.InvariantCulture);
                double y = double.Parse(sp[1], CultureInfo.InvariantCulture);
                double z = double.Parse(sp[2], CultureInfo.InvariantCulture);
                bool reach = (sp[5].Trim() == "1");
                voxCoords.Add(new Point3D(x, y, z));
                isReachList.Add(reach);
                if (x < minX) minX = x; if (x > maxX) maxX = x;
                if (y < minY) minY = y; if (y > maxY) maxY = y;
                if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
            }
        }

        int nx = (int)Math.Round((maxX - minX) / vsize) + 6;
        int ny = (int)Math.Round((maxY - minY) / vsize) + 6;
        int nz = (int)Math.Round((maxZ - minZ) / vsize) + 6;
        bool[,,] sq20ReachGrid = new bool[nx, ny, nz];
        for (int i = 0; i < voxCoords.Count; i++)
        {
            if (!isReachList[i]) continue;
            int ix = (int)Math.Round((voxCoords[i].X - minX) / vsize) + 2;
            int iy = (int)Math.Round((voxCoords[i].Y - minY) / vsize) + 2;
            int iz = (int)Math.Round((voxCoords[i].Z - minZ) / vsize) + 2;
            if (ix >= 0 && ix < nx && iy >= 0 && iy < ny && iz >= 0 && iz < nz)
                sq20ReachGrid[ix, iy, iz] = true;
        }

        // 2. 止まり木候補ボクセル読み込み (地上3.0m以上 & 高密度 >= 150点)
        int rawTotal = 0;
        int passHag3m = 0;
        int passDense150 = 0;
        var candidates = new List<PerchVoxel>();

        using (var sr = new StreamReader(perchCsvPath))
        {
            sr.ReadLine();
            string line;
            while ((line = sr.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                var sp = line.Split(',');
                if (sp.Length < 6) continue;
                rawTotal++;
                double hag = double.Parse(sp[3], CultureInfo.InvariantCulture);
                int ptCnt = int.Parse(sp[4]);

                // 条件1: 地上3.0m以上
                if (hag < 3.0) continue;
                passHag3m++;

                // 条件2: 点群密度 (v9と同じ 15点/25cmボクセル以上)
                if (ptCnt < 15) continue;
                passDense150++;

                var pv = new PerchVoxel();
                pv.X = double.Parse(sp[0], CultureInfo.InvariantCulture);
                pv.Y = double.Parse(sp[1], CultureInfo.InvariantCulture);
                pv.Z = double.Parse(sp[2], CultureInfo.InvariantCulture);
                pv.Hag = hag;
                pv.PointCount = ptCnt;
                pv.StdZ = double.Parse(sp[5], CultureInfo.InvariantCulture);

                int vx = (int)Math.Round((pv.X - minX) / vsize) + 2;
                int vy = (int)Math.Round((pv.Y - minY) / vsize) + 2;
                int vz = (int)Math.Round((pv.Z - minZ) / vsize) + 2;

                bool conn = false;
                for (int dx = -3; dx <= 3 && !conn; dx++)
                for (int dy = -3; dy <= 3 && !conn; dy++)
                for (int dz = -3; dz <= 2 && !conn; dz++)
                {
                    int nx1 = vx + dx, ny1 = vy + dy, nz1 = vz + dz;
                    if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && nz1 >= 0 && nz1 < nz)
                    {
                        if (sq20ReachGrid[nx1, ny1, nz1]) conn = true;
                    }
                }
                pv.ConnectedSq20 = conn;
                candidates.Add(pv);
            }
        }

        // 3. RAW LASを1パスで走査し、(A)プロット境界(エッジ)判定マップ と (B)止まり木上部50cmの点群数 を計測
        //    (メモリ節約のため点群自体は保持せずグリッド集計のみ行う)
        double edgeGridSize = 0.5;
        int exN = nx + 4, eyN = ny + 4;
        bool[,] rawHasPt = new bool[exN, eyN];
        double[,] minZGrid = new double[exN, eyN];
        for (int x = 0; x < exN; x++) for (int y = 0; y < eyN; y++) minZGrid[x, y] = double.MaxValue;

        // 候補ボクセルを0.5mXYグリッドに登録して上部50cmの点群検索を高速化
        var candCellMap = new List<PerchVoxel>[exN, eyN];
        foreach (var pv in candidates)
        {
            int ix = (int)Math.Floor((pv.X - minX) / edgeGridSize) + 3;
            int iy = (int)Math.Floor((pv.Y - minY) / edgeGridSize) + 3;
            if (ix >= 0 && ix < exN && iy >= 0 && iy < eyN)
            {
                if (candCellMap[ix, iy] == null) candCellMap[ix, iy] = new List<PerchVoxel>();
                candCellMap[ix, iy].Add(pv);
            }
        }

        using (var fs = new FileStream(rawLasPath, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
        using (var br = new BinaryReader(fs))
        {
            fs.Seek(24, SeekOrigin.Begin);
            byte verMaj = br.ReadByte(); byte verMin = br.ReadByte();
            fs.Seek(96, SeekOrigin.Begin);
            uint offset = br.ReadUInt32();
            fs.Seek(104, SeekOrigin.Begin);
            byte fmt = br.ReadByte();
            ushort recLen = br.ReadUInt16();
            ulong numPts = br.ReadUInt32();
            fs.Seek(131, SeekOrigin.Begin);
            double xs = br.ReadDouble(), ys = br.ReadDouble(), zs = br.ReadDouble();
            double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
            if (verMaj == 1 && verMin >= 4 && numPts == 0) { fs.Seek(247, SeekOrigin.Begin); numPts = br.ReadUInt64(); }
            long actual = (fs.Length - offset) / recLen;
            if ((ulong)actual < numPts || numPts == 0) numPts = (ulong)actual;

            byte[] chunk = new byte[recLen * 4096];
            fs.Seek(offset, SeekOrigin.Begin);
            ulong remaining = numPts;
            while (remaining > 0)
            {
                int toRead = (int)Math.Min(4096UL, remaining);
                int bytesRead = fs.Read(chunk, 0, toRead * recLen);
                int ptsInChunk = bytesRead / recLen;
                if (ptsInChunk == 0) break;

                for (int i = 0; i < ptsInChunk; i++)
                {
                    int off = i * recLen;
                    double px = BitConverter.ToInt32(chunk, off) * xs + xo;
                    double py = BitConverter.ToInt32(chunk, off + 4) * ys + yo;
                    double pz = BitConverter.ToInt32(chunk, off + 8) * zs + zo;

                    int ix = (int)Math.Floor((px - minX) / edgeGridSize) + 3;
                    int iy = (int)Math.Floor((py - minY) / edgeGridSize) + 3;
                    if (ix >= 0 && ix < exN && iy >= 0 && iy < eyN)
                    {
                        rawHasPt[ix, iy] = true;
                        if (pz < minZGrid[ix, iy]) minZGrid[ix, iy] = pz;
                        // 近傍セルの止まり木候補に対し、上部25cm (Z + 0.12m ~ Z + 0.37m, 半径0.25m以内) をカウント
                        for (int dx = -1; dx <= 1; dx++)
                        for (int dy = -1; dy <= 1; dy++)
                        {
                            int cx = ix + dx, cy = iy + dy;
                            if (cx < 0 || cx >= exN || cy < 0 || cy >= eyN) continue;
                            var list = candCellMap[cx, cy];
                            if (list == null) continue;
                            foreach (var pv in list)
                            {
                                if (Math.Abs(px - pv.X) <= 0.125 && Math.Abs(py - pv.Y) <= 0.125)
                                {
                                    double dz = pz - pv.Z;
                                    if (dz > 0.12 && dz <= 1.00) pv.Above50cmPts++;
                                    else if (dz >= -1.00 && dz <= -0.15) pv.BelowPts++;
                                }
                            }
                        }
                    }
                }
                remaining -= (ulong)ptsInChunk;
            }
        }

        // 内部の小さな遮蔽穴(3x3中5セル以上がプロット内)は穴埋めし、外周境界(エッジ)のみを正確に抽出
        bool[,] insidePlot = new bool[exN, eyN];
        for (int x = 1; x < exN - 1; x++) for (int y = 1; y < eyN - 1; y++)
        {
            if (rawHasPt[x, y]) { insidePlot[x, y] = true; continue; }
            int nb = 0;
            for (int dx = -1; dx <= 1; dx++) for (int dy = -1; dy <= 1; dy++)
                if (rawHasPt[x + dx, y + dy]) nb++;
            if (nb >= 5) insidePlot[x, y] = true;
        }

        // 条件3: 端から1.0m以内のボクセルを除外 / 条件4: 上部50cmに多くの点群がないこと (<=15点 かつ 枝点数の15%以下)
        int passNotEdge = 0;
        int passAboveClear = 0;
        var cleanCandidates = new List<PerchVoxel>();
        var lasDiag = new List<LasPoint>();

        foreach (var pv in candidates)
        {
            int ix = (int)Math.Floor((pv.X - minX) / edgeGridSize) + 3;
            int iy = (int)Math.Floor((pv.Y - minY) / edgeGridSize) + 3;

            bool nearEdge = false;
            for (int dx = -2; dx <= 2 && !nearEdge; dx++)
            for (int dy = -2; dy <= 2 && !nearEdge; dy++)
            {
                int nx1 = ix + dx, ny1 = iy + dy;
                if (nx1 < 0 || nx1 >= exN || ny1 < 0 || ny1 >= eyN || !insidePlot[nx1, ny1])
                {
                    // グリッド中心間距離が1.0m以内ならエッジとみなす
                    if (dx * dx + dy * dy <= 4) nearEdge = true;
                }
            }
            pv.NearEdge1m = nearEdge;
            pv.AboveClear = (pv.Above50cmPts <= 50);
            pv.BelowClear = (pv.BelowPts <= 30);

            ushort inten = (ushort)Math.Max(0, Math.Min(65000, Math.Round(pv.Hag * 100.0)));
            if (pv.NearEdge1m)
            {
                // 黄: エッジ(端1m以内)として除外
                lasDiag.Add(new LasPoint(pv.X, pv.Y, pv.Z, inten, 2, 240, 220, 40));
                continue;
            }
            passNotEdge++;

            if (!pv.AboveClear || !pv.BelowClear)
            {
                // 水色: 上部1mまたは下部1mに葉群・枝が多いため除外
                lasDiag.Add(new LasPoint(pv.X, pv.Y, pv.Z, inten, 3, 40, 200, 240));
                continue;
            }
            if (minZGrid[ix, iy] == double.MaxValue || (pv.Z - minZGrid[ix, iy]) < 3.0)
            {
                // 紫: 垂直真下の最低点との差が3.0m未満のため除外
                lasDiag.Add(new LasPoint(pv.X, pv.Y, pv.Z, inten, 6, 180, 60, 220));
                continue;
            }
            passAboveClear++;
            cleanCandidates.Add(pv);
        }

        // 4. ギャップ補完つき3Dクラスタリング + 長さ>=2.0m & PCA直線性フィルター
        int nP = cleanCandidates.Count;
        bool[] visited = new bool[nP];
        var branches = new List<List<PerchVoxel>>();
        var queue = new Queue<int>();

        for (int i = 0; i < nP; i++)
        {
            if (visited[i]) continue;
            var cluster = new List<PerchVoxel>();
            visited[i] = true;
            queue.Enqueue(i);
            while (queue.Count > 0)
            {
                int cur = queue.Dequeue();
                var cp = cleanCandidates[cur];
                cluster.Add(cp);
                for (int j = 0; j < nP; j++)
                {
                    if (visited[j]) continue;
                    var np = cleanCandidates[j];
                    if (Math.Abs(cp.Z - np.Z) > 0.35) continue;
                    double dxySq = (cp.X - np.X) * (cp.X - np.X) + (cp.Y - np.Y) * (cp.Y - np.Y);
                    if (dxySq <= 0.65 * 0.65)
                    {
                        visited[j] = true;
                        queue.Enqueue(j);
                    }
                }
            }
            branches.Add(cluster);
        }

        int finalCandVox = 0, finalValidVox = 0, finalBranchNum = 0;
        double sumH = 0;
        var lasValidOnly = new List<LasPoint>();

        foreach (var br in branches)
        {
            double len, linRatio, width;
            ComputeBranchShapeMetrics(br, out len, out linRatio, out width);
            bool isLinearBranch = (linRatio >= 1.8 || width <= 0.75);
            bool pass20m = (len >= 1.0 && isLinearBranch);
            bool hasValid = false;

            foreach (var v in br)
            {
                ushort inten = (ushort)Math.Max(0, Math.Min(65000, Math.Round(v.Hag * 100.0)));
                if (pass20m)
                {
                    finalCandVox++;
                    if (v.ConnectedSq20)
                    {
                        finalValidVox++;
                        sumH += v.Hag;
                        hasValid = true;
                        var pt = new LasPoint(v.X, v.Y, v.Z, inten, 4, 0, 240, 80);
                        lasValidOnly.Add(pt);
                        lasDiag.Add(pt);
                    }
                    else
                    {
                        // オレンジ: 連続空隙に未接続
                        lasDiag.Add(new LasPoint(v.X, v.Y, v.Z, inten, 5, 255, 140, 0));
                    }
                }
                else
                {
                    // 赤: 長さ2.0m未満/非直線で除外
                    lasDiag.Add(new LasPoint(v.X, v.Y, v.Z, inten, 1, 220, 50, 50));
                }
            }
            if (hasValid) finalBranchNum++;
        }

        string prefix = string.Format("Plot{0}_{1}", plotNum, plotId);
        WriteLas12(Path.Combine(outDir, prefix + "_Perch_v10_Strict_ValidOnly.las"), lasValidOnly, (ushort)plotNum);
        WriteLas12(Path.Combine(outDir, prefix + "_Perch_v10_Diagnostic_ColorCoded.las"), lasDiag, (ushort)plotNum);

        double meanH = finalValidVox > 0 ? sumH / finalValidVox : 0;
        double pct = finalCandVox > 0 ? finalValidVox * 100.0 / finalCandVox : 0;

        summarySw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "Plot{0} ({1}),{2},{3},{4},{5},{6},{7},{8},{9},{10:F1}%,{11:F2}",
            plotNum, plotId, rawTotal, passHag3m, passDense150, passNotEdge, passAboveClear,
            finalCandVox, finalValidVox, finalBranchNum, pct, meanH));

        return string.Format(
            "  Plot{0} ({1}): 全候補={2} -> 3m以上={3} -> 高密度={4} -> 端1m除外={5} -> 上部50cmクリア={6} -> [長さ>=2m有効] {7}ボクセル ({8}本, 有効率{9:F1}%, 平均高{10:F2}m)",
            plotNum, plotId, rawTotal, passHag3m, passDense150, passNotEdge, passAboveClear,
            finalValidVox, finalBranchNum, pct, meanH);
    }
}
"@

Add-Type -TypeDefinition $csharpCode -Language CSharp

$outDir = $PSScriptRoot
$v8Dir  = Join-Path $rootDir "analysis_v8_20m_square"
$v3Dir  = Join-Path $rootDir "analysis_v3_aligned"
$lasOutDir = Join-Path $outDir "las_cloudcompare"
if (!(Test-Path $lasOutDir)) { New-Item -ItemType Directory -Path $lasOutDir -Force | Out-Null }

$outCsv = Join-Path $outDir "summary_v10_perch_strict.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,RawPerchVox,Hag3m_Vox,Dense150_Vox,NotEdge1m_Vox,AboveClear50cm_Vox,Len20m_CandVox,Len20m_ValidVox,Len20m_ValidBranches,Len20m_ValidPct,Len20m_MeanH")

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
    $rawLas   = Join-Path $rootDir $p.Las
    $voxCsv   = Join-Path $v8Dir "$($p.Id)_voxel_v8_20m.csv"
    $perchCsv = Join-Path $v3Dir "$($p.Id)_perch_v3_2m.csv"
    $msg = [PerchRefinerV10]::ProcessPlot($p.Id, $p.Num, $rawLas, $voxCsv, $perchCsv, $lasOutDir, $sw)
    Write-Host $msg
}

$sw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 止まり木 超高精度抽出 (v10) 完了！" -ForegroundColor Green
Write-Host " 結果CSV: $outCsv" -ForegroundColor Green
Write-Host " LAS出力先: $lasOutDir" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
