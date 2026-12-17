Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $env:BEAMNG_HOME 'content/vehicles/md_series.zip'))
try {
    $reader = [IO.StreamReader]::new($zip.GetEntry('vehicles/md_series/md_series_ramplow.jbeam').Open())
    $collision = $true
    $points = foreach ($line in $reader.ReadToEnd().Split("`n")) {
        if ($line -match '^\s*"beams"') {break}
        if ($line -match '^\s*\{"collision":(true|false)') {$collision = $Matches[1] -eq 'true'}
        if ($collision -and $line -match '^\s*\["rp\w+"\s*,\s*([-0-9.]+),\s*([-0-9.]+),\s*([-0-9.]+)') {
            $Matches[1],$Matches[2],$Matches[3] -join ','
        }
    }
    $reader.Dispose()
} finally {
    $zip.Dispose()
}
if ($points.Count -lt 40) {throw 'Expected stock MD-Series plow nodes'}
$env:SNOW_TEST_STOCK_POINTS = $points -join '|'
