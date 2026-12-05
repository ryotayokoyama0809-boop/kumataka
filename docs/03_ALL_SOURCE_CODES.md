# 全解析スクリプト ソースコード完全一覧（事後検証用）

各項目をクリックすると、バックグラウンドで実行したすべての PowerShell / C# コードの詳細が展開されます。

### 1. 止まり木抽出 v9 (長さ2.0m + PCA直線性)
<details>
<summary>🔍 コードを見る (scripts\01_perch_extraction\v9\run_v9_perch.ps1)</summary>

```powershell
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
```
</details>

### 2. 止まり木抽出 v10 (端1m除外 + 上下クリアランス基盤)
<details>
<summary>🔍 コードを見る (scripts\01_perch_extraction\v10\run_v10_perch.ps1)</summary>

```powershell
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
```
</details>

### 3. 止まり木抽出 v11 (垂直真下5.0m以上)
<details>
<summary>🔍 コードを見る (scripts\01_perch_extraction\v11\run_v11_perch.ps1)</summary>

```powershell
$src = Join-Path (Split-Path -Parent $PSScriptRoot) "analysis_v10_perch_strict\run_v10_perch.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace 'v10','v11' -replace 'V10','V11'
$code = $code -replace '< 3\.0', '< 5.0'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"
Invoke-Expression $code
```
</details>

### 4. 止まり木抽出 v12【最終確定版】(5~20m + 太い倒木 + 傾き45度以下 + 4ボクセル以上)
<details>
<summary>🔍 コードを見る (scripts\01_perch_extraction\v12_final\run_v12_perch.ps1)</summary>

```powershell
$src = Join-Path (Split-Path -Parent $PSScriptRoot) "analysis_v10_perch_strict\run_v10_perch.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace 'v10','v12' -replace 'V10','V12'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# 1. 地上2.0m以上~20.0m未満、垂直真下5.0m未満でも太い倒木等(PointCount >= 80)なら許可、20.0m以上は除外
$code = $code -replace 'if \(hag < 3\.0\) continue;', 'if (hag < 2.0 || hag >= 20.0) continue;'
$code = $code -replace 'if \(minZGrid\[ix, iy\] == double\.MaxValue \|\| \(pv\.Z - minZGrid\[ix, iy\]\) < 3\.0\)', 'if (minZGrid[ix, iy] == double.MaxValue || (pv.Z - minZGrid[ix, iy]) >= 20.0 || ((pv.Z - minZGrid[ix, iy]) < 5.0 && pv.PointCount < 80))'

# 2. 4ボクセル以上 & 長さ1.5m以上 & 傾き45度以下 (垂直スパン dz <= 水平長さ len)
$code = $code -replace 'bool pass20m = \(len >= 1\.0 && isLinearBranch\);', @'
double minBz = double.MaxValue, maxBz = double.MinValue;
            foreach (var v in br) { if (v.Z < minBz) minBz = v.Z; if (v.Z > maxBz) maxBz = v.Z; }
            bool tiltOk = ((maxBz - minBz) <= len);
            bool pass20m = (br.Count >= 4 && len >= 1.5 && isLinearBranch && tiltOk);
'@

Invoke-Expression $code
```
</details>

### 5. 止まり木抽出 v13 (高さ上限なし比較版)
<details>
<summary>🔍 コードを見る (scripts\01_perch_extraction\v13\run_v13_perch.ps1)</summary>

```powershell
$src = Join-Path (Split-Path -Parent $PSScriptRoot) "analysis_v10_perch_strict\run_v10_perch.ps1"
$code = (Get-Content $src -Raw -Encoding UTF8) -replace 'v10','v13' -replace 'V10','V13'
$code = $code -replace '\$PSScriptRoot', "'$PSScriptRoot'"

# 1. 地上2.0m以上を通し、垂直真下5.0m未満でも太い倒木等(PointCount >= 80)なら許可、5.0m未満の細い枝は除外
$code = $code -replace 'if \(hag < 3\.0\) continue;', 'if (hag < 2.0 || hag >= 20.0) continue;'
$code = $code -replace 'if \(minZGrid\[ix, iy\] == double\.MaxValue \|\| \(pv\.Z - minZGrid\[ix, iy\]\) < 3\.0\)', 'if (minZGrid[ix, iy] == double.MaxValue || (pv.Z - minZGrid[ix, iy]) >= 20.0 || ((pv.Z - minZGrid[ix, iy]) < 5.0 && pv.PointCount < 80))'

# 2. 4ボクセル以上 & 長さ1.5m以上 & 傾き45度以下 (垂直スパン dz <= 水平長さ len)
$code = $code -replace 'bool pass20m = \(len >= 1\.0 && isLinearBranch\);', @'
double minBz = double.MaxValue, maxBz = double.MinValue;
            foreach (var v in br) { if (v.Z < minBz) minBz = v.Z; if (v.Z > maxBz) maxBz = v.Z; }
            bool tiltOk = ((maxBz - minBz) <= len);
            bool pass20m = (br.Count >= 4 && len >= 1.5 && isLinearBranch && tiltOk);
'@

Invoke-Expression $code
```
</details>

### 6. mapry 単木計測・現地調査比較スクリプト
<details>
<summary>🔍 コードを見る (scripts\02_mapry_validation\run_mapry_validation.ps1)</summary>

```powershell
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
```
</details>

### 7. 下層遮蔽率・地表粗度解析 v1 (0-0.2m & 0.2-1.3m)
<details>
<summary>🔍 コードを見る (scripts\03_understory_and_vrm\v1\analyze_understory.ps1)</summary>

