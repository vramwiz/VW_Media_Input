param(
    [string]$PluginFile = 'C:\ProgramData\aviutl2\Plugin\VW_Media_Input\VW_Media_Input.aui2',
    [string]$FFmpegDirectory = 'C:\ProgramData\aviutl2\Plugin\VW_Media_Input'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$files = [ordered]@{
    'VW_Media_Input.aui2'    = $PluginFile
    'avcodec-62.dll'          = Join-Path $FFmpegDirectory 'avcodec-62.dll'
    'avformat-62.dll'         = Join-Path $FFmpegDirectory 'avformat-62.dll'
    'avutil-60.dll'           = Join-Path $FFmpegDirectory 'avutil-60.dll'
    'swresample-6.dll'        = Join-Path $FFmpegDirectory 'swresample-6.dll'
    'swscale-9.dll'           = Join-Path $FFmpegDirectory 'swscale-9.dll'
    'LICENSE.txt'            = Join-Path (Split-Path $PSScriptRoot -Parent) 'LICENSE'
    'THIRD_PARTY_NOTICES.txt' = Join-Path $PSScriptRoot 'THIRD_PARTY_NOTICES.txt'
    'FFmpeg-LICENSE.txt'      = Join-Path $PSScriptRoot 'FFmpeg-LICENSE.txt'
    'FFmpeg-README.txt'       = Join-Path $PSScriptRoot 'FFmpeg-README.txt'
}

$sources = foreach ($name in $files.Keys) {
    $file = Get-Item -LiteralPath $files[$name]
    if ($file.PSIsContainer -or $file.Length -eq 0) {
        throw "Invalid release file: $($file.FullName)"
    }
    [pscustomobject]@{ Name = $name; Path = $file.FullName }
}

$output = Join-Path $PSScriptRoot 'VW_Media_Input.zip'
$pendingName = 'VW_Media_Input.{0}.zip.tmp' -f [guid]::NewGuid().ToString('N')
$pending = Join-Path $PSScriptRoot $pendingName
try {
    $archive = [IO.Compression.ZipFile]::Open($pending, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($source in $sources) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $source.Path, "VW_Media_Input/$($source.Name)",
                [IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
        }
    }
    finally {
        $archive.Dispose()
    }

    if ([IO.File]::Exists($output)) {
        [IO.File]::Replace($pending, $output, [NullString]::Value)
    }
    else {
        [IO.File]::Move($pending, $output)
    }
}
finally {
    [IO.File]::Delete($pending)
}

Write-Output $output
