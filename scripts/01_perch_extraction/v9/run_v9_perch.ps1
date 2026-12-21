$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
Set-Location -Path $rootDir

$logFile = Join-Path $PSScriptRoot "run_v9_perch_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host " 止まり木(パーチ) 高精度抽出プログラム v9" -ForegroundColor Cyan
Write-Host " (ギャップ補完 + 横長さ2.0m/1.5m連続 + PCA直線性フィルター)" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

$csharpCode = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class PerchRefinerV9
{
    public struct Point3D {
        public double X, Y, Z;
        public Point3D(double x, double y, double z) { X = x; Y = y; Z = z; }
    }

    public struct PerchVoxel {
        public double X, Y, Z, Hag;
        public int Ix, Iy, Iz;
        public int PointCount;
        public double StdZ;
        public bool ConnectedSq20;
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
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_PERCH_V9"), sysId, 20); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("KUMATAKA_PERCH_2M_FILTER"), genSw, 24); bw.Write(genSw);
            bw.Write((ushort)329); bw.Write((ushort)2026); bw.Write((ushort)227); bw.Write((uint)227);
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

    // 2D水平PCA固有値から「枝の水平スパン長」と「細長さ(直線性比率: lambda1/lambda2)」を計算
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

        // 2x2対称行列の固有値
        double trace = cxx + cyy;
        double det = cxx * cyy - cxy * cxy;
        double disc = Math.Sqrt(Math.Max(0.0, trace * trace * 0.25 - det));
        double lam1 = trace * 0.5 + disc;
        double lam2 = Math.Max(0.0025, trace * 0.5 - disc); // 最小分散フロア (5cm)

        pcaLinearityRatio = Math.Sqrt(lam1 / lam2);

        // 主軸方向ベクトル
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

        // 主軸への射影長(枝の長さ)と直交軸への射影幅(枝の太さ/広がり)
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
        horizLength = (maxProj1 - minProj1) + 0.25; // ボクセル幅25cmを加算
        maxWidth    = (maxProj2 - minProj2) + 0.25;
    }

    public static void ProcessPlot(string plotId, int plotNum, string voxCsvPath, string perchCsvPath, string outDir, StreamWriter summarySw)
    {
        if (!File.Exists(voxCsvPath) || !File.Exists(perchCsvPath))
        {
            Console.WriteLine("  [Skip] Missing file for Plot " + plotNum);
            return;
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

        int nx = (int)Math.Round((maxX - minX) / vsize) + 4;
        int ny = (int)Math.Round((maxY - minY) / vsize) + 4;
        int nz = (int)Math.Round((maxZ - minZ) / vsize) + 4;
        bool[,,] sq20ReachGrid = new bool[nx, ny, nz];
        for (int i = 0; i < voxCoords.Count; i++)
        {
            if (!isReachList[i]) continue;
            int ix = (int)Math.Round((voxCoords[i].X - minX) / vsize) + 1;
            int iy = (int)Math.Round((voxCoords[i].Y - minY) / vsize) + 1;
            int iz = (int)Math.Round((voxCoords[i].Z - minZ) / vsize) + 1;
            if (ix >= 0 && ix < nx && iy >= 0 && iy < ny && iz >= 0 && iz < nz)
                sq20ReachGrid[ix, iy, iz] = true;
        }

        // 2. 既存の止まり木候補(25cmボクセル, >=2.0m)を読み込み、2.0m連続空間との接続を判定
        var perches = new List<PerchVoxel>();
        using (var sr = new StreamReader(perchCsvPath))
        {
            sr.ReadLine();
            string line;
            while ((line = sr.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                var sp = line.Split(',');
                if (sp.Length < 6) continue;
                var pv = new PerchVoxel();
                pv.X = double.Parse(sp[0], CultureInfo.InvariantCulture);
                pv.Y = double.Parse(sp[1], CultureInfo.InvariantCulture);
                pv.Z = double.Parse(sp[2], CultureInfo.InvariantCulture);
                pv.Hag = double.Parse(sp[3], CultureInfo.InvariantCulture);
                pv.PointCount = int.Parse(sp[4]);
                pv.StdZ = double.Parse(sp[5], CultureInfo.InvariantCulture);

                int vx = (int)Math.Round((pv.X - minX) / vsize) + 1;
                int vy = (int)Math.Round((pv.Y - minY) / vsize) + 1;
                int vz = (int)Math.Round((pv.Z - minZ) / vsize) + 1;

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
                perches.Add(pv);
            }
        }

        // 3. ギャップ補完つき3Dクラスタリング (水平距離 <= 0.65m かつ 垂直距離 <= 0.35m を同じ枝として連結)
        // ※葉の陰などによる50cm以内の欠損を自然に繋ぎ、かつ別の高さの枝が混ざらない設定
        int nP = perches.Count;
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
                var cp = perches[cur];
                cluster.Add(cp);
                for (int j = 0; j < nP; j++)
                {
                    if (visited[j]) continue;
                    var np = perches[j];
                    double dz = Math.Abs(cp.Z - np.Z);
                    if (dz > 0.35) continue;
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

        // 4. 各枝クラスターの長さ(>=2.0m / >=1.5m)と直線性(主軸長/幅 >= 2.0)を評価
        int rawTotal = nP;
        int rawValidSq20 = 0;

        int cand15mCount = 0, valid15mCount = 0, branch15mNum = 0;
        double sumH15m = 0;

        int cand20mCount = 0, valid20mCount = 0, branch20mNum = 0;
        double sumH20m = 0;

        var las20mOnly = new List<LasPoint>();
        var lasCompColor = new List<LasPoint>();

        foreach (var br in branches)
        {
            double len, linRatio, width;
            ComputeBranchShapeMetrics(br, out len, out linRatio, out width);

            // 直線性条件: 細長さ比 >= 1.8 (平たい葉群の塊を除外し、枝らしい線状構造のみ残す)
            bool isLinearBranch = (linRatio >= 1.8 || width <= 0.75);
            bool pass15m = (len >= 1.5 && isLinearBranch);
            bool pass20m = (len >= 2.0 && isLinearBranch);

            if (pass15m) branch15mNum++;
            if (pass20m) branch20mNum++;

            foreach (var v in br)
            {
                if (v.ConnectedSq20) rawValidSq20++;
                ushort inten = (ushort)Math.Max(0, Math.Min(65000, Math.Round(v.Hag * 100.0)));

                if (pass15m)
                {
                    cand15mCount++;
                    if (v.ConnectedSq20) { valid15mCount++; sumH15m += v.Hag; }
                }

                if (pass20m)
                {
                    cand20mCount++;
                    if (v.ConnectedSq20)
                    {
                        valid20mCount++;
                        sumH20m += v.Hag;
                        // 有効な2.0m枝 (明るい緑)
                        var pt = new LasPoint(v.X, v.Y, v.Z, inten, 4, 0, 240, 80);
                        las20mOnly.Add(pt);
                        lasCompColor.Add(pt);
                    }
                    else
                    {
                        // 長さ2mはあるが連続空間に面していない死に枝 (オレンジ)
                        lasCompColor.Add(new LasPoint(v.X, v.Y, v.Z, inten, 3, 255, 140, 0));
                    }
                }
                else if (pass15m)
                {
                    // 長さ1.5〜2.0mの枝 (黄色)
                    lasCompColor.Add(new LasPoint(v.X, v.Y, v.Z, inten, 2, 240, 220, 40));
                }
                else
                {
                    // 1.5m未満の短い枝や塊として除外された点 (赤)
                    lasCompColor.Add(new LasPoint(v.X, v.Y, v.Z, inten, 1, 220, 50, 50));
                }
            }
        }

        string prefix = string.Format("Plot{0}_{1}", plotNum, plotId);
        WriteLas12(Path.Combine(outDir, prefix + "_Perch_Len20m_Linear_ValidOnly.las"), las20mOnly, (ushort)plotNum);
        WriteLas12(Path.Combine(outDir, prefix + "_Perch_Refined_ColorCoded.las"), lasCompColor, (ushort)plotNum);

        double meanH20 = valid20mCount > 0 ? sumH20m / valid20mCount : 0;
        double meanH15 = valid15mCount > 0 ? sumH15m / valid15mCount : 0;
        double pct20 = cand20mCount > 0 ? valid20mCount * 100.0 / cand20mCount : 0;

        Console.WriteLine(string.Format(
            "  Plot{0} ({1}): 従来有効={2} -> [長さ>=1.5m直線] 候補={3}/有効={4}({5}本, 平均{6:F2}m) | [長さ>=2.0m直線] 候補={7}/有効={8}({9}本, 有効率{10:F1}%, 平均{11:F2}m)",
            plotNum, plotId, rawValidSq20,
            cand15mCount, valid15mCount, branch15mNum, meanH15,
            cand20mCount, valid20mCount, branch20mNum, pct20, meanH20));

        summarySw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "Plot{0} ({1}),{2},{3},{4},{5},{6},{7:F2},{8},{9},{10},{11:F1}%,{12:F2}",
            plotNum, plotId,
            rawTotal, rawValidSq20,
            cand15mCount, valid15mCount, branch15mNum, meanH15,
            cand20mCount, valid20mCount, branch20mNum, pct20, meanH20));
    }
}
"@

Add-Type -TypeDefinition $csharpCode -Language CSharp

$outDir = $PSScriptRoot
$v8Dir  = Join-Path $rootDir "analysis_v8_20m_square"
$v3Dir  = Join-Path $rootDir "analysis_v3_aligned"
$lasOutDir = Join-Path $outDir "las_cloudcompare"
if (!(Test-Path $lasOutDir)) { New-Item -ItemType Directory -Path $lasOutDir -Force | Out-Null }

$outCsv = Join-Path $outDir "summary_v9_perch_refined.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,Old_PerchTotal,Old_ValidSq20,Len15m_CandVox,Len15m_ValidVox,Len15m_BranchCount,Len15m_MeanH,Len20m_CandVox,Len20m_ValidVox,Len20m_BranchCount,Len20m_ValidPct,Len20m_MeanH")