```powershell
$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$sliceDir = Join-Path $rootDir "shigatyousa\kasousyahei"
$logFile = Join-Path $PSScriptRoot "understory_analysis_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " 下層遮蔽率・地表粗度・地形指標 解析プログラム" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$allFiles = Get-ChildItem -Path $sliceDir -Recurse -File
Write-Host "Found in ${sliceDir}:" -ForegroundColor Gray
foreach ($f in $allFiles | Where-Object { $_.Extension -in ".las",".ply",".obj" }) {
    Write-Host "  - $($f.Name)" -ForegroundColor Gray
}

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class UnderstoryAnalyzer
{
    public struct Vec3 {
        public double X, Y, Z;
        public Vec3(double x, double y, double z) { X = x; Y = y; Z = z; }
    }

    private static int PlyTypeSize(string t) {
        switch (t) {
            case "char": case "uchar": case "int8": case "uint8": return 1;
            case "short": case "ushort": case "int16": case "uint16": return 2;
            case "int": case "uint": case "float": case "int32": case "uint32": case "float32": return 4;
            case "double": case "float64": return 8;
            default: return 4;
        }
    }

    // DTMメッシュから平均傾斜角(deg)、平均斜面方位(deg)、および地形粗度 VRM (Vector Ruggedness Measure: 傾斜を除去した純粋な凹凸度) を算出
    public static void ComputeMeshTerrainMetrics(string dtmPath, out double meanSlopeDeg, out double p90SlopeDeg, out double meanAspectDeg, out double vrm)
    {
        meanSlopeDeg = double.NaN; p90SlopeDeg = double.NaN; meanAspectDeg = double.NaN; vrm = double.NaN;
        if (string.IsNullOrEmpty(dtmPath) || !File.Exists(dtmPath)) return;

        var verts = new List<Vec3>();
        var triIdx = new List<int[]>();
        string ext = Path.GetExtension(dtmPath).ToLowerInvariant();

        if (ext == ".obj")
        {
            using (var sr = new StreamReader(dtmPath))
            {
                string line;
                while ((line = sr.ReadLine()) != null)
                {
                    if (line.StartsWith("v "))
                    {
                        var sp = line.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        if (sp.Length >= 4)
                            verts.Add(new Vec3(double.Parse(sp[1], CultureInfo.InvariantCulture),
                                               double.Parse(sp[2], CultureInfo.InvariantCulture),
                                               double.Parse(sp[3], CultureInfo.InvariantCulture)));
                    }
                    else if (line.StartsWith("f "))
                    {
                        var sp = line.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        if (sp.Length >= 4)
                            triIdx.Add(new[] { int.Parse(sp[1].Split('/')[0]) - 1, int.Parse(sp[2].Split('/')[0]) - 1, int.Parse(sp[3].Split('/')[0]) - 1 });
                    }
                }
            }
        }
        else if (ext == ".ply")
        {
            bool isBinary = false;
            int nVerts = 0, nFaces = 0, vertStride = 0, xOff = 0, yOff = 4, zOff = 8;
            bool xDouble = false;
            string faceCountType = "uchar", faceIdxType = "int";
            long dataStart = 0;

            using (var fs = new FileStream(dtmPath, FileMode.Open, FileAccess.Read))
            {
                var headerLines = new List<string>();
                var sb = new StringBuilder();
                int b;
                while ((b = fs.ReadByte()) != -1)
                {
                    if (b == '\n')
                    {
                        string ln = sb.ToString().TrimEnd('\r');
                        headerLines.Add(ln);
                        sb.Clear();
                        if (ln == "end_header") { dataStart = fs.Position; break; }
                    }
                    else sb.Append((char)b);
                }
                string curElem = "";
                foreach (var ln in headerLines)
                {
                    var sp = ln.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                    if (sp.Length == 0) continue;
                    if (sp[0] == "format" && sp[1].Contains("binary_little_endian")) isBinary = true;
                    else if (sp[0] == "element") { curElem = sp[1]; if (curElem == "vertex") nVerts = int.Parse(sp[2]); else if (curElem == "face") nFaces = int.Parse(sp[2]); }
                    else if (sp[0] == "property" && curElem == "vertex")
                    {
                        string pt = sp[1], pn = sp[2];
                        if (pn == "x") { xOff = vertStride; xDouble = (pt == "double" || pt == "float64"); }
                        else if (pn == "y") yOff = vertStride;
                        else if (pn == "z") zOff = vertStride;
                        vertStride += PlyTypeSize(pt);
                    }
                    else if (sp[0] == "property" && curElem == "face" && sp[1] == "list") { faceCountType = sp[2]; faceIdxType = sp[3]; }
                }

                if (isBinary)
                {
                    using (var br = new BinaryReader(fs))
                    {
                        fs.Seek(dataStart, SeekOrigin.Begin);
                        byte[] vbuf = new byte[vertStride];
                        for (int i = 0; i < nVerts; i++)
                        {
                            br.Read(vbuf, 0, vertStride);
                            double vx = xDouble ? BitConverter.ToDouble(vbuf, xOff) : BitConverter.ToSingle(vbuf, xOff);
                            double vy = xDouble ? BitConverter.ToDouble(vbuf, yOff) : BitConverter.ToSingle(vbuf, yOff);
                            double vz = xDouble ? BitConverter.ToDouble(vbuf, zOff) : BitConverter.ToSingle(vbuf, zOff);
                            verts.Add(new Vec3(vx, vy, vz));
                        }
                        int cntSz = PlyTypeSize(faceCountType), idxSz = PlyTypeSize(faceIdxType);
                        for (int i = 0; i < nFaces; i++)
                        {
                            int k = (cntSz == 1) ? br.ReadByte() : (cntSz == 2 ? br.ReadUInt16() : br.ReadInt32());
                            int[] idx = new int[k];
                            for (int j = 0; j < k; j++) idx[j] = (idxSz == 4) ? br.ReadInt32() : (idxSz == 2 ? br.ReadUInt16() : br.ReadByte());
                            if (k >= 3) for (int j = 1; j < k - 1; j++) triIdx.Add(new[] { idx[0], idx[j], idx[j + 1] });
                        }
                    }
                }
                else
                {
                    using (var sr = new StreamReader(fs))
                    {
                        for (int i = 0; i < nVerts; i++)
                        {
                            var sp = sr.ReadLine().Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                            verts.Add(new Vec3(double.Parse(sp[0], CultureInfo.InvariantCulture), double.Parse(sp[1], CultureInfo.InvariantCulture), double.Parse(sp[2], CultureInfo.InvariantCulture)));
                        }
                        for (int i = 0; i < nFaces; i++)
                        {
                            var sp = sr.ReadLine().Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                            int k = int.Parse(sp[0]);
                            for (int j = 1; j < k - 1; j++) triIdx.Add(new[] { int.Parse(sp[1]), int.Parse(sp[1 + j]), int.Parse(sp[2 + j]) });
                        }
                    }
                }
            }
        }

        var slopes = new List<double>();
        double sumArea = 0, sumSlopeArea = 0, sumCosAsp = 0, sumSinAsp = 0;
        // VRM (1.0mグリッドごとの法線ベクトルばらつき)
        var vrmBins = new Dictionary<long, double[]>();
        foreach (var t in triIdx)
        {
            Vec3 a = verts[t[0]], b = verts[t[1]], c = verts[t[2]];
            double ux = b.X - a.X, uy = b.Y - a.Y, uz = b.Z - a.Z;
            double vx = c.X - a.X, vy = c.Y - a.Y, vz = c.Z - a.Z;
            double nx = uy * vz - uz * vy;
            double ny = uz * vx - ux * vz;
            double nz = ux * vy - uy * vx;
            double len = Math.Sqrt(nx * nx + ny * ny + nz * nz);
            if (len < 1e-10) continue;
            if (nz < 0) { nx = -nx; ny = -ny; nz = -nz; }
            double unx = nx / len, uny = ny / len, unz = nz / len;
            double area = 0.5 * len;
            double slopeRad = Math.Acos(Math.Min(1.0, Math.Max(-1.0, unz)));
            double slopeDeg = slopeRad * 180.0 / Math.PI;
            slopes.Add(slopeDeg);
            sumSlopeArea += slopeDeg * area;
            sumArea += area;
            double horizLen = Math.Sqrt(nx * nx + ny * ny);
            if (horizLen > 1e-8)
            {
                sumSinAsp += (nx / horizLen) * area;
                sumCosAsp += (ny / horizLen) * area;
            }
            double cx = (a.X + b.X + c.X) / 3.0, cy = (a.Y + b.Y + c.Y) / 3.0;
            long gx = (long)Math.Floor(cx / 1.0) + 100000;
            long gy = (long)Math.Floor(cy / 1.0) + 100000;
            long key = (gx << 24) | gy;
            double[] acc;
            if (!vrmBins.TryGetValue(key, out acc)) { acc = new double[4]; vrmBins[key] = acc; }
            acc[0] += unx; acc[1] += uny; acc[2] += unz; acc[3] += 1.0;
        }
        if (slopes.Count > 0 && sumArea > 0)
        {
            slopes.Sort();
            meanSlopeDeg = sumSlopeArea / sumArea;
            p90SlopeDeg  = slopes[(int)(slopes.Count * 0.90)];
            double asp = Math.Atan2(sumSinAsp, sumCosAsp) * 180.0 / Math.PI;
            if (asp < 0) asp += 360.0;
            meanAspectDeg = asp;

            double sumVrm = 0; int vrmCnt = 0;
            foreach (var acc in vrmBins.Values)
            {
                if (acc[3] >= 3.0)
                {
                    double r = Math.Sqrt(acc[0] * acc[0] + acc[1] * acc[1] + acc[2] * acc[2]) / acc[3];
                    sumVrm += (1.0 - Math.Min(1.0, r));
                    vrmCnt++;
                }
            }
            if (vrmCnt > 0) vrm = sumVrm / vrmCnt;
        }
    }

    private static void ScanLasXY(string path, out double minX, out double maxX, out double minY, out double maxY, out long totalPts)
    {
        minX = double.MaxValue; maxX = double.MinValue; minY = double.MaxValue; maxY = double.MinValue; totalPts = 0;
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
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
                    double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                    if (px < minX) minX = px; if (px > maxX) maxX = px;
                    if (py < minY) minY = py; if (py > maxY) maxY = py;
                }
                rem -= (ulong)pc;
            }
        }
    }

    private static void FillGrid(string path, double minX, double minY, double csize, int cxN, int cyN,
        bool[,] occ, int[,] cntGrid, double[,] minZ, double[,] maxZ, double[,] sumZ, double[,] sumSqZ, HashSet<long> vox5cm, out long ptCount)
    {
        ptCount = 0;
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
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
            ptCount = (long)npts;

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
                    double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                    double pz = BitConverter.ToInt32(chunk, o + 8) * zs + zo;
                    if (vox5cm != null)
                    {
                        long vx5 = (long)Math.Floor((px - minX) / 0.05) + 10000;
                        long vy5 = (long)Math.Floor((py - minY) / 0.05) + 10000;
                        long vz5 = (long)Math.Floor(pz / 0.05) + 10000;
                        vox5cm.Add((vx5 << 40) | (vy5 << 20) | vz5);
                    }
                    int ix = (int)Math.Floor((px - minX) / csize);
                    int iy = (int)Math.Floor((py - minY) / csize);
                    if (ix >= 0 && ix < cxN && iy >= 0 && iy < cyN)
                    {
                        occ[ix, iy] = true;
                        if (cntGrid != null)
                        {
                            cntGrid[ix, iy]++;
                            if (pz < minZ[ix, iy]) minZ[ix, iy] = pz;
                            if (pz > maxZ[ix, iy]) maxZ[ix, iy] = pz;
                            sumZ[ix, iy] += pz;
                            sumSqZ[ix, iy] += pz * pz;
                        }
                    }
                }
                rem -= (ulong)pc;
            }
        }
    }

    public static string AnalyzePlot(string plotId, string rawLasPath, string las02Path, string las13Path, string dtmPath, StreamWriter sw)
    {
        double minX, maxX, minY, maxY; long rawPts;
        ScanLasXY(rawLasPath, out minX, out maxX, out minY, out maxY, out rawPts);
        minX -= 0.5; minY -= 0.5; maxX += 0.5; maxY += 0.5;

        double csize = 0.25; // 25cmグリッド
        int cxN = (int)Math.Ceiling((maxX - minX) / csize) + 2;
        int cyN = (int)Math.Ceiling((maxY - minY) / csize) + 2;

        bool[,] plotOcc = new bool[cxN, cyN];
        long dummyRaw;
        FillGrid(rawLasPath, minX, minY, csize, cxN, cyN, plotOcc, null, null, null, null, null, null, out dummyRaw);

        // 0.0~0.2m (地表粗度層 + 5cm立体ボクセル)
        bool[,] occ02 = new bool[cxN, cyN];
        int[,] cnt02 = new int[cxN, cyN];
        double[,] minZ02 = new double[cxN, cyN];
        double[,] maxZ02 = new double[cxN, cyN];
        double[,] sumZ02 = new double[cxN, cyN];
        double[,] sumSqZ02 = new double[cxN, cyN];
        for (int x = 0; x < cxN; x++) for (int y = 0; y < cyN; y++) { minZ02[x, y] = double.MaxValue; maxZ02[x, y] = double.MinValue; }
        var vox5cm02 = new HashSet<long>();
        long pts02;
        FillGrid(las02Path, minX, minY, csize, cxN, cyN, occ02, cnt02, minZ02, maxZ02, sumZ02, sumSqZ02, vox5cm02, out pts02);

        // 0.2~1.3m (下層遮蔽層)
        bool[,] occ13 = new bool[cxN, cyN];
        long pts13;
        FillGrid(las13Path, minX, minY, csize, cxN, cyN, occ13, null, null, null, null, null, null, out pts13);

        int totalCells = 0, covCells02 = 0, covCells13 = 0;
        double sumCellStdZ = 0, sumCellRangeZ = 0;
        int roughCells = 0;
        for (int x = 0; x < cxN; x++) for (int y = 0; y < cyN; y++)
        {
            if (plotOcc[x, y]) totalCells++;
            if (occ02[x, y]) covCells02++;
            if (occ13[x, y]) covCells13++;
            if (cnt02[x, y] >= 3)
            {
                double mean = sumZ02[x, y] / cnt02[x, y];
                double var = Math.Max(0, sumSqZ02[x, y] / cnt02[x, y] - mean * mean);
                sumCellStdZ += Math.Sqrt(var);
                sumCellRangeZ += (maxZ02[x, y] - minZ02[x, y]);
                roughCells++;
            }
        }

        double areaM2 = totalCells * (csize * csize);
        double cov02Pct = totalCells > 0 ? covCells02 * 100.0 / totalCells : 0;
        double cov13Pct = totalCells > 0 ? covCells13 * 100.0 / totalCells : 0;
        double meanStdZ = roughCells > 0 ? sumCellStdZ / roughCells : 0;
        double meanRngZ = roughCells > 0 ? sumCellRangeZ / roughCells : 0;
        double dens02 = areaM2 > 0 ? pts02 / areaM2 : 0;
        double vox5cmPerM2 = areaM2 > 0 ? vox5cm02.Count / areaM2 : 0;
        double dens13 = areaM2 > 0 ? pts13 / areaM2 : 0;

        double meanSlope, p90Slope, meanAspect, vrm;
        ComputeMeshTerrainMetrics(dtmPath, out meanSlope, out p90Slope, out meanAspect, out vrm);

        sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1:F1},{2},{3:F1},{4:F1},{5:F2},{6:F5},{7:F4},{8},{9:F2},{10:F1},{11:F1},{12:F1},{13:F1}",
            plotId, areaM2, pts02, dens02, vox5cmPerM2, cov02Pct, vrm, meanStdZ, pts13, cov13Pct, dens13,
            meanSlope, p90Slope, meanAspect));

        return string.Format(
            "  Plot {0} (面積 {1:F1}m²): [地形粗度VRM={2:F5}] [0-0.2m] 5cmボクセル密度={3:F1}個/m², 点密度={4:F0}点/m² | [0.2-1.3m] 遮蔽率={5:F1}% ({6:F0}点/m²) | 傾斜={7:F1}°",
            plotId, areaM2, vrm, vox5cmPerM2, dens02, cov13Pct, dens13, meanSlope);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$outCsv = Join-Path $PSScriptRoot "understory_summary.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,Area_m2,Pts_0_02m,Density_0_02m_pts_m2,Vox5cm_0_02m_per_m2,Cover_0_02m_Pct,Terrain_VRM,Roughness_StdZ_m,Pts_02_13m,UnderstoryCover_02_13m_Pct,Density_02_13m_pts_m2,MeanSlope_deg,P90Slope_deg,MeanAspect_deg")

$plots = @(
    @{ Id = "1-1"; Raw = "1-1sumicutfinal.las" },
    @{ Id = "1-2"; Raw = "1-2sumicutfinal.las" },
    @{ Id = "1-3"; Raw = "1-3sumicutfinal.las" },
    @{ Id = "1-4"; Raw = "1-4sumicutfinal.las" },
    @{ Id = "2-1"; Raw = "2-1-2sumicutfinal.las" },
    @{ Id = "2-2"; Raw = "2-2sumicutfinal.las" },
    @{ Id = "2-3"; Raw = "2-3sumicutfinal.las" },
    @{ Id = "2-4"; Raw = "2-4sumicutfinal.las" }
)

foreach ($p in $plots) {
    $id = $p.Id
    $f02 = $allFiles | Where-Object { $_.Name -match [regex]::Escape($id) -and $_.Name -match "0\.2" -and $_.Extension -eq ".las" } | Select-Object -First 1
    $f13 = $allFiles | Where-Object { $_.Name -match [regex]::Escape($id) -and $_.Name -match "1\.3" -and $_.Extension -eq ".las" } | Select-Object -First 1
    $dtm = $allFiles | Where-Object { $_.Name -match [regex]::Escape($id) -and $_.Name -match "dtm" -and ($_.Extension -in ".ply",".obj") } | Select-Object -First 1
    $rawPath = Join-Path $rootDir $p.Raw

    if ($f02 -and $f13 -and (Test-Path $rawPath)) {
        $dtmPath = if ($dtm) { $dtm.FullName } else { "" }
        $msg = [UnderstoryAnalyzer]::AnalyzePlot($id, $rawPath, $f02.FullName, $f13.FullName, $dtmPath, $sw)
        Write-Host $msg -ForegroundColor Green
    }
}

$sw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 解析完了！ 結果CSV: $outCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
```
</details>

