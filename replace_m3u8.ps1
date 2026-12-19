# =====================================================================
# Replace .ts filenames in .m3u8 playlists with URLs from a CSV / TSV
# Works on Windows PowerShell 5.1 and PowerShell 7+
# =====================================================================

# 1. Edit these two paths to match your computer
$CsvPath          = "C:\Users\yohan\Desktop\HLS - Sheet1.csv"            # Your sheet saved as .csv or .tsv
$M3u8Folder       = "C:\Users\yohan\Desktop\BMA\Frontend\Videos\Videos\6b071e90fb3ee76b53108fa2"   # Folder containing your .m3u8 files

# Output options
$OutputFolder     = Join-Path $M3u8Folder "updated"         # Writes new files here (safe default)
$OverwriteInPlace = $false                                  # Set $true to replace originals (saves .bak)

# Column headers from your sheet
$FileNameColumn   = "File Name"
$UrlColumn        = "Direct Download URL"

# ---------------------------------------------------------------------
# Validate input paths
# ---------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $CsvPath)) {
    Write-Error "CSV/TSV file not found: $CsvPath"
    exit 1
}
if (-not (Test-Path -LiteralPath $M3u8Folder)) {
    Write-Error "M3U8 folder not found: $M3u8Folder"
    exit 1
}

# ---------------------------------------------------------------------
# Read CSV / TSV (auto-detects comma vs tab & cleans empty trailing cols)
# ---------------------------------------------------------------------
$rawLines = @(Get-Content -LiteralPath $CsvPath -Encoding UTF8 | Where-Object { $_.Trim() -ne "" })
if ($rawLines.Count -lt 2) {
    Write-Error "File has no data rows: $CsvPath"
    exit 1
}

$headerLine = $rawLines[0]
$tabCount   = ([regex]::Matches($headerLine, "`t")).Count
$commaCount = ([regex]::Matches($headerLine, ",")).Count
$delimiter  = if ($tabCount -gt $commaCount) { "`t" } else { "," }

# Rename blank or duplicate header cells so ConvertFrom-Csv doesn't fail on trailing tabs/commas
$headers = $headerLine.Split($delimiter)
$seen = @{}
$cleanHeaders = for ($i = 0; $i -lt $headers.Length; $i++) {
    $h = $headers[$i].Trim().Trim('"').Trim()
    if ([string]::IsNullOrWhiteSpace($h)) { $h = "_empty_$i" }
    $base = $h
    $n = 1
    while ($seen.ContainsKey($h)) {
        $h = "${base}_${n}"
        $n++
    }
    $seen[$h] = $true
    $h
}
$rawLines[0] = ($cleanHeaders | ForEach-Object { "`"$_`"" }) -join $delimiter

$rows = @($rawLines | ConvertFrom-Csv -Delimiter $delimiter)
$availableCols = $rows[0].PSObject.Properties.Name

if ($availableCols -notcontains $FileNameColumn) {
    Write-Error "Column '$FileNameColumn' not found. Found: $($availableCols -join ', ')"
    exit 1
}
if ($availableCols -notcontains $UrlColumn) {
    Write-Error "Column '$UrlColumn' not found. Found: $($availableCols -join ', ')"
    exit 1
}

# Build case-insensitive lookup: File Name -> Direct Download URL
$urlMap = @{}
foreach ($row in $rows) {
    $name = ([string]$row.$FileNameColumn).Trim()
    $url  = ([string]$row.$UrlColumn).Trim()
    if ($name -eq "") { continue }

    # Fallback: construct direct link from File ID if Direct Download URL cell is blank
    if ($url -eq "" -and ($availableCols -contains "File ID")) {
        $fid = ([string]$row."File ID").Trim()
        if ($fid -ne "") {
            $url = "https://drive.google.com/uc?export=download&id=$fid"
        }
    }

    if ($url -ne "") {
        $urlMap[$name] = $url
    }
}

Write-Host "Loaded $($urlMap.Count) file links from: $CsvPath" -ForegroundColor Cyan

if (-not $OverwriteInPlace) {
    New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
}

# ---------------------------------------------------------------------
# Process every .m3u8 file in the folder
# ---------------------------------------------------------------------
$m3u8Files = Get-ChildItem -LiteralPath $M3u8Folder -Filter "*.m3u8" -File
if ($m3u8Files.Count -eq 0) {
    Write-Warning "No .m3u8 files found in: $M3u8Folder"
    exit 0
}

# Write UTF-8 without BOM + LF line endings (prevents playback errors in HLS players)
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

foreach ($file in $m3u8Files) {
    $lines    = Get-Content -LiteralPath $file.FullName -Encoding UTF8
    $newLines = New-Object System.Collections.Generic.List[string]
    $replaced = 0
    $missing  = New-Object System.Collections.Generic.List[string]

    foreach ($line in $lines) {
        $trimmed = $line.Trim()

        if ($trimmed -eq "" -or $trimmed.StartsWith("#")) {
            $newLines.Add($line)
            continue
        }

        if ($urlMap.ContainsKey($trimmed)) {
            $newLines.Add($urlMap[$trimmed])
            $replaced++
        } else {
            $newLines.Add($line)
            if ($trimmed.EndsWith(".ts", [System.StringComparison]::OrdinalIgnoreCase)) {
                $missing.Add($trimmed)
            }
        }
    }

    $outputText = ($newLines -join "`n") + "`n"
    if ($OverwriteInPlace) {
        Copy-Item -LiteralPath $file.FullName -Destination "$($file.FullName).bak" -Force
        $destPath = $file.FullName
    } else {
        $destPath = Join-Path $OutputFolder $file.Name
    }

    [System.IO.File]::WriteAllText($destPath, $outputText, $utf8NoBom)

    if ($missing.Count -eq 0) {
        Write-Host "[OK]   $($file.Name): replaced $replaced links" -ForegroundColor Green
    } else {
        $sample = ($missing | Select-Object -First 5) -join ", "
        Write-Host "[WARN] $($file.Name): replaced $replaced links, $($missing.Count) missing (e.g. $sample)" -ForegroundColor Yellow
    }
}

if (-not $OverwriteInPlace) {
    Write-Host "`nDone! Updated playlists saved to: $OutputFolder" -ForegroundColor Green
} else {
    Write-Host "`nDone! Original playlists overwritten (backups saved as .m3u8.bak)." -ForegroundColor Green
}
