$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$logFile = Join-Path $PSScriptRoot "export_volume_las_log.txt"
Start-Transcript -Path $logFile -Force

$VOXEL_SIZE = 0.5
$WIN_XY     = 4
$WIN_Z      = 2
$MIN_HAG    = 0.2

$siteADir = Join-Path $rootDir "HiOmi\lidars\terra_las_1_4"
$cutFile = @((Join-Path $siteADir "cloud0_cut.las"), (Join-Path $rootDir "cloud0_cut.las")) | Where-Object { Test-Path $_ } | Select-Object -First 1
$tiles = @(Get-ChildItem -Path $siteADir -Filter "*.las" | Where-Object { $_.Name -ne "cloud0_cut.las" } | Select-Object -ExpandProperty FullName)
if ($cutFile) {
    Write-Host "[OK] cloud0_cut.las を採用: $cutFile" -ForegroundColor Green
    $tiles = @($tiles | Where-Object { [System.IO.Path]::GetFileName($_) -ne "cloud0.las" })
    $tiles += $cutFile
}

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;
using System.Globalization;

public class SiteAVolumeLasExporter
{
    public struct LasPt {
        public double X, Y, Z; public ushort Intensity; public byte R, G, B;
        public LasPt(double x, double y, double z, ushort inten, byte r, byte g, byte b) {
            X = x; Y = y; Z = z; Intensity = inten; R = r; G = g; B = b;
        }
    }

