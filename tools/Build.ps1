# Create an installable companion with reproducible entry order and timestamps.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Split-Path -Parent $PSScriptRoot
$src = (Resolve-Path -LiteralPath (Join-Path $root 'src')).Path
$dist = New-Item -ItemType Directory -Force -Path (Join-Path $root 'dist')
$path = Join-Path $dist.FullName 'Snowpack_3D.zip'
$list = [Collections.Generic.List[string]]::new()
foreach ($file in Get-ChildItem -LiteralPath $src -File -Recurse) {
    $name = $file.FullName.Substring($src.Length + 1).Replace('\','/')
    if ($name -notmatch '^(lua/(ge|vehicle)/extensions/|scripts/snowpack/)[A-Za-z0-9/]+[.]lua$' -and
        $name -ne 'ui/ui-vue/mods/snowpack3d/index.js') { throw "Unexpected source: $name" }
    $list.Add($name)
}
$list.Sort([StringComparer]::Ordinal)
foreach ($required in 'scripts/snowpack/modScript.lua','lua/ge/extensions/snowpackLayer.lua',
         'lua/vehicle/extensions/snowpackWheels.lua','ui/ui-vue/mods/snowpack3d/index.js') {
    if (!$list.Contains($required)) { throw "Missing $required" }
}
$output = [IO.File]::Open($path,[IO.FileMode]::Create)
try {
    $archive = [IO.Compression.ZipArchive]::new($output,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $list) {
            $entry = $archive.CreateEntry($name)
            $entry.LastWriteTime = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
            $inputFile = [IO.File]::OpenRead((Join-Path $src $name))
            try {
                $stream = $entry.Open()
                try { $inputFile.CopyTo($stream) } finally { $stream.Dispose() }
            } finally { $inputFile.Dispose() }
        }
    } finally { $archive.Dispose() }
} finally { $output.Dispose() }
$archive = [IO.Compression.ZipFile]::OpenRead($path)
try {
    if ($archive.Entries.Count -ne $list.Count) { throw 'Entry count mismatch' }
    foreach ($entry in $archive.Entries) {
        $stream = $entry.Open()
        try { $actual = (Get-FileHash -InputStream $stream).Hash } finally { $stream.Dispose() }
        if ($actual -ne (Get-FileHash -LiteralPath (Join-Path $src $entry.FullName)).Hash) {
            throw "ZIP entry differs from source: $($entry.FullName)"
        }
    }
} finally { $archive.Dispose() }
Get-FileHash -LiteralPath $path