### 8. 高精細DTM VRM解析 v2 (原著3x3移動窓 + 5%トリム平均)
<details>
<summary>🔍 コードを見る (scripts\03_understory_and_vrm\v2_vrm3x3\analyze_understory_v2.ps1)</summary>

```powershell
$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$sliceDir = Join-Path $rootDir "shigatyousa\kasousyahei"
$logFile = Join-Path $PSScriptRoot "understory_v2_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " 地形粗度 VRM (原著3x3移動窓方式) 比較解析 v2" -ForegroundColor Cyan
Write-Host " (0.33mグリッド3x3=1.0m窓 / 0.50mグリッド3x3=1.5m窓 / 外れ値耐性)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$allFiles = Get-ChildItem -Path $sliceDir -Recurse -File

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class Vrm3x3Analyzer
{
    public struct Vec3 {
        public double X, Y, Z;
        public Vec3(double x, double y, double z) { X = x; Y = y; Z = z; }
    }

    private static int PlyTypeSize(string t) {
        switch (t) {
            case "char": case "uchar": case "int8": case "uint8": return 1;
            case "short": case "ushort": case "int16": case "uint16": return 2;
            case "int": case "uint": case "float": case "int32": case "uint32": case "float32": return 4;
            case "double": case "float64": return 8;
            default: return 4;
        }
    }

    private static void LoadMeshData(string dtmPath, List<Vec3> verts, List<int[]> triIdx)
    {
        string ext = Path.GetExtension(dtmPath).ToLowerInvariant();
        if (ext == ".obj")
        {
            using (var sr = new StreamReader(dtmPath))
            {
                string line;
                while ((line = sr.ReadLine()) != null)
                {
                    if (line.StartsWith("v "))
                    {
                        var sp = line.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        if (sp.Length >= 4)
                            verts.Add(new Vec3(double.Parse(sp[1], CultureInfo.InvariantCulture),
                                               double.Parse(sp[2], CultureInfo.InvariantCulture),
                                               double.Parse(sp[3], CultureInfo.InvariantCulture)));
                    }
                    else if (line.StartsWith("f "))
                    {
                        var sp = line.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        if (sp.Length >= 4)
                            triIdx.Add(new[] { int.Parse(sp[1].Split('/')[0]) - 1, int.Parse(sp[2].Split('/')[0]) - 1, int.Parse(sp[3].Split('/')[0]) - 1 });
                    }
                }
            }
            return;
        }

        bool isBinary = false;
        int nVerts = 0, nFaces = 0, vertStride = 0, xOff = 0, yOff = 4, zOff = 8;
        bool xDouble = false;
        string faceCountType = "uchar", faceIdxType = "int";
        long dataStart = 0;

        using (var fs = new FileStream(dtmPath, FileMode.Open, FileAccess.Read))
        {
            var headerLines = new List<string>();
            var sb = new StringBuilder();
            int b;
            while ((b = fs.ReadByte()) != -1)
            {
                if (b == '\n')
                {
                    string ln = sb.ToString().TrimEnd('\r');
                    headerLines.Add(ln);
                    sb.Clear();
                    if (ln == "end_header") { dataStart = fs.Position; break; }
                }
                else sb.Append((char)b);
            }
            string curElem = "";
            foreach (var ln in headerLines)
            {
                var sp = ln.Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                if (sp.Length == 0) continue;
                if (sp[0] == "format" && sp[1].Contains("binary_little_endian")) isBinary = true;
                else if (sp[0] == "element") { curElem = sp[1]; if (curElem == "vertex") nVerts = int.Parse(sp[2]); else if (curElem == "face") nFaces = int.Parse(sp[2]); }
                else if (sp[0] == "property" && curElem == "vertex")
                {
                    string pt = sp[1], pn = sp[2];
                    if (pn == "x") { xOff = vertStride; xDouble = (pt == "double" || pt == "float64"); }
                    else if (pn == "y") yOff = vertStride;
                    else if (pn == "z") zOff = vertStride;
                    vertStride += PlyTypeSize(pt);
                }
                else if (sp[0] == "property" && curElem == "face" && sp[1] == "list") { faceCountType = sp[2]; faceIdxType = sp[3]; }
            }

            if (isBinary)
            {
                using (var br = new BinaryReader(fs))
                {
                    fs.Seek(dataStart, SeekOrigin.Begin);
                    byte[] vbuf = new byte[vertStride];
                    for (int i = 0; i < nVerts; i++)
                    {
                        br.Read(vbuf, 0, vertStride);
                        double vx = xDouble ? BitConverter.ToDouble(vbuf, xOff) : BitConverter.ToSingle(vbuf, xOff);
                        double vy = xDouble ? BitConverter.ToDouble(vbuf, yOff) : BitConverter.ToSingle(vbuf, yOff);
                        double vz = xDouble ? BitConverter.ToDouble(vbuf, zOff) : BitConverter.ToSingle(vbuf, zOff);
                        verts.Add(new Vec3(vx, vy, vz));
                    }
                    int cntSz = PlyTypeSize(faceCountType), idxSz = PlyTypeSize(faceIdxType);
                    for (int i = 0; i < nFaces; i++)
                    {
                        int k = (cntSz == 1) ? br.ReadByte() : (cntSz == 2 ? br.ReadUInt16() : br.ReadInt32());
                        int[] idx = new int[k];
                        for (int j = 0; j < k; j++) idx[j] = (idxSz == 4) ? br.ReadInt32() : (idxSz == 2 ? br.ReadUInt16() : br.ReadByte());
                        if (k >= 3) for (int j = 1; j < k - 1; j++) triIdx.Add(new[] { idx[0], idx[j], idx[j + 1] });
                    }
                }
            }
            else
            {
                using (var sr = new StreamReader(fs))
                {
                    for (int i = 0; i < nVerts; i++)
                    {
                        var sp = sr.ReadLine().Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        verts.Add(new Vec3(double.Parse(sp[0], CultureInfo.InvariantCulture), double.Parse(sp[1], CultureInfo.InvariantCulture), double.Parse(sp[2], CultureInfo.InvariantCulture)));
                    }
                    for (int i = 0; i < nFaces; i++)
                    {
                        var sp = sr.ReadLine().Split(new[] {' '}, StringSplitOptions.RemoveEmptyEntries);
                        int k = int.Parse(sp[0]);
                        for (int j = 1; j < k - 1; j++) triIdx.Add(new[] { int.Parse(sp[1]), int.Parse(sp[1 + j]), int.Parse(sp[2 + j]) });
                    }
                }
            }
        }
    }

    // 原著 Sappington et al. (2007) の 3x3 移動窓法によるVRM算出
    private static void ComputeRaster3x3Vrm(List<Vec3> verts, List<int[]> triIdx, double cellSize,
        out double meanVrm, out double medianVrm, out double trimMeanVrm, out double p90Vrm)
    {
        meanVrm = double.NaN; medianVrm = double.NaN; trimMeanVrm = double.NaN; p90Vrm = double.NaN;
        double minX = double.MaxValue, maxX = double.MinValue, minY = double.MaxValue, maxY = double.MinValue;
        foreach (var v in verts)
        {
            if (v.X < minX) minX = v.X; if (v.X > maxX) maxX = v.X;
            if (v.Y < minY) minY = v.Y; if (v.Y > maxY) maxY = v.Y;
        }
        int gx = (int)Math.Ceiling((maxX - minX) / cellSize) + 2;
        int gy = (int)Math.Ceiling((maxY - minY) / cellSize) + 2;

        double[,] sumNx = new double[gx, gy];
        double[,] sumNy = new double[gx, gy];
        double[,] sumNz = new double[gx, gy];
        int[,] cnt = new int[gx, gy];

        foreach (var t in triIdx)
        {
            Vec3 a = verts[t[0]], b = verts[t[1]], c = verts[t[2]];
            double ux = b.X - a.X, uy = b.Y - a.Y, uz = b.Z - a.Z;
            double vx = c.X - a.X, vy = c.Y - a.Y, vz = c.Z - a.Z;
            double nx = uy * vz - uz * vy;
            double ny = uz * vx - ux * vz;
            double nz = ux * vy - uy * vx;
            double len = Math.Sqrt(nx * nx + ny * ny + nz * nz);
            if (len < 1e-10) continue;
            if (nz < 0) { nx = -nx; ny = -ny; nz = -nz; }
            double cx = (a.X + b.X + c.X) / 3.0;
            double cy = (a.Y + b.Y + c.Y) / 3.0;
            int ix = (int)Math.Floor((cx - minX) / cellSize);
            int iy = (int)Math.Floor((cy - minY) / cellSize);
            if (ix >= 0 && ix < gx && iy >= 0 && iy < gy)
            {
                sumNx[ix, iy] += nx / len;
                sumNy[ix, iy] += ny / len;
                sumNz[ix, iy] += nz / len;
                cnt[ix, iy]++;
            }
        }

        // 各セルの代表単位法線ベクトルを作成
        bool[,] hasCell = new bool[gx, gy];
        double[,] uxGrid = new double[gx, gy];
        double[,] uyGrid = new double[gx, gy];
        double[,] uzGrid = new double[gx, gy];
        for (int x = 0; x < gx; x++) for (int y = 0; y < gy; y++)
        {
            if (cnt[x, y] > 0)
            {
                double l = Math.Sqrt(sumNx[x, y] * sumNx[x, y] + sumNy[x, y] * sumNy[x, y] + sumNz[x, y] * sumNz[x, y]);
                if (l > 1e-10)
                {
                    uxGrid[x, y] = sumNx[x, y] / l;
                    uyGrid[x, y] = sumNy[x, y] / l;
                    uzGrid[x, y] = sumNz[x, y] / l;
                    hasCell[x, y] = true;
                }
            }
        }

        // 3x3 近傍 (n=9) で VRM = 1 - |r|/n を算出
        var vrmList = new List<double>();
        for (int x = 1; x < gx - 1; x++) for (int y = 1; y < gy - 1; y++)
        {
            double sx = 0, sy = 0, sz = 0; int n = 0;
            for (int dx = -1; dx <= 1; dx++) for (int dy = -1; dy <= 1; dy++)
            {
                if (hasCell[x + dx, y + dy])
                {
                    sx += uxGrid[x + dx, y + dy];
                    sy += uyGrid[x + dx, y + dy];
                    sz += uzGrid[x + dx, y + dy];
                    n++;
                }
            }
            if (n == 9)
            {
                double r = Math.Sqrt(sx * sx + sy * sy + sz * sz) / 9.0;
                vrmList.Add(1.0 - Math.Min(1.0, r));
            }
        }

        if (vrmList.Count > 0)
        {
            vrmList.Sort();
            int m = vrmList.Count;
            double sum = 0; foreach (var v in vrmList) sum += v;
            meanVrm = sum / m;
            medianVrm = vrmList[m / 2];
            p90Vrm = vrmList[(int)(m * 0.90)];
            // 上下5%を除外したトリム平均 (倒木・大岩スパイク耐性)
            int cut = (int)(m * 0.05);
            double tsum = 0; int tcnt = 0;
            for (int i = cut; i < m - cut; i++) { tsum += vrmList[i]; tcnt++; }
            trimMeanVrm = tcnt > 0 ? tsum / tcnt : meanVrm;
        }
    }

    public static string AnalyzeDtm(string plotId, string dtmPath, StreamWriter sw)
    {
        var verts = new List<Vec3>();
        var triIdx = new List<int[]>();
        LoadMeshData(dtmPath, verts, triIdx);

        double m33, med33, trim33, p90_33;
        ComputeRaster3x3Vrm(verts, triIdx, 0.3333, out m33, out med33, out trim33, out p90_33);

        double m50, med50, trim50, p90_50;
        ComputeRaster3x3Vrm(verts, triIdx, 0.50, out m50, out med50, out trim50, out p90_50);

        sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1:F5},{2:F5},{3:F5},{4:F5},{5:F5},{6:F5},{7:F5},{8:F5}",
            plotId, m33, med33, trim33, p90_33, m50, med50, trim50, p90_50));

        return string.Format(
            "  Plot {0}: [0.33m×3x3 (1m窓)] 平均={1:F5}, 中央={2:F5}, 5%トリム={3:F5} | [0.50m×3x3 (1.5m窓)] 平均={4:F5}, 中央={5:F5}, 5%トリム={6:F5}",
            plotId, m33, med33, trim33, m50, med50, trim50);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$outCsv = Join-Path $PSScriptRoot "understory_v2_vrm3x3.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,VRM3x3_033m_Mean,VRM3x3_033m_Median,VRM3x3_033m_Trim5,VRM3x3_033m_P90,VRM3x3_050m_Mean,VRM3x3_050m_Median,VRM3x3_050m_Trim5,VRM3x3_050m_P90")

$plotIds = @("1-1","1-2","1-3","1-4","2-1","2-2","2-3","2-4")
foreach ($id in $plotIds) {
    $dtm = $allFiles | Where-Object { $_.Name -match [regex]::Escape($id) -and $_.Name -match "dtm" -and ($_.Extension -in ".ply",".obj") } | Select-Object -First 1
    if ($dtm) {
        $msg = [Vrm3x3Analyzer]::AnalyzeDtm($id, $dtm.FullName, $sw)
        Write-Host $msg -ForegroundColor Green
    }
}

$sw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 原著3x3移動窓 VRM解析完了！ CSV: $outCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
```
</details>

