[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Game,
    [string]$DotNetRoot,
    [switch]$CatalogOnly,
    [switch]$NoRestore
)
$ErrorActionPreference='Stop'
$root=(Get-Item -LiteralPath $PSScriptRoot).Parent.Parent.FullName
$cache=Join-Path $root '.local\atlas'
$dest=Join-Path $root 'dist\combat-atlas'
$dir=Get-Item -LiteralPath $Game
$paks=Join-Path $dir.FullName 'Sandfall\Content\Paks'
$manifest=Join-Path $dir.Parent.Parent.FullName 'appmanifest_1903340.acf'
if (!(Test-Path -LiteralPath "$paks\global.utoc") -or !(Test-Path -LiteralPath $manifest)) {
    throw 'Supply the Steam Expedition 33 installation folder.'
}
$build=([regex]::Match([IO.File]::ReadAllText($manifest),'"buildid"\s+"(\d+)"')).Groups[1].Value
if (!$build) { throw 'Steam build is unavailable.' }
[IO.Directory]::CreateDirectory($cache) | Out-Null
$stamp=Join-Path $cache 'complete.txt'
$mapping=Join-Path $root 'Mappings.usmap'
$signature="$build $((Get-FileHash $mapping).Hash) $((Get-FileHash "$PSScriptRoot\Program.cs").Hash)"
if (!$CatalogOnly) {
    $dll=Join-Path $cache 'oodle-data-shared.dll'
    $zip=Join-Path $cache 'oodle.zip'
    $sha='37f816a3e8f5a65a11f6defc8c28c0508287602767741ba4803c6a21a62a877b'
    if (!(Test-Path -LiteralPath $dll)) {
        if (!(Test-Path -LiteralPath $zip)) {
            Invoke-WebRequest -Uri 'https://github.com/WorkingRobot/OodleUE/releases/download/2026-06-04-1357/clang-cl-x64-release.zip' -OutFile $zip
        }
        if ((Get-FileHash -LiteralPath $zip).Hash -ne $sha) { throw 'Wrong OodleUE archive digest.' }
        $archive=[IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $lib=@($archive.Entries | Where-Object Name -eq 'oodle-data-shared.dll')
            if ($lib.Length -ne 1) { throw 'Missing or ambiguous OodleUE data library.' }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($lib[0],$dll)
        } finally { $archive.Dispose() }
    }
    $dotnet=if ($DotNetRoot) { Join-Path $DotNetRoot 'dotnet.exe' } else { 'dotnet' }
    $app="$PSScriptRoot\bin\Release\net10.0\CombatAtlas.dll"
    if (!$NoRestore) {
        & $dotnet restore "$PSScriptRoot\CombatAtlas.csproj" --locked-mode
        if ($LASTEXITCODE) { throw 'Could not restore the scanner.' }
    }
    & $dotnet build "$PSScriptRoot\CombatAtlas.csproj" -c Release --no-restore -p:UseSharedCompilation=false
    if ($LASTEXITCODE) { throw 'Could not build the scanner.' }
    Set-Content -LiteralPath $stamp -Value 'incomplete' -Encoding ascii
    & $dotnet $app $paks $mapping $cache
    if ($LASTEXITCODE) { throw 'Archive scan failed.' }
    # A renamed asset group after a patch must not leave old rows in the new catalog.
    $started=(Get-Item -LiteralPath $stamp).LastWriteTimeUtc
    foreach ($group in 'actions','actors','animations','engine','gear','montages','passives','sequences','skills','support','tables','tints','wheel') {
        $batch=Get-Item -LiteralPath (Join-Path $cache "$group.jsonl")
        if (!$batch.Length -or $batch.LastWriteTimeUtc -lt $started) {
            throw "Missing or stale $group data. Check the asset filters and game build."
        }
    }
    Set-Content -LiteralPath $stamp -Value $signature -Encoding ascii
}
if (!(Test-Path -LiteralPath $stamp) -or (Get-Content -LiteralPath $stamp -Raw).Trim() -ne $signature) {
    throw 'The game build, mappings or scanner have changed. Repeat the full scan.'
}
python -I -X utf8 "$PSScriptRoot\catalog.py" $cache $dest --build $build
if ($LASTEXITCODE) { throw 'Could not assemble the combat atlas.' }
python -I -X utf8 "$PSScriptRoot\verify.py" $dest
if ($LASTEXITCODE) { throw 'Catalog validation failed.' }
Write-Output "Local combat atlas available at $dest\index.html"
