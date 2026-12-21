$ErrorActionPreference = "Continue"
$rootDir = "D:\shigatyousa\antigravity"
$logFile = Join-Path $PSScriptRoot "reflector_check.txt"
Start-Transcript -Path $logFile -Force | Out-Null

$csharp = @"
using System;
using System.IO;
using System.Collections.Generic;

public class ReflectorChecker
{
    public static string CheckLas(string path)
    {
        if (!File.Exists(path)) return "Missing: " + path;
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536))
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

            ulong step = Math.Max(1UL, numPts / 1500000UL);
            byte[] buf = new byte[recLen];
            ushort minInt = ushort.MaxValue, maxInt = 0;
            var ints = new List<ushort>();
            double minX = double.MaxValue, maxX = double.MinValue, minY = double.MaxValue, maxY = double.MinValue;

            for (ulong i = 0; i < numPts; i += step)
            {
                fs.Seek((long)offset + (long)(i * recLen), SeekOrigin.Begin);
                if (fs.Read(buf, 0, recLen) < 14) break;
                double px = BitConverter.ToInt32(buf, 0) * xs + xo;
                double py = BitConverter.ToInt32(buf, 4) * ys + yo;
                ushort inten = BitConverter.ToUInt16(buf, 12);
                if (inten < minInt) minInt = inten;
                if (inten > maxInt) maxInt = inten;
                ints.Add(inten);
                if (px < minX) minX = px; if (px > maxX) maxX = px;
                if (py < minY) minY = py; if (py > maxY) maxY = py;
            }
            ints.Sort();
            int n = ints.Count;
            ushort p50 = n > 0 ? ints[n / 2] : (ushort)0;
            ushort p99 = n > 0 ? ints[(int)(n * 0.99)] : (ushort)0;
            ushort p999 = n > 0 ? ints[(int)(n * 0.999)] : (ushort)0;
            return string.Format("{0}: fmt={1}, recLen={2}, pts={3}, X=[{4:F2},{5:F2}], Y=[{6:F2},{7:F2}], Intensity min={8}, p50={9}, p99={10}, p99.9={11}, max={12}",
                Path.GetFileName(path), fmt, recLen, numPts, minX, maxX, minY, maxY, minInt, p50, p99, p999, maxInt);
        }
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp

$files = @("1-1sumicutfinal.las","1-2sumicutfinal.las","1-3sumicutfinal.las","1-4sumicutfinal.las","2-1-2sumicutfinal.las","2-2sumicutfinal.las","2-3sumicutfinal.las","2-4sumicutfinal.las")
foreach ($f in $files) {
    $msg = [ReflectorChecker]::CheckLas((Join-Path $rootDir $f))
    Write-Host $msg
}
Stop-Transcript | Out-Null
Write-Host "Done! Saved to $logFile"
