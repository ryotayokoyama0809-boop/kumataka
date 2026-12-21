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
