# Windows Sandbox only. No Steam login, client launch, game or installer.
[CmdletBinding()]
param([switch]$Verify)
$ErrorActionPreference='Stop'
if ($env:USERNAME -ne 'WDAGUtilityAccount' -or $PSScriptRoot -ne 'C:\E33Source') {throw 'Expected disposable guest'}
$report=[ordered]@{Phase='starting';Complete=$false}
function Publish-Phase([string]$Name) {
    $report.Phase=$Name
    if ($Verify) {
        [IO.File]::WriteAllText('C:\E33Result\status.json',($report | ConvertTo-Json -Depth 3))
    } else {Write-Host $Name}
}
try {
    Publish-Phase 'Checking mapped folders'
    $root='C:\Steam'
    $game="$root\steamapps\common\Expedition 33"
    $content="$game\Sandfall\Content"
    if ((Test-Path -LiteralPath "$root\steam.exe") -or !(Test-Path -LiteralPath "$content\Paks\global.utoc")) {
        throw 'Missing asset mount or occupied guest Steam folder'
    }
    $index=Get-Content -LiteralPath "$PSScriptRoot\index.json" -Raw -Encoding ascii | ConvertFrom-Json
    $report.Build=$index.build
    # The archive contains the client, one filtered ACF and loose game files.
    # No entry is permitted to write through the mounted asset directory.
    Publish-Phase 'Staging private client and game runtime'
    $seed=Join-Path $env:TEMP 'E33Steam.zip'
    [IO.File]::Copy("$PSScriptRoot\Steam.zip",$seed)
    if ((Get-FileHash -LiteralPath $seed).Hash -ne $index.sha256) {throw 'Seed mismatch'}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($seed)
    try {
        if ($zip.Entries.Count -ne $index.entries) {throw 'Entry count mismatch'}
        foreach ($entry in $zip.Entries) {
            $dest=[IO.Path]::GetFullPath([IO.Path]::Combine($root,$entry.FullName))
            if (!$dest.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase) -or
                $dest.StartsWith($content,[StringComparison]::OrdinalIgnoreCase)) {throw 'Unexpected file path'}
        }
        [IO.Compression.ZipFileExtensions]::ExtractToDirectory($zip,$root)
        foreach ($entry in $zip.Entries) {
            $f=[IO.FileInfo]::new([IO.Path]::Combine($root,$entry.FullName))
            if (!$f.Exists -or $f.Length -ne $entry.Length) {throw 'Incomplete guest file'}
        }
    } finally {$zip.Dispose()}
    if ((Get-FileHash -LiteralPath "$root\steam.exe").Hash -ne $index.launcher) {throw 'Guest Steam launcher changed'}
    $acf=Get-Content -LiteralPath "$root\steamapps\appmanifest_1903340.acf" -Raw
    if ($acf -notmatch '"appid"\s+"1903340"' -or $acf -notmatch ('"buildid"\s+"'+$index.build+'"') -or
        $acf -match 'LastOwner|LastPlayed|LauncherPath') {throw 'Unexpected Steam manifest'}
    if ([IO.Directory]::GetFiles("$root\steamapps",'appmanifest_*.acf').Length -ne 1) {throw 'Unexpected game'}
    foreach ($path in 'userdata','config','appcache','loginusers.vdf') {
        if (Test-Path -LiteralPath "$root\$path") {throw 'Unexpected user data'}
    }
    if ([IO.Directory]::GetFiles($root,'ssfn*').Length) {throw 'Unexpected local credentials'}
    $report.ClientFiles=$index.clientFiles
    $report.RuntimeFiles=$index.gameFiles
    $report.Games=1
    Publish-Phase 'Checking archive sizes and random access'
    $hash=[Security.Cryptography.SHA256]::Create()
    try {
        $count=0
        $bytes=0L
        foreach ($asset in $index.assets) {
            $file=[IO.File]::OpenRead([IO.Path]::Combine($content,$asset.name))
            try {
                if ($file.Length -ne $asset.size) {throw 'Asset length changed'}
                $size=[int][Math]::Min(4096L,$file.Length)
                $buffer=New-Object byte[] (2*$size)
                foreach ($i in 0,1) {
                    if ($i) {$file.Position=$file.Length-$size}
                    $n=0
                    while ($n -lt $size) {
                        $read=$file.Read($buffer,$i*$size+$n,$size-$n)
                        if (!$read) {throw 'Incomplete asset read'}
                        $n+=$read
                    }
                }
                $actual=[BitConverter]::ToString($hash.ComputeHash($buffer)).Replace('-','')
                if ($actual -ne $asset.sample) {throw 'Asset sample mismatch'}
                $count++
                $bytes+=$file.Length
            } finally {$file.Dispose()}
        }
        $report.ContentFiles=$count
        $report.ContentBytes=$bytes
    } finally {$hash.Dispose()}
    $report.ContentAttributes=[string](Get-Item -LiteralPath $content -Force).Attributes
    $report.Elevated=([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $report.Complete=$true
    Publish-Phase 'Private library ready at C:\Steam. Offline check only.'
    if (!$Verify) {Start-Process -FilePath explorer.exe -ArgumentList 'C:\Steam'}
} catch {
    $report.Failed=$true
    $report.Error=$_.Exception.Message
    $report.Line=$_.InvocationInfo.ScriptLineNumber
    Publish-Phase $report.Phase
    if (!$Verify) {Write-Host $_.Exception.Message; Read-Host 'Enter to close'}
    exit 1
}