    public static void WriteLas12Color(string path, List<LasPt> pts, ushort siteId)
    {
        if (pts == null || pts.Count == 0) { Console.WriteLine("  [Skip empty] " + Path.GetFileName(path)); return; }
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
            bw.Write(siteId); bw.Write((ushort)0); bw.Write(new byte[16]);
            bw.Write((byte)1); bw.Write((byte)2);
            byte[] sysId = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("ANTIGRAVITY_VOL_LAS"), sysId, 19); bw.Write(sysId);
            byte[] genSw = new byte[32]; Array.Copy(Encoding.ASCII.GetBytes("KUMATAKA_SITEA"), genSw, 14); bw.Write(genSw);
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
        Console.WriteLine(string.Format("  [Saved] {0} ({1:N0} pts)", Path.GetFileName(path), pts.Count));
    }

    public static void Run(string[] lasFiles, double vsize, int winXY, int winZ, double minHag, string outDir)
    {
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

        float[,] rawMinZ = new float[nx, ny], rawMaxZ = new float[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++) { rawMinZ[x, y] = float.MaxValue; rawMaxZ[x, y] = float.MinValue; }

        int tileIdx = 0;
        foreach (var path in lasFiles)
        {
            tileIdx++;
            Console.WriteLine(string.Format("  Pass 1: Tile {0}/{1}", tileIdx, lasFiles.Length));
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
                    int pc = rd / rlen; if (pc == 0) break;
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
        float[,] dtm = new float[nx, ny], chm = new float[nx, ny], smoothDtm = new float[nx, ny];
        bool[,] validArea = new bool[nx, ny], inRoiXY = new bool[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (rawMinZ[x, y] < float.MaxValue) { hasPt[x, y] = true; dtm[x, y] = rawMinZ[x, y]; chm[x, y] = rawMaxZ[x, y]; }
            else { dtm[x, y] = float.MaxValue; chm[x, y] = float.MinValue; }
        }
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            float minLocal = float.MaxValue, sumChm = 0; int cntNb = 0;
            for (int dx = -3; dx <= 3; dx++) for (int dy = -3; dy <= 3; dy++)
            {
                int nx1 = x + dx, ny1 = y + dy;
                if (nx1 >= 0 && nx1 < nx && ny1 >= 0 && ny1 < ny && hasPt[nx1, ny1])
                {
                    if (dtm[nx1, ny1] < minLocal) minLocal = dtm[nx1, ny1];
                    sumChm += chm[nx1, ny1]; cntNb++;
                }
            }
            smoothDtm[x, y] = minLocal;
            if (!hasPt[x, y] && cntNb >= 25) chm[x, y] = sumChm / cntNb;
            if (cntNb >= 20) validArea[x, y] = true;
        }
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
        ulong[,] solidLo = new ulong[nx, ny], solidHi = new ulong[nx, ny];
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (!inRoiXY[x, y] || smoothDtm[x, y] == float.MaxValue || chm[x, y] <= smoothDtm[x, y] + minHag) continue;
            int zb = (int)Math.Floor((smoothDtm[x, y] + minHag - gMinZ) / vsize);
            int ze = (int)Math.Floor((chm[x, y] - gMinZ) / vsize);
            int len = Math.Min(128, Math.Max(0, ze - zb + 1));
            zBase[x, y] = zb; zLen[x, y] = (byte)len;
        }

        tileIdx = 0;
        foreach (var path in lasFiles)
        {
            tileIdx++;
            Console.WriteLine(string.Format("  Pass 2: Tile {0}/{1}", tileIdx, lasFiles.Length));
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
                    int pc = rd / rlen; if (pc == 0) break;
                    for (int i = 0; i < pc; i++)
                    {
                        int o = i * rlen;
                        double px = BitConverter.ToInt32(chunk, o) * xs + xo;
                        double py = BitConverter.ToInt32(chunk, o + 4) * ys + yo;
                        int ix = (int)Math.Floor((px - gMinX) / vsize);
                        int iy = (int)Math.Floor((py - gMinY) / vsize);
                        if (ix < 0 || ix >= nx || iy < 0 || iy >= ny) continue;
                        int len = zLen[ix, iy]; if (len == 0) continue;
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
            int len = zLen[x, y]; if (len == 0) return false;
            int b = iz - zBase[x, y]; if (b < 0 || b >= len) return false;
            if (b < 64) return (solidLo[x, y] & (1UL << b)) == 0;
            return (solidHi[x, y] & (1UL << (b - 64))) == 0;
        };

        Console.WriteLine("  Step 2: Erosion 4x4x2...");
        ulong[,] coreLo = new ulong[nx, ny], coreHi = new ulong[nx, ny];
        for (int x = 0; x <= nx - winXY; x++) for (int y = 0; y <= ny - winXY; y++)
        {
            int len0 = zLen[x, y]; if (len0 == 0) continue;
            int zb0 = zBase[x, y];
            for (int b = 0; b <= len0 - winZ; b++)
            {
                int iz0 = zb0 + b; bool ok = true;
                for (int dx = 0; dx < winXY && ok; dx++)
                for (int dy = 0; dy < winXY && ok; dy++)
                for (int dz = 0; dz < winZ && ok; dz++)
                    if (!isAirWorld(x + dx, y + dy, iz0 + dz)) ok = false;
                if (ok) { if (b < 64) coreLo[x, y] |= (1UL << b); else coreHi[x, y] |= (1UL << (b - 64)); }
            }
        }

        Console.WriteLine("  Step 3: 6-connected Labeling & Dilation (上限なし)...");
        var nbrs = new[] { new[]{1,0,0}, new[]{-1,0,0}, new[]{0,1,0}, new[]{0,-1,0}, new[]{0,0,1}, new[]{0,0,-1} };
        ulong[,] visLo = new ulong[nx, ny], visHi = new ulong[nx, ny];
        ulong[,] dilUnionLo = new ulong[nx, ny], dilUnionHi = new ulong[nx, ny];
        Func<int, int, int, bool> isUnvisitedCore = (x, y, iz) => {
            if (x < 0 || x >= nx || y < 0 || y >= ny) return false;
            int len = zLen[x, y]; if (len == 0) return false;
            int b = iz - zBase[x, y]; if (b < 0 || b >= len) return false;
            if (b < 64) return ((coreLo[x, y] & (1UL << b)) != 0) && ((visLo[x, y] & (1UL << b)) == 0);
            return ((coreHi[x, y] & (1UL << (b - 64))) != 0) && ((visHi[x, y] & (1UL << (b - 64))) == 0);
        };
        Action<int, int, int> markVis = (x, y, iz) => {
            int b = iz - zBase[x, y];
            if (b < 64) visLo[x, y] |= (1UL << b); else visHi[x, y] |= (1UL << (b - 64));
        };

        var q = new Queue<int[]>();
        for (int x = 0; x < nx; x++) for (int y = 0; y < ny; y++)
        {
            if (coreLo[x, y] == 0 && coreHi[x, y] == 0) continue;
            int len = zLen[x, y], zb = zBase[x, y];
            for (int b = 0; b < len; b++)
            {
                int iz0 = zb + b; if (!isUnvisitedCore(x, y, iz0)) continue;
                var clus = new List<int[]>(); markVis(x, y, iz0); q.Enqueue(new[] { x, y, iz0 });
                while (q.Count > 0)
                {
                    var c = q.Dequeue(); clus.Add(c);
                    foreach (var d in nbrs)
                    {
                        int nx1 = c[0] + d[0], ny1 = c[1] + d[1], nz1 = c[2] + d[2];
                        if (isUnvisitedCore(nx1, ny1, nz1)) { markVis(nx1, ny1, nz1); q.Enqueue(new[] { nx1, ny1, nz1 }); }
                    }
                }
                bool reach = false;
                foreach (var c in clus)
                {
                    double wz = gMinZ + (c[2] + 0.5) * vsize;
                    if ((wz - smoothDtm[c[0], c[1]]) <= 2.0) { reach = true; break; }
                }
                if (!reach) continue;
                foreach (var c in clus)
                    for (int dx = 0; dx < winXY; dx++) for (int dy = 0; dy < winXY; dy++) for (int dz = 0; dz < winZ; dz++)
                    {
                        int ax = c[0] + dx, ay = c[1] + dy, az = c[2] + dz;
                        if (ax < nx && ay < ny)
                        {
                            int ab = az - zBase[ax, ay];
                            if (ab >= 0 && ab < zLen[ax, ay])
                            {
                                if (ab < 64) dilUnionLo[ax, ay] |= (1UL << ab); else dilUnionHi[ax, ay] |= (1UL << (ab - 64));
                            }
                        }
                    }
            }
        }

        // Step 4: 10mメッシュ体積別のLAS出力 (上限なし) + 通過可能エリア水平投影CSV
        Console.WriteLine("  Step 4: 体積階級別 Dilated LAS 出力中...");
        int step10 = (int)Math.Round(10.0 / vsize);
        var pts2000p   = new List<LasPt>();
        var pts1200    = new List<LasPt>();
        var pts600     = new List<LasPt>();
        var pts0_600   = new List<LasPt>();
        var ptsAll     = new List<LasPt>();

        string areaCsv = Path.Combine(outDir, "HiOmi_SiteA_passable_area_10m.csv");
        using (var aSw = new StreamWriter(areaCsv, false, Encoding.UTF8))
        {
            aSw.WriteLine("Grid10m_Center_UTM_X,Grid10m_Center_UTM_Y,Passable_Void_Vol_m3,Passable_Footprint_Area_m2,Passable_Footprint_Pct");
            for (int gx = 0; gx < nx; gx += step10)
            for (int gy = 0; gy < ny; gy += step10)
            {
                int cntValid = 0, cntFoot = 0, cellPass = 0;
                for (int dx = 0; dx < step10 && gx + dx < nx; dx++)
                for (int dy = 0; dy < step10 && gy + dy < ny; dy++)
                {
                    int x = gx + dx, y = gy + dy;
                    int len = zLen[x, y]; if (len == 0) continue;
                    cntValid++;
                    if (dilUnionLo[x, y] != 0 || dilUnionHi[x, y] != 0) cntFoot++;
                    for (int b = 0; b < len; b++)
                    {
                        bool p = (b < 64) ? ((dilUnionLo[x, y] & (1UL << b)) != 0) : ((dilUnionHi[x, y] & (1UL << (b - 64))) != 0);
                        if (p) cellPass++;
                    }
                }
                if (cntValid < 100) continue;
                double pVol = cellPass * (vsize * vsize * vsize);
                double fArea = cntFoot * (vsize * vsize);
                double fPct  = cntFoot * 100.0 / cntValid;
                aSw.WriteLine(string.Format(CultureInfo.InvariantCulture, "{0:F2},{1:F2},{2:F2},{3:F1},{4:F2}",
                    gMinX + (gx + step10 * 0.5) * vsize, gMinY + (gy + step10 * 0.5) * vsize, pVol, fArea, fPct));

                byte rC, gC, bC;
                if (pVol >= 2000.0)      { rC = 255; gC = 30;  bC = 30;  } // 赤
                else if (pVol >= 1200.0) { rC = 255; gC = 175; bC = 20;  } // オレンジ
                else if (pVol >= 600.0)  { rC = 40;  gC = 220; bC = 90;  } // 緑
                else                     { rC = 40;  gC = 130; bC = 255; } // 青

                for (int dx = 0; dx < step10 && gx + dx < nx; dx++)
                for (int dy = 0; dy < step10 && gy + dy < ny; dy++)
                {
                    int x = gx + dx, y = gy + dy;
                    int len = zLen[x, y]; if (len == 0) continue;
                    int zb = zBase[x, y];
                    double wx = gMinX + (x + 0.5) * vsize, wy = gMinY + (y + 0.5) * vsize;
                    for (int b = 0; b < len; b++)
                    {
                        bool p = (b < 64) ? ((dilUnionLo[x, y] & (1UL << b)) != 0) : ((dilUnionHi[x, y] & (1UL << (b - 64))) != 0);
                        if (!p) continue;
                        double wz = gMinZ + (zb + b + 0.5) * vsize;
                        var pt = new LasPt(wx, wy, wz, (ushort)Math.Min(65535, (int)Math.Round(pVol)), rC, gC, bC);
                        ptsAll.Add(pt);
                        if (pVol >= 2000.0) pts2000p.Add(pt);
                        else if (pVol >= 1200.0) pts1200.Add(pt);
                        else if (pVol >= 600.0) pts600.Add(pt);
                        else pts0_600.Add(pt);
                    }
                }
            }
        }

        string lasDir = Path.Combine(outDir, "las_by_volume");
        if (!Directory.Exists(lasDir)) Directory.CreateDirectory(lasDir);
        WriteLas12Color(Path.Combine(lasDir, "SiteA_Vol_2000plus_Red.las"), pts2000p, 1);
        WriteLas12Color(Path.Combine(lasDir, "SiteA_Vol_1200_2000_Orange.las"), pts1200, 1);
        WriteLas12Color(Path.Combine(lasDir, "SiteA_Vol_600_1200_Green.las"), pts600, 1);
        WriteLas12Color(Path.Combine(lasDir, "SiteA_Vol_0_600_Blue.las"), pts0_600, 1);
        WriteLas12Color(Path.Combine(lasDir, "SiteA_All_Dilated_ByVolume.las"), ptsAll, 1);
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp
[SiteAVolumeLasExporter]::Run($tiles, $VOXEL_SIZE, $WIN_XY, $WIN_Z, $MIN_HAG, $PSScriptRoot)

# 通過可能エリア水平投影カバー率 (%) マップ描画
Add-Type -AssemblyName System.Drawing
$rows = Import-Csv (Join-Path $PSScriptRoot "HiOmi_SiteA_passable_area_10m.csv")
$xs = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_X })
$ys = @($rows | ForEach-Object { [double]$_.Grid10m_Center_UTM_Y })
$minX = ($xs | Measure-Object -Minimum).Minimum; $maxX = ($xs | Measure-Object -Maximum).Maximum
$minY = ($ys | Measure-Object -Minimum).Minimum; $maxY = ($ys | Measure-Object -Maximum).Maximum
$cols = [int][Math]::Round(($maxX - $minX) / 10.0) + 1
$rowsN = [int][Math]::Round(($maxY - $minY) / 10.0) + 1
$cellPx = 10; $padL = 80; $padR = 170; $padT = 70; $padB = 70
$bmp = New-Object System.Drawing.Bitmap(($padL + $cols * $cellPx + $padR), ($padT + $rowsN * $cellPx + $padB))
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::White)
$bgBr = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245,245,245))
$g.FillRectangle($bgBr, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx); $bgBr.Dispose()