$plots = @(
    @{ Id = "1-1"; Num = 1 },
    @{ Id = "1-2"; Num = 2 },
    @{ Id = "1-3"; Num = 3 },
    @{ Id = "1-4"; Num = 4 },
    @{ Id = "2-1"; Num = 5 },
    @{ Id = "2-2"; Num = 6 },
    @{ Id = "2-3"; Num = 7 },
    @{ Id = "2-4"; Num = 8 }
)

foreach ($p in $plots) {
    $voxCsv   = Join-Path $v8Dir "$($p.Id)_voxel_v8_20m.csv"
    $perchCsv = Join-Path $v3Dir "$($p.Id)_perch_v3_2m.csv"
    [PerchRefinerV9]::ProcessPlot($p.Id, $p.Num, $voxCsv, $perchCsv, $lasOutDir, $sw)
}

$sw.Close()
Write-Host "`n=====================================================" -ForegroundColor Green
Write-Host " 止まり木 高精度抽出 (長さ2.0m連続+直線性) 完了！" -ForegroundColor Green
Write-Host " 結果CSV: $outCsv" -ForegroundColor Green
Write-Host " LAS出力先: $lasOutDir" -ForegroundColor Green
Write-Host "=====================================================" -ForegroundColor Green
Stop-Transcript
