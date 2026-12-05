$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8
$rootDir = Split-Path -Parent $PSScriptRoot
$outTxt  = Join-Path $PSScriptRoot "survey_and_gps_dump.txt"

$csharpCode = @"
using System;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Text;
using System.Xml;

public class SurveyAndGpsDumper
{
    public static void ReadXlsx(string xlsxPath, StringBuilder sb)
    {
        if (!File.Exists(xlsxPath)) { sb.AppendLine("Not found: " + xlsxPath); return; }
        sb.AppendLine("=== XLSX: " + Path.GetFileName(xlsxPath) + " ===");
        using (ZipArchive zip = ZipFile.OpenRead(xlsxPath))
        {
            var sharedStrings = new List<string>();
            var ssEntry = zip.GetEntry("xl/sharedStrings.xml");
            if (ssEntry != null)
            {
                using (var s = ssEntry.Open())
                {
                    var doc = new XmlDocument();
                    doc.Load(s);
                    var sis = doc.GetElementsByTagName("si");
                    foreach (XmlNode si in sis)
                    {
                        var ts = si.SelectNodes(".//*[local-name()='t']");
                        var tsb = new StringBuilder();
                        foreach (XmlNode t in ts) tsb.Append(t.InnerText);
                        sharedStrings.Add(tsb.ToString());
                    }
                }
            }

            foreach (var entry in zip.Entries)
            {
                if (entry.FullName.StartsWith("xl/worksheets/sheet") && entry.FullName.EndsWith(".xml"))
                {
                    sb.AppendLine("--- " + entry.FullName + " ---");
                    using (var s = entry.Open())
                    {
                        var doc = new XmlDocument();
                        doc.Load(s);
                        var rows = doc.GetElementsByTagName("row");
                        foreach (XmlNode row in rows)
                        {
                            var rowVals = new Dictionary<int, string>();
                            int maxCol = 0;
                            foreach (XmlNode c in row.ChildNodes)
                            {
                                if (c.LocalName != "c") continue;
                                string rRef = c.Attributes["r"] != null ? c.Attributes["r"].Value : "";
                                int colIdx = ColLettersToIndex(rRef);
                                if (colIdx > maxCol) maxCol = colIdx;
                                string tType = c.Attributes["t"] != null ? c.Attributes["t"].Value : "";
                                string val = "";
                                foreach (XmlNode ch in c.ChildNodes)
                                {
                                    if (ch.LocalName == "v") val = ch.InnerText;
                                    else if (ch.LocalName == "is") val = ch.InnerText;
                                }
                                if (tType == "s" && val != "")
                                {
                                    int idx;
                                    if (int.TryParse(val, out idx) && idx >= 0 && idx < sharedStrings.Count)
                                        val = sharedStrings[idx];
                                }
                                rowVals[colIdx] = val.Replace("\r", " ").Replace("\n", " ");
                            }
                            var lineList = new List<string>();
                            for (int i = 0; i <= maxCol; i++)
                            {
                                lineList.Add(rowVals.ContainsKey(i) ? rowVals[i] : "");
                            }
                            sb.AppendLine(string.Join(",", lineList));
                        }
                    }
                }
            }
        }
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

    public static void ReadShapefile(string shpPath, StringBuilder sb)
    {
        if (!File.Exists(shpPath)) return;
        string dbfPath = Path.ChangeExtension(shpPath, ".dbf");
        string prjPath = Path.ChangeExtension(shpPath, ".prj");
        sb.AppendLine("=== SHAPEFILE: " + Path.GetFileName(shpPath) + " ===");
        if (File.Exists(prjPath)) sb.AppendLine("PRJ: " + File.ReadAllText(prjPath).Trim());

        var points = new List<string>();
        using (var fs = new FileStream(shpPath, FileMode.Open, FileAccess.Read))
        using (var br = new BinaryReader(fs))
        {
            fs.Seek(100, SeekOrigin.Begin);
            while (fs.Position + 8 <= fs.Length)
            {
                // Big endian record header
                byte[] rh = br.ReadBytes(8);
                int contentLenWords = (rh[4] << 24) | (rh[5] << 16) | (rh[6] << 8) | rh[7];
                long nextPos = fs.Position + contentLenWords * 2L;
                if (contentLenWords >= 10)
                {
                    int shapeType = br.ReadInt32();
                    if (shapeType == 1 || shapeType == 11 || shapeType == 21) // Point, PointZ, PointM
                    {
                        double x = br.ReadDouble();
                        double y = br.ReadDouble();
                        double z = (shapeType == 11 && fs.Position + 8 <= nextPos) ? br.ReadDouble() : 0.0;
                        points.Add(string.Format("{0:F8},{1:F8},{2:F3}", x, y, z));
                    }
                    else
                    {
                        points.Add("ShapeType=" + shapeType);
                    }
                }
                fs.Seek(nextPos, SeekOrigin.Begin);
            }
        }

        if (File.Exists(dbfPath))
        {
            Encoding enc = Encoding.UTF8;
            string cpgPath = Path.ChangeExtension(shpPath, ".cpg");
            if (File.Exists(cpgPath))
            {
                string cpg = File.ReadAllText(cpgPath).Trim().ToUpperInvariant();
                if (cpg.Contains("932") || cpg.Contains("SJIS")) enc = Encoding.GetEncoding(932);
            }

            using (var fs = new FileStream(dbfPath, FileMode.Open, FileAccess.Read))
            using (var br = new BinaryReader(fs))
            {
                fs.Seek(4, SeekOrigin.Begin);
                int numRecs = br.ReadInt32();
                short headerLen = br.ReadInt16();
                short recLen = br.ReadInt16();

                var fieldNames = new List<string>();
                var fieldLens = new List<int>();
                fs.Seek(32, SeekOrigin.Begin);
                while (fs.Position < headerLen - 1)
                {
                    byte first = br.ReadByte();
                    if (first == 0x0D) break;
                    byte[] nameBytes = new byte[11];
                    nameBytes[0] = first;
                    br.Read(nameBytes, 1, 10);
                    string fName = Encoding.ASCII.GetString(nameBytes).TrimEnd('\0', ' ');
                    br.ReadByte(); // type
                    br.ReadInt32(); // offset
                    byte fLen = br.ReadByte();
                    br.ReadBytes(15);
                    fieldNames.Add(fName);
                    fieldLens.Add(fLen);
                }

                sb.AppendLine("X,Y,Z," + string.Join(",", fieldNames));
                fs.Seek(headerLen, SeekOrigin.Begin);
                int maxDump = Math.Min(numRecs, 200);
                for (int r = 0; r < maxDump; r++)
                {
                    if (fs.Position + recLen > fs.Length) break;
                    byte delFlag = br.ReadByte();
                    var vals = new List<string>();
                    foreach (int fl in fieldLens)
                    {
                        byte[] fb = br.ReadBytes(fl);
                        vals.Add(enc.GetString(fb).Trim().Replace(",", " "));
                    }
                    if (delFlag == 0x2A) continue;
                    string ptStr = (r < points.Count) ? points[r] : "0,0,0";
                    sb.AppendLine(ptStr + "," + string.Join(",", vals));
                }
                if (numRecs > maxDump) sb.AppendLine(string.Format("... (Total {0} records)", numRecs));
            }
        }
    }
}
"@

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -TypeDefinition $csharpCode -Language CSharp -ReferencedAssemblies System.IO.Compression, System.IO.Compression.FileSystem, System.Xml

$sb = New-Object System.Text.StringBuilder

[SurveyAndGpsDumper]::ReadXlsx((Join-Path $rootDir "jyumokusurvey.xlsx"), $sb)
[void]$sb.AppendLine("")
[SurveyAndGpsDumper]::ReadXlsx((Join-Path $rootDir "gps\4sumigps.xlsx"), $sb)
[void]$sb.AppendLine("")
[SurveyAndGpsDumper]::ReadShapefile((Join-Path $rootDir "gps\kimigahata_gps.shp"), $sb)
[void]$sb.AppendLine("")
[SurveyAndGpsDumper]::ReadShapefile((Join-Path $rootDir "gps\minamiushirodani\minamiushirodani_gps.shp"), $sb)
[void]$sb.AppendLine("")
[SurveyAndGpsDumper]::ReadShapefile((Join-Path $rootDir "gps\minamiushirodani\minamiushirodani2_gps.shp"), $sb)

[System.IO.File]::WriteAllText($outTxt, $sb.ToString(), [System.Text.Encoding]::UTF8)
Write-Host "ダンプ完了: $outTxt" -ForegroundColor Green
