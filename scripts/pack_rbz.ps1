# Package the staged extension tree into .package-candidate.rbz.
#
# Used by build_rbz.sh when zip(1) is absent, which is the normal case on a
# stock Windows / Git-for-Windows box. The staging directory arrives in
# $env:KCS_STAGE_DIR rather than as an interpolated literal: this repo lives
# under "Bogdan's Plugins", and that apostrophe would close a single-quoted
# PowerShell string in the middle of the path.

$ErrorActionPreference = 'Stop'

$stage = $env:KCS_STAGE_DIR
if ([string]::IsNullOrWhiteSpace($stage)) {
  Write-Error 'KCS_STAGE_DIR is not set.'
  exit 1
}
if (-not (Test-Path -LiteralPath $stage)) {
  Write-Error "Staging directory not found: $stage"
  exit 1
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.IO.Compression

$root = (Resolve-Path -LiteralPath $stage).Path.TrimEnd('\') + '\'
$out = Join-Path $root '.package-candidate.rbz'
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }

# Unix permission bits live in the high 16 bits of the zip external attributes.
# .NET writes 0 there, which unpacks on macOS as a file nobody can read, so the
# regular-file mode 0100644 is stamped on explicitly. zip(1) does this for free,
# and verify_rbz.py checks for it either way.
$FILE_MODE_0644 = 0x81A4

$zip = [System.IO.Compression.ZipFile]::Open($out, 'Create')
try {
  # Sorted so two builds of the same tree produce the same entry order, and
  # every entry name uses FORWARD slashes: CreateEntryFromFile stores the name
  # verbatim, and a backslash yields an archive SketchUp unpacks as one file
  # literally called "kitchen_cabinet_studio\main.rb".
  Get-ChildItem -LiteralPath $root -Recurse -File |
    Where-Object { $_.Name -ne '.package-candidate.rbz' } |
    Sort-Object FullName |
    ForEach-Object {
      $name = $_.FullName.Substring($root.Length).Replace('\', '/')
      $entry = [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $zip, $_.FullName, $name, [System.IO.Compression.CompressionLevel]::Optimal)
      $entry.ExternalAttributes = $FILE_MODE_0644 -shl 16
    }
} finally {
  $zip.Dispose()
}

Write-Output "Packaged $out"
