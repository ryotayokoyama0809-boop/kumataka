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