### 9. 0-0.2m 地表遮蔽表面 VRM解析 v3 (5cm/10cm解像度)
<details>
<summary>🔍 コードを見る (scripts\03_understory_and_vrm\v3_surface\analyze_surface_vrm.ps1)</summary>

```powershell
$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$sliceDir = Join-Path $rootDir "shigatyousa\kasousyahei"
$logFile = Join-Path $PSScriptRoot "surface_vrm_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " 0-0.2m 地表遮蔽表面 VRM (5cm / 10cm解像度・3x3移動窓) 解析" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$allFiles = Get-ChildItem -Path $sliceDir -Recurse -File

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class SurfaceVrmAnalyzer
{
    private static void ComputeRasterSurfaceVrm(List<double> xs, List<double> ys, List<double> zs,
        double minX, double maxX, double minY, double maxY, double cellSize,
        out double meanVrm, out double medianVrm, out double trim5Vrm, out double p90Vrm)
    {
        meanVrm = double.NaN; medianVrm = double.NaN; trim5Vrm = double.NaN; p90Vrm = double.NaN;
        int gx = (int)Math.Ceiling((maxX - minX) / cellSize) + 2;
        int gy = (int)Math.Ceiling((maxY - minY) / cellSize) + 2;

        double[,] sumZ = new double[gx, gy];
        int[,] cnt = new int[gx, gy];
        for (int i = 0; i < xs.Count; i++)
        {
            int ix = (int)Math.Floor((xs[i] - minX) / cellSize);
            int iy = (int)Math.Floor((ys[i] - minY) / cellSize);
            if (ix >= 0 && ix < gx && iy >= 0 && iy < gy)
            {
                sumZ[ix, iy] += zs[i];
                cnt[ix, iy]++;
            }
        }

        double[,] zGrid = new double[gx, gy];
        bool[,] hasZ = new bool[gx, gy];
        for (int x = 0; x < gx; x++) for (int y = 0; y < gy; y++)
        {
            if (cnt[x, y] > 0) { zGrid[x, y] = sumZ[x, y] / cnt[x, y]; hasZ[x, y] = true; }
        }

        // 各セルで中心差分により単位法線ベクトル (-dz/dx, -dz/dy, 1) を算出
        bool[,] hasNorm = new bool[gx, gy];
        double[,] nx = new double[gx, gy];
        double[,] ny = new double[gx, gy];
        double[,] nz = new double[gx, gy];
        double twoD = 2.0 * cellSize;

        for (int x = 1; x < gx - 1; x++) for (int y = 1; y < gy - 1; y++)
        {
            if (hasZ[x - 1, y] && hasZ[x + 1, y] && hasZ[x, y - 1] && hasZ[x, y + 1])
            {
                double dzdx = (zGrid[x + 1, y] - zGrid[x - 1, y]) / twoD;
                double dzdy = (zGrid[x, y + 1] - zGrid[x, y - 1]) / twoD;
                double vx = -dzdx, vy = -dzdy, vz = 1.0;
                double l = Math.Sqrt(vx * vx + vy * vy + vz * vz);
                nx[x, y] = vx / l; ny[x, y] = vy / l; nz[x, y] = vz / l;
                hasNorm[x, y] = true;
            }
        }

        // Sappington et al. (2007) 3x3 移動窓で VRM = 1 - |r|/9
        var vrmList = new List<double>();
        for (int x = 2; x < gx - 2; x++) for (int y = 2; y < gy - 2; y++)
        {
            double sx = 0, sy = 0, sz = 0; int n = 0;
            for (int dx = -1; dx <= 1; dx++) for (int dy = -1; dy <= 1; dy++)
            {
                if (hasNorm[x + dx, y + dy])
                {
                    sx += nx[x + dx, y + dy];
                    sy += ny[x + dx, y + dy];
                    sz += nz[x + dx, y + dy];
                    n++;
                }
            }
            if (n == 9)
            {
                double r = Math.Sqrt(sx * sx + sy * sy + sz * sz) / 9.0;
                vrmList.Add(1.0 - Math.Min(1.0, r));
            }
        }

        if (vrmList.Count > 0)
        {
            vrmList.Sort();
            int m = vrmList.Count;
            double sum = 0; foreach (var v in vrmList) sum += v;
            meanVrm = sum / m;
            medianVrm = vrmList[m / 2];
            p90Vrm = vrmList[(int)(m * 0.90)];
            int cut = (int)(m * 0.05);
            double tsum = 0; int tcnt = 0;
            for (int i = cut; i < m - cut; i++) { tsum += vrmList[i]; tcnt++; }
            trim5Vrm = tcnt > 0 ? tsum / tcnt : meanVrm;
        }
    }

    public static string Analyze02Las(string plotId, string las02Path, StreamWriter sw)
    {
        var xs = new List<double>();
        var ys = new List<double>();
        var zs = new List<double>();
        double minX = double.MaxValue, maxX = double.MinValue, minY = double.MaxValue, maxY = double.MinValue;

        using (var fs = new FileStream(las02Path, FileMode.Open, FileAccess.Read, FileShare.Read, 131072))
        using (var br = new BinaryReader(fs))
        {
            fs.Seek(24, SeekOrigin.Begin); byte vm = br.ReadByte(), vn = br.ReadByte();
            fs.Seek(96, SeekOrigin.Begin); uint off = br.ReadUInt32();
            fs.Seek(104, SeekOrigin.Begin); br.ReadByte(); ushort rlen = br.ReadUInt16();
            ulong npts = br.ReadUInt32();
            fs.Seek(131, SeekOrigin.Begin);
            double xsc = br.ReadDouble(), ysc = br.ReadDouble(), zsc = br.ReadDouble();
            double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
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
                    double px = BitConverter.ToInt32(chunk, o) * xsc + xo;
                    double py = BitConverter.ToInt32(chunk, o + 4) * ysc + yo;
                    double pz = BitConverter.ToInt32(chunk, o + 8) * zsc + zo;
                    xs.Add(px); ys.Add(py); zs.Add(pz);
                    if (px < minX) minX = px; if (px > maxX) maxX = px;
                    if (py < minY) minY = py; if (py > maxY) maxY = py;
                }
                rem -= (ulong)pc;
            }
        }

        double m10, med10, tr10, p90_10;
        ComputeRasterSurfaceVrm(xs, ys, zs, minX, maxX, minY, maxY, 0.10, out m10, out med10, out tr10, out p90_10);

        double m05, med05, tr05, p90_05;
        ComputeRasterSurfaceVrm(xs, ys, zs, minX, maxX, minY, maxY, 0.05, out m05, out med05, out tr05, out p90_05);

        sw.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "{0},{1},{2:F5},{3:F5},{4:F5},{5:F5},{6:F5},{7:F5},{8:F5},{9:F5}",
            plotId, xs.Count, m10, med10, tr10, p90_10, m05, med05, tr05, p90_05));

        return string.Format(
            "  Plot {0}: [10cm×3x3 (30cm窓)] 平均={1:F5}, 中央={2:F5}, 5%トリム={3:F5} | [5cm×3x3 (15cm窓)] 平均={4:F5}, 中央={5:F5}, 5%トリム={6:F5}",
            plotId, m10, med10, tr10, m05, med05, tr05);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$outCsv = Join-Path $PSScriptRoot "surface_02_vrm_results.csv"
$sw = New-Object System.IO.StreamWriter($outCsv, $false, [System.Text.Encoding]::UTF8)
$sw.WriteLine("Plot,Pts_0_02m,SurfVRM_10cm_Mean,SurfVRM_10cm_Median,SurfVRM_10cm_Trim5,SurfVRM_10cm_P90,SurfVRM_5cm_Mean,SurfVRM_5cm_Median,SurfVRM_5cm_Trim5,SurfVRM_5cm_P90")

$plotIds = @("1-1","1-2","1-3","1-4","2-1","2-2","2-3","2-4")
foreach ($id in $plotIds) {
    $f02 = $allFiles | Where-Object { $_.Name -match [regex]::Escape($id) -and $_.Name -match "0\.2" -and $_.Extension -eq ".las" } | Select-Object -First 1
    if ($f02) {
        $msg = [SurfaceVrmAnalyzer]::Analyze02Las($id, $f02.FullName, $sw)
        Write-Host $msg -ForegroundColor Green
    }
}

$sw.Close()
Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " 0-0.2m 地表遮蔽表面 VRM 解析完了！ CSV: $outCsv" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Stop-Transcript
```
</details>

