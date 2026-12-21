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
