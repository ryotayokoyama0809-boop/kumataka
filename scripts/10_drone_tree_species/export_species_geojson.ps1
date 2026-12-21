$ErrorActionPreference = "Continue"
$OutputEncoding = [System.Text.Encoding]::UTF8

$csharp = @"
using System;
using System.IO;
using System.Text;
using System.Globalization;

public class UtmGeoJson
{
    public static void Utm53NToLatLon(double utmE, double utmN, out double latDeg, out double lonDeg)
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
        latDeg = lat * 180.0 / Math.PI;
        lonDeg = lon * 180.0 / Math.PI;
    }

    public static void ConvertCsvToGeoJson(string csvPath, string geoJsonPath)
    {
        if (!File.Exists(csvPath)) return;
        var sb = new StringBuilder();
        sb.AppendLine("{\"type\":\"FeatureCollection\",\"features\":[");
        bool first = true;
        using (var sr = new StreamReader(csvPath))
        {
            sr.ReadLine();
            string line;
            while ((line = sr.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                var sp = line.Split(',');
                if (sp.Length < 11) continue;
                double cx = double.Parse(sp[0], CultureInfo.InvariantCulture);
                double cy = double.Parse(sp[1], CultureInfo.InvariantCulture);
                string cls = sp[10].Trim();
                string col = (cls == "Conifer") ? "#14692d" : (cls == "Broadleaf") ? "#f5a523" : "#91cd5f";
                double lat1, lon1, lat2, lon2, lat3, lon3, lat4, lon4;
                Utm53NToLatLon(cx - 5, cy - 5, out lat1, out lon1);
                Utm53NToLatLon(cx + 5, cy - 5, out lat2, out lon2);
                Utm53NToLatLon(cx + 5, cy + 5, out lat3, out lon3);
                Utm53NToLatLon(cx - 5, cy + 5, out lat4, out lon4);
                if (!first) sb.AppendLine(",");
                first = false;
                sb.AppendFormat(CultureInfo.InvariantCulture,
                    "{{\"type\":\"Feature\",\"properties\":{{\"species\":\"{0}\",\"_fillColor\":\"{1}\",\"_fillOpacity\":0.45,\"_strokeOpacity\":0}},\"geometry\":{{\"type\":\"Polygon\",\"coordinates\":[[[{2:F6},{3:F6}],[{4:F6},{5:F6}],[{6:F6},{7:F6}],[{8:F6},{9:F6}],[{2:F6},{3:F6}]]]}}}}",
                    cls, col, lon1, lat1, lon2, lat2, lon3, lat3, lon4, lat4);
            }
        }
        sb.AppendLine("]}");
        File.WriteAllText(geoJsonPath, sb.ToString(), new UTF8Encoding(false));
    }
}
"@

Add-Type -TypeDefinition $csharp -Language CSharp
foreach ($s in @("HiOmi_SiteA", "HiOmi1_SiteB")) {
    $csv = Join-Path $PSScriptRoot "${s}_species_10m.csv"
    $geo = Join-Path $PSScriptRoot "${s}_species.geojson"
    [UtmGeoJson]::ConvertCsvToGeoJson($csv, $geo)
    Write-Host "Created GeoJSON: $geo" -ForegroundColor Green
}
