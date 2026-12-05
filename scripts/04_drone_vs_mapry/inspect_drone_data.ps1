$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "drone_inspect_log.txt"
Start-Transcript -Path $logFile -Force

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " ドローンデータ (HiOmi / HiOmi1) & GPS四隅 確認スクリプト" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$droneFiles = @()
foreach ($sub in @("HiOmi", "HiOmi1")) {
    $p = Join-Path $rootDir $sub
    if (Test-Path $p) {
        $droneFiles += Get-ChildItem -Path $p -Recurse -File | Where-Object { $_.Extension -in ".las",".laz" }
    }
}
Write-Host "`n[1] Found HiOmi / HiOmi1 LAS files ($($droneFiles.Count)):" -ForegroundColor Yellow
foreach ($f in $droneFiles) {
    Write-Host ("  - {0} ({1:N1} MB)" -f $f.FullName, ($f.Length / 1MB))
}

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;
using System.Text;

public class DroneInspector
{
    public static string InspectLasHeader(string path)
    {
        if (!File.Exists(path)) return "Missing: " + path;
        string ext = Path.GetExtension(path).ToLowerInvariant();
        if (ext != ".las" && ext != ".laz") return Path.GetFileName(path) + " (not LAS/LAZ)";
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
        using (var br = new BinaryReader(fs))
        {
            byte[] sig = br.ReadBytes(4);
            string magic = Encoding.ASCII.GetString(sig);
            fs.Seek(24, SeekOrigin.Begin);
            byte vm = br.ReadByte(), vn = br.ReadByte();
            fs.Seek(96, SeekOrigin.Begin);
            uint offset = br.ReadUInt32();
            fs.Seek(104, SeekOrigin.Begin);
            byte fmt = br.ReadByte();
            ushort recLen = br.ReadUInt16();
            ulong numPts = br.ReadUInt32();
            fs.Seek(131, SeekOrigin.Begin);
            double xs = br.ReadDouble(), ys = br.ReadDouble(), zs = br.ReadDouble();
            double xo = br.ReadDouble(), yo = br.ReadDouble(), zo = br.ReadDouble();
            double maxX = br.ReadDouble(), minX = br.ReadDouble();
            double maxY = br.ReadDouble(), minY = br.ReadDouble();
            double maxZ = br.ReadDouble(), minZ = br.ReadDouble();
            if (vm == 1 && vn >= 4 && numPts == 0) { fs.Seek(247, SeekOrigin.Begin); numPts = br.ReadUInt64(); }
            return string.Format("{0}: magic={1} v{2}.{3}, fmt={4}, pts={5:N0}, X=[{6:F2}, {7:F2}], Y=[{8:F2}, {9:F2}], Z=[{10:F2}, {11:F2}]",
                Path.GetFileName(path), magic, vm, vn, fmt, numPts, minX, maxX, minY, maxY, minZ, maxZ);
        }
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

    public static List<string> ReadShpCorners(string shpPath)
    {
        var res = new List<string>();
        string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
        if (!File.Exists(shpPath) || !File.Exists(dbfPath)) return res;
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
                if (fn.Equals("name", StringComparison.OrdinalIgnoreCase) || fn.Equals("Name", StringComparison.OrdinalIgnoreCase))
                { nameOff = fOff; nameLen = flen; }
                fOff += flen;
            }
            fs.Seek(hdrLen, SeekOrigin.Begin);
            for (int i = 0; i < Math.Min(nRec, pts.Count); i++)
            {
                byte[] rec = br.ReadBytes(recLen);
                string nm = (nameOff >= 0) ? Encoding.UTF8.GetString(rec, nameOff, nameLen).Trim() : ("rec" + i);
                double ex, ny;
                LatLonToJprZone6(pts[i][0], pts[i][1], out ex, out ny);
                res.Add(string.Format("  {0}: {1} -> Lat={2:F6}, Lon={3:F6} | JPR6 X={4:F2}, Y={5:F2}",
                    Path.GetFileName(shpPath), nm, pts[i][0], pts[i][1], ex, ny));
            }
        }
        return res;
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

Write-Host "`n[2] LAS/LAZ Headers:" -ForegroundColor Yellow
foreach ($f in $droneFiles | Where-Object { $_.Extension -in ".las",".laz" }) {
    Write-Host ("  " + [DroneInspector]::InspectLasHeader($f.FullName))
}

Write-Host "`n[3] GPS Shapefile Points:" -ForegroundColor Yellow
$shps = @(
    (Join-Path $rootDir "gps\kimigahata_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani_gps.shp"),
    (Join-Path $rootDir "gps\minamiushirodani\minamiushirodani2_gps.shp")
)
foreach ($s in $shps) {
    foreach ($line in [DroneInspector]::ReadShpCorners($s)) {
        Write-Host $line
    }
}

Stop-Transcript
Write-Host "`nSaved to $logFile" -ForegroundColor Green