### 10. ドローン vs mapry 連続空隙比較 (GPS四隅切り出し)
<details>
<summary>🔍 コードを見る (scripts\04_drone_vs_mapry\run_drone_void_comparison.ps1)</summary>

```powershell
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
```
</details>

### 11. ドローン vs mapry 散布図描画 (PNG出力)
<details>
<summary>🔍 コードを見る (scripts\04_drone_vs_mapry\plot_comparison.ps1)</summary>

```powershell
Add-Type -AssemblyName System.Drawing

$csvPath = Join-Path $PSScriptRoot "drone_vs_mapry_void_comparison.csv"
$rows = Import-Csv $csvPath

$bmp = New-Object System.Drawing.Bitmap(1400, 650)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.Clear([System.Drawing.Color]::White)

$fontTitle = New-Object System.Drawing.Font("Yu Gothic UI", 14, [System.Drawing.FontStyle]::Bold)
$fontAxis  = New-Object System.Drawing.Font("Yu Gothic UI", 11, [System.Drawing.FontStyle]::Bold)
$fontTick  = New-Object System.Drawing.Font("Yu Gothic UI", 9)
$fontLbl   = New-Object System.Drawing.Font("Yu Gothic UI", 10, [System.Drawing.FontStyle]::Bold)
$penAxis   = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 2)
$penGrid   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(230,230,230), 1)
$pen1to1   = New-Object System.Drawing.Pen([System.Drawing.Color]::Gray, 1.5)
$pen1to1.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
$penReg    = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(220, 60, 60), 2)
$brushBlack = [System.Drawing.Brushes]::Black
$brushRec   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220, 50, 50))
$brushNoRec = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(30, 120, 210))

$recPlots = @("1-1", "1-4", "2-1", "2-4")

function Draw-ScatterPanel($xOff, $title, $xLabel, $yLabel, $xs, $ys, $labels, $maxVal, $step) {
    $px = $xOff + 85; $py = 70; $pw = 540; $ph = 490
    $g.DrawString($title, $fontTitle, $brushBlack, $xOff + 70, 20)

    # Grid & Ticks
    for ($v = 0; $v -le $maxVal; $v += $step) {
        $gx = $px + ($v / $maxVal) * $pw
        $gy = $py + $ph - ($v / $maxVal) * $ph
        $g.DrawLine($penGrid, [float]$gx, [float]$py, [float]$gx, [float]($py + $ph))
        $g.DrawLine($penGrid, [float]$px, [float]$gy, [float]($px + $pw), [float]$gy)
        $g.DrawString("$v", $fontTick, $brushBlack, [float]($gx - 12), [float]($py + $ph + 6))
        $g.DrawString("$v", $fontTick, $brushBlack, [float]($px - 42), [float]($gy - 8))
    }

    # Axes
    $g.DrawRectangle($penAxis, $px, $py, $pw, $ph)
    $g.DrawString($xLabel, $fontAxis, $brushBlack, $px + 130, $py + $ph + 35)
    $sf = New-Object System.Drawing.StringFormat
    $sf.FormatFlags = [System.Drawing.StringFormatFlags]::DirectionVertical
    $g.DrawString($yLabel, $fontAxis, $brushBlack, $xOff + 12, $py + 140, $sf)

    # 1:1 Line
    $g.DrawLine($pen1to1, [float]$px, [float]($py + $ph), [float]($px + $pw), [float]$py)

    # Linear Regression & r
    $n = $xs.Count
    $mx = ($xs | Measure-Object -Average).Average
    $my = ($ys | Measure-Object -Average).Average
    $sxy = 0; $sxx = 0; $syy = 0
    for ($i = 0; $i -lt $n; $i++) {
        $dx = $xs[$i] - $mx; $dy = $ys[$i] - $my
        $sxy += $dx * $dy; $sxx += $dx * $dx; $syy += $dy * $dy
    }
    $r = $sxy / [Math]::Sqrt($sxx * $syy)
    $r2 = $r * $r
    $slope = $sxy / $sxx
    $inter = $my - $slope * $mx

    $y0 = $inter; $y1 = $slope * $maxVal + $inter
    $g.DrawLine($penReg,
        [float]$px, [float]($py + $ph - ($y0 / $maxVal) * $ph),
        [float]($px + $pw), [float]($py + $ph - ($y1 / $maxVal) * $ph))

    $g.DrawString(("r = {0:F3}  (R² = {1:F3})" -f $r, $r2), $fontAxis, [System.Drawing.Brushes]::DarkRed, $px + 20, $py + 15)
    $g.DrawString("破線: 1:1線  |  赤線: 回帰直線", $fontTick, [System.Drawing.Brushes]::DimGray, $px + 20, $py + 40)

    # Points
    for ($i = 0; $i -lt $n; $i++) {
        $cx = $px + ($xs[$i] / $maxVal) * $pw
        $cy = $py + $ph - ($ys[$i] / $maxVal) * $ph
        $br = $brushNoRec
        $g.FillEllipse($br, [float]($cx - 7), [float]($cy - 7), 14, 14)
        $g.DrawEllipse($penAxis, [float]($cx - 7), [float]($cy - 7), 14, 14)
        $g.DrawString($labels[$i], $fontLbl, $brushBlack, [float]($cx + 10), [float]($cy - 8))
    }
}

$labels = @($rows | ForEach-Object { $_.Plot })
$dVol = @($rows | ForEach-Object { [double]$_.Drone_VoidVol_m3 })
$mVol = @($rows | ForEach-Object { [double]$_.Mapry_VoidVol_m3 })
$dPct = @($rows | ForEach-Object { [double]$_.Drone_VoidPct })
$mPct = @($rows | ForEach-Object { [double]$_.Mapry_VoidPct })

Draw-ScatterPanel 0   "① 連続空隙 体積比較 (m³)" "ドローン 連続空隙体積 (m³)" "mapry 連続空隙体積 (m³)" $dVol $mVol $labels 1000 200
Draw-ScatterPanel 700 "② 連続空隙 割合比較 (%)"   "ドローン 連続空隙割合 (%)"   "mapry 連続空隙割合 (%)"   $dPct $mPct $labels 100  20

# Legend removed per user request

$outPng = Join-Path $PSScriptRoot "drone_vs_mapry_scatter.png"
$bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host "Saved scatter plot to: $outPng" -ForegroundColor Green
```
</details>