foreach ($r in $rows) {
    $cx = [int][Math]::Round(([double]$r.Grid10m_Center_UTM_X - $minX) / 10.0)
    $cy = [int][Math]::Round(($maxY - [double]$r.Grid10m_Center_UTM_Y) / 10.0)
    $t = [Math]::Max(0.0, [Math]::Min(1.0, [double]$r.Passable_Footprint_Pct / 100.0))
    if ($t -lt 0.25) { $u = $t/0.25; $col = [System.Drawing.Color]::FromArgb(15, [int](50+160*$u), [int](130+125*$u)) }
    elseif ($t -lt 0.5) { $u = ($t-0.25)/0.25; $col = [System.Drawing.Color]::FromArgb([int](15+45*$u), [int](210+30*$u), [int](255-175*$u)) }
    elseif ($t -lt 0.75) { $u = ($t-0.5)/0.25; $col = [System.Drawing.Color]::FromArgb([int](60+190*$u), [int](240-20*$u), [int](80-60*$u)) }
    else { $u = ($t-0.75)/0.25; $col = [System.Drawing.Color]::FromArgb(250, [int](220-180*$u), 20) }
    $br = New-Object System.Drawing.SolidBrush($col)
    $g.FillRectangle($br, $padL + $cx * $cellPx, $padT + $cy * $cellPx, $cellPx, $cellPx); $br.Dispose()
}
$pen = New-Object System.Drawing.Pen([System.Drawing.Color]::Black, 1)
$g.DrawRectangle($pen, $padL, $padT, $cols * $cellPx, $rowsN * $cellPx)
$ft = New-Object System.Drawing.Font("Meiryo UI", 13, [System.Drawing.FontStyle]::Bold)
$fl = New-Object System.Drawing.Font("Meiryo UI", 9)
$g.DrawString("HiOmi (サイトA) 通過可能エリア 水平投影カバー率 (%)", $ft, [System.Drawing.Brushes]::Black, $padL, 22)
$g.DrawString(("UTM Easting: {0:F0}~{1:F0}m   Northing: {2:F0}~{3:F0}m" -f $minX, $maxX, $minY, $maxY), $fl, [System.Drawing.Brushes]::Black, $padL, ($padT + $rowsN * $cellPx + 22))
$outPng = Join-Path $PSScriptRoot "HiOmi_SiteA_passable_area_map.png"
$bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
Write-Host "`n完了！通過可能エリアマップ: $outPng" -ForegroundColor Green
Stop-Transcript
