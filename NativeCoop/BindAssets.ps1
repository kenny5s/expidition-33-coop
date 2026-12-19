# Only this helper runs elevated. Never load modules or run a game from the view.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Mount','Unmount')][string]$Action,
    [Parameter(Mandatory)][string]$View
)
$ErrorActionPreference = 'Stop'

function Assert-LocalFolder([string]$Path) {
    if ($Path -notmatch '^[a-z]:\\' -or [IO.Path]::GetFullPath($Path) -ne $Path) { throw 'Expected a local absolute path.' }
    $folder = [IO.DirectoryInfo]::new($Path)
    while ($folder) {
        if (!$folder.Exists -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Missing or linked folder $folder"
        }
        $folder = $folder.Parent
    }
}

function Assert-Regular([string]$Path) {
    $file = Get-Item -LiteralPath $Path
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe file $Path" }
}
if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) { throw 'Close the game first.' }
Assert-LocalFolder $View
$marker = "$View\NativeCoop.view.json"
Assert-Regular $marker
if ((Get-Item -LiteralPath $marker).Length -gt 4096) { throw 'Invalid marker.' }
$info = Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.kind -cne 'NativeCoop-Steam-1' -or $info.view -ne $View -or $info.id -cnotmatch '\A[a-f0-9]{32}\z') {
    throw 'Invalid view.'
}
$game = [string]$info.game
if (!$game -or $game -eq $View -or $View.StartsWith("$game\",[StringComparison]::OrdinalIgnoreCase) -or
    $game.StartsWith("$View\",[StringComparison]::OrdinalIgnoreCase)) { throw 'Overlapping folders.' }
$bin = 'Sandfall\Binaries\Win64'
$mods = 'Sandfall\Content\Paks\~mods'
$tag = "NativeCoop-$($info.id).view"
$paths = @($mods,"$bin\ue4ss","$bin\dwmapi.dll")
Assert-LocalFolder "$game\$bin"
Assert-LocalFolder "$game\Sandfall\Content\Paks"
Assert-Regular "$game\Expedition33_Steam.exe"
Assert-Regular "$game\$bin\SandFall-Win64-Shipping.exe"
foreach ($rel in $mods,"$bin\ue4ss") {
    Assert-LocalFolder "$View\$rel"
    Assert-Regular "$View\$rel\$tag"
    if (Test-Path -LiteralPath "$game\$rel") { Assert-LocalFolder "$game\$rel" }
    if ($Action -eq 'Mount') {
        if ([IO.Directory]::Exists("$game\$rel") -and [IO.Directory]::GetFiles("$game\$rel",'NativeCoop-*.view').Length) {
            throw 'Another view is active.'
        }
    } else {
        Assert-Regular "$game\$rel\$tag"
    }
}
$proxy = "$bin\dwmapi.dll"
if (Test-Path -LiteralPath "$game\$proxy") { Assert-Regular "$game\$proxy" }
if ($Action -eq 'Mount') {
    Assert-Regular "$View\$proxy"
    Assert-Regular "$View\$bin\ue4ss\UE4SS.dll"
    if ((Get-FileHash -LiteralPath "$View\$proxy").Hash -ne '93B9431A5A4F32C675D269C5DA1C9B3EC6F88552EC20C282AB435F411E9271FB' -or
        (Get-FileHash -LiteralPath "$View\$bin\ue4ss\UE4SS.dll").Hash -ne 'CE5E3C46A920CC00B2817AC61E438C9162830290379D0B5B9C4DFC2B29459290') {
        throw 'Unexpected loader version.'
    }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NativeCoopLinks {
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("bindfltapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    public static extern int CreateBindLink(string path, string backing, uint flags, uint count, IntPtr exceptions);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("bindfltapi.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    public static extern int RemoveBindLink(string path);
}
'@

# Fixed paths only. Only the loader's private log/cache folder needs writes.
if ($Action -eq 'Unmount') {
    [array]::Reverse($paths)
    $failed = $false
    foreach ($rel in $paths) {
        if ([NativeCoopLinks]::RemoveBindLink("$game\$rel") -ne 0) { $failed = $true }
    }
    if ($failed) { exit 3 }
    exit 0
}
$created = @()
try {
    foreach ($rel in $paths) {
        $readOnly = if ($rel -eq "$bin\ue4ss") { 0 } else { 1 }
        $hr = [NativeCoopLinks]::CreateBindLink("$game\$rel", "$View\$rel", $readOnly, 0, [IntPtr]::Zero)
        if ($hr -ne 0) { throw [Runtime.InteropServices.Marshal]::GetExceptionForHR($hr) }
        $created += "$game\$rel"
    }
} catch {
    [array]::Reverse($created)
    $failed = $false
    foreach ($path in $created) {
        if ([NativeCoopLinks]::RemoveBindLink($path) -ne 0) { $failed = $true }
    }
    if ($failed) { exit 3 }
    exit 2
}
exit 0