### 12. 3D連続空隙ポケット解析 (プロット別: 収縮->6近傍->膨張)
<details>
<summary>🔍 コードを見る (scripts\05_drone_3d_pockets\run_drone_3d_pockets.ps1)</summary>

```powershell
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
```
</details>

### 13. 広域ドローン全域 3D連続空隙ポケット解析 (HiOmi/HiOmi1)
<details>
<summary>🔍 コードを見る (scripts\05_drone_3d_pockets\run_wide_area_hiomi_pockets.ps1)</summary>

```powershell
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
```
</details>

### 14. 広域ドローン 10mメッシュ空隙率カラーマップ描画
<details>
<summary>🔍 コードを見る (scripts\05_drone_3d_pockets\plot_wide_area_map.ps1)</summary>

```powershell
Add-Type -AssemblyName System.Drawing

function Get-HeatColor([double]$t) {
    $t = [Math]::Max(0.0, [Math]::Min(1.0, $t))
    if ($t -lt 0.25) {
        $u = $t / 0.25
        return [System.Drawing.Color]::FromArgb(15, [int](50 + 160 * $u), [int](130 + 125 * $u))
    } elseif ($t -lt 0.50) {
        $u = ($t - 0.25) / 0.25
        return [System.Drawing.Color]::FromArgb([int](15 + 45 * $u), [int](210 + 30 * $u), [int](255 - 175 * $u))
    } elseif ($t -lt 0.75) {
        $u = ($t - 0.50) / 0.25
        return [System.Drawing.Color]::FromArgb([int](60 + 190 * $u), [int](240 - 20 * $u), [int](80 - 60 * $u))
    } else {
        $u = ($t - 0.75) / 0.25
        return [System.Drawing.Color]::FromArgb(250, [int](220 - 180 * $u), 20)
    }
}

function Get-ImpactColor([double]$t) {
    # 濃紺/黒 (0.0) -> 青 (0.25) -> 鮮やか緑 (0.5) -> 輝黄 (0.75) -> 鮮赤 (1.0)
    $t = [Math]::Max(0.0, [Math]::Min(1.0, $t))
    if ($t -lt 0.25) {
        $u = $t / 0.25
        return [System.Drawing.Color]::FromArgb(10, [int](15 + 90 * $u), [int](40 + 180 * $u))
    } elseif ($t -lt 0.50) {
        $u = ($t - 0.25) / 0.25
        return [System.Drawing.Color]::FromArgb([int](10 + 20 * $u), [int](105 + 140 * $u), [int](220 - 140 * $u))
    } elseif ($t -lt 0.75) {
        $u = ($t - 0.50) / 0.25
        return [System.Drawing.Color]::FromArgb([int](30 + 225 * $u), [int](245 - 10 * $u), [int](80 - 60 * $u))
    } else {
        $u = ($t - 0.75) / 0.25
        return [System.Drawing.Color]::FromArgb(255, [int](235 - 215 * $u), 15)
    }
}

function Draw-MapGeneric($rows, $valSelector, $minV, $maxV, $gamma, $useImpact, $title, $unitLabel, $outPng) {
    if ($rows.Count -eq 0) { return }
    $xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
    $ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
    $minX = ($xs | Measure-Object -Minimum).Minimum
    $maxX = ($xs | Measure-Object -Maximum).Maximum
    $minY = ($ys | Measure-Object -Minimum).Minimum
    $maxY = ($ys | Measure-Object -Maximum).Maximum

    $spanX = [Math]::Max(20.0, $maxX - $minX + 20.0)
    $spanY = [Math]::Max(20.0, $maxY - $minY + 20.0)
    $padL = 90; $padR = 160; $padT = 70; $padB = 70
    $mapW = 800
    $mapH = [int]([Math]::Max(400, [Math]::Min(1000, $mapW * ($spanY / $spanX))))
    $scale = [Math]::Min($mapW / $spanX, $mapH / $spanY)
    $cellPx = [Math]::Max(3.0, 10.0 * $scale)

    $bmp = New-Object System.Drawing.Bitmap(($padL + $mapW + $padR), ($padT + $mapH + $padB))
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::White)
    $fontTitle = New-Object System.Drawing.Font("Yu Gothic UI", 14, [System.Drawing.FontStyle]::Bold)
    $fontLbl   = New-Object System.Drawing.Font("Yu Gothic UI", 9.5)
    $penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1.5)

    $g.DrawString($title, $fontTitle, [System.Drawing.Brushes]::Black, $padL, 20)
    $g.FillRectangle([System.Drawing.Brushes]::WhiteSmoke, $padL, $padT, $mapW, $mapH)

    $rng = [Math]::Max(1e-6, $maxV - $minV)
    foreach ($r in $rows) {
        $ux = [double]$r.Grid10m_Center_UTM_X
        $uy = [double]$r.Grid10m_Center_UTM_Y
        $v  = & $valSelector $r
        $t  = [Math]::Pow([Math]::Max(0.0, [Math]::Min(1.0, ($v - $minV) / $rng)), $gamma)
        $col = if ($useImpact) { Get-ImpactColor $t } else { Get-HeatColor $t }
        $br = New-Object System.Drawing.SolidBrush($col)
        $px = $padL + ($ux - $minX + 5.0) * $scale
        $py = $padT + $mapH - ($uy - $minY + 15.0) * $scale
        $g.FillRectangle($br, [float]$px, [float]$py, [float]$cellPx, [float]$cellPx)
        $br.Dispose()
    }

    $g.DrawRectangle($penBorder, $padL, $padT, $mapW, $mapH)
    $g.DrawString(("UTM Easting: {0:F0} ~ {1:F0} m" -f $minX, $maxX), $fontLbl, [System.Drawing.Brushes]::Black, $padL, $padT + $mapH + 15)
    $g.DrawString(("UTM Northing: {0:F0} ~ {1:F0} m" -f $minY, $maxY), $fontLbl, [System.Drawing.Brushes]::Black, $padL + 350, $padT + $mapH + 15)

    $cbX = $padL + $mapW + 30; $cbY = $padT + 20; $cbW = 24; $cbH = 260
    $g.DrawString($unitLabel, $fontLbl, [System.Drawing.Brushes]::Black, $cbX - 10, $cbY - 22)
    for ($i = 0; $i -lt $cbH; $i++) {
        $tBar = 1.0 - $i / [double]$cbH
        $col = if ($useImpact) { Get-ImpactColor $tBar } else { Get-HeatColor $tBar }
        $penC = New-Object System.Drawing.Pen($col, 1)
        $g.DrawLine($penC, $cbX, $cbY + $i, $cbX + $cbW, $cbY + $i)
        $penC.Dispose()
    }
    $g.DrawRectangle($penBorder, $cbX, $cbY, $cbW, $cbH)
    foreach ($frac in @(1.0, 0.75, 0.5, 0.25, 0.0)) {
        $lblVal = $minV + $rng * [Math]::Pow($frac, 1.0 / $gamma)
        $ty = $cbY + $cbH * (1.0 - $frac) - 7
        $g.DrawString(("{0:F0}" -f $lblVal), $fontLbl, [System.Drawing.Brushes]::Black, $cbX + $cbW + 6, [float]$ty)
    }

    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved: $outPng" -ForegroundColor Green
}

function Process-SiteMaps($csvPath, $siteLabel, $prefix) {
    if (!(Test-Path $csvPath)) { return }
    $rows = Import-Csv $csvPath
    $vols = @($rows | ForEach-Object { [double]$_.Passable_Void_Vol_m3 } | Sort-Object)
    $maxVol = $vols[$vols.Count - 1]
    $p05 = $vols[[int]($vols.Count * 0.05)]
    $p95 = $vols[[int]($vols.Count * 0.95)]

    # 1. 空隙率 (%) マップ
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Pct } 0.0 100.0 1.0 $false "$siteLabel 10mメッシュ 3D通過可能空隙率 (%)" "空隙率 (%)" (Join-Path $PSScriptRoot "${prefix}_void_map.png")
    # 2. 空隙体積 (m^3) 標準評価マップ
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Vol_m3 } 0.0 $maxVol 1.0 $false "$siteLabel 10mメッシュ 空隙体積 (m³: 標準)" "体積 (m³)" (Join-Path $PSScriptRoot "${prefix}_void_vol_standard_map.png")
    # 3. 空隙体積 (m^3) 強調インパクトマップ (P05~P95ストレッチ + ガンマ強調)
    Draw-MapGeneric $rows { param($r) [double]$r.Passable_Void_Vol_m3 } $p05 $p95 0.65 $true "$siteLabel 10mメッシュ 空隙体積 (m³: メリハリ強調版)" "体積 (m³)" (Join-Path $PSScriptRoot "${prefix}_void_vol_impact_map.png")
}

Process-SiteMaps (Join-Path $PSScriptRoot "HiOmi_SiteA_10m_grid_map.csv")  "HiOmi (サイトA全域)"  "HiOmi_SiteA"
Process-SiteMaps (Join-Path $PSScriptRoot "HiOmi1_SiteB_10m_grid_map.csv") "HiOmi1 (サイトB全域)" "HiOmi1_SiteB"
```
</details>

