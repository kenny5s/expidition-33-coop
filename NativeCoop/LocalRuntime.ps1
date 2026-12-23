# Use the installed assets from a private runtime. Only the private tree
# gets a link. Never create a link in Steam or change the machine's view.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare','Check','Mount','Unmount')][string]$Action,
    [Parameter(Mandatory)][string]$View,
    [string]$Game,
    [string]$LoaderZip,
    [switch]$TestPair
)
$ErrorActionPreference='Stop'
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Use an ordinary Steam user session.'}
if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) {throw 'Close the game first.'}
function Assert-RuntimePath([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path -match '[\[\]"]|[. ](\\|$)' -or
        [IO.Path]::GetFullPath($Path) -ne $Path -or $Path.Substring(2).Contains(':')) {throw 'Use a simple local drive path.'}
    $item=Get-Item -LiteralPath $Path -Force
    while ($item) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw "Unexpected link at $item"}
        if ($item.PSIsContainer) {$item=$item.Parent} else {$item=$item.Directory}
    }
}
function Get-RuntimeFiles([string]$Path) {
    foreach ($child in Get-ChildItem -LiteralPath $Path -Force) {
        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw "Unexpected link at $child"}
        if ($child.PSIsContainer) {Get-RuntimeFiles $child.FullName} else {$child}
    }
}
$kind='NativeCoop-Local-1'
$expected="$PSScriptRoot\LocalPlay"
$role='join'
if ($TestPair) {
    $kind='NativeCoop-Dual-1'
    $expected="$((Resolve-Path -LiteralPath "$PSScriptRoot\..").ProviderPath)\.local\private-engine\Play"
    $role='host'
}
if ($View -ne $expected) {throw "Expected $expected."}
Assert-RuntimePath (Split-Path -Parent $View)
$bin='Sandfall\Binaries\Win64'
$exe="$bin\SandFall-Win64-Shipping.exe"
$marker="$View\NativeCoop.view.json"
$link="$View\Sandfall\Content"
if ($Action -eq 'Prepare') {
    if (!$Game -or (Test-Path -LiteralPath $View)) {throw 'Choose a fresh package outside Steam.'}
} else {
    Assert-RuntimePath $marker
    $meta=Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($meta.kind -cne $kind -or $meta.view -ne $View -or $meta.id -cnotmatch '\A[a-f0-9]{32}\z' -or
        ($Game -and $Game -ne $meta.game) -or (!$TestPair -and $meta.role -cne $role)) {throw 'Wrong private game tree.'}
    $Game=$meta.game
    Assert-RuntimePath "$View\Sandfall"
}
if (!$Game -or $Game -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($Game) -ne $Game -or
    $View -eq $Game -or $View.StartsWith("$Game\",[StringComparison]::OrdinalIgnoreCase) -or
    $Game.StartsWith("$View\",[StringComparison]::OrdinalIgnoreCase)) {throw 'Keep the package outside the game.'}
$assets="$Game\Sandfall\Content"
function Confirm-ContentLink {
    $item=Get-Item -LiteralPath $link -Force
    if ($item.FullName -ne $link -or $item.LinkType -ne 'Junction' -or
        @($item.Target).Count -ne 1 -or [string]$item.Target -ne $assets) {
        throw 'Unexpected private Content path. Leave it untouched and inspect the junction.'
    }
}
# A terminated launcher can leave its own junction in the private folder.
# Check the exact source and destination before reuse or nonrecursive detach.
$attached=$false
if ($Action -ne 'Prepare') {
    $attached=[bool](Get-ChildItem -LiteralPath "$View\Sandfall" -Force | Where-Object Name -eq 'Content')
    if ($attached) {Confirm-ContentLink}
}
if ($Action -eq 'Unmount') {
    if ($attached) {
        [IO.Directory]::Delete($link,$false)
        'Detached private Content junction.'
    }
    return
}
foreach ($path in "$Game\$exe","$Game\Expedition33_Steam.exe","$assets\Paks\global.utoc") {Assert-RuntimePath $path}
if (!(Test-Path -LiteralPath "$Game\..\..\appmanifest_1903340.acf" -PathType Leaf)) {throw 'Expected the installed Expedition 33 Steam game.'}
$installed="$assets\Paks\~mods"
if (!(Test-Path -LiteralPath $installed -PathType Container)) {throw 'Original co-op mod missing. Use Campaign.cmd with the overlay.'}
Assert-RuntimePath $installed
$mods=@(Get-RuntimeFiles $installed)
foreach ($item in $mods) {
    if ($item.Name -notmatch '^expedition33_coop(_rebinduibuttons)?_P\.(pak|utoc|ucas)$') {
        throw 'Unexpected mods or active overlay. Unmount first or use Campaign.cmd.'
    }
}
foreach ($stem in 'expedition33_coop_P','expedition33_coop_rebinduibuttons_P') {
    if ($stem -like '*rebind*' -and !($mods | Where-Object BaseName -eq $stem)) {continue}
    foreach ($ext in 'pak','ucas','utoc') {
        if (@($mods | Where-Object Name -eq "$stem.$ext").Count -ne 1) {throw "Missing or duplicate $stem.$ext"}
    }
}
$subtrees=@('Engine','Sandfall\Plugins',"$bin\D3D12")
$files=@(foreach ($sub in $subtrees) {
    Assert-RuntimePath "$Game\$sub"
    Get-RuntimeFiles "$Game\$sub"
})
$files+=@(Get-ChildItem -LiteralPath "$Game\$bin" -File | Where-Object {
    $_.Name -eq 'SandFall-Win64-Shipping.exe' -or $_.Name -in @('OpenColorIO_2_3.dll','OpenImageDenoise.dll',
    'amd_fidelityfx_framegeneration_dx12.dll','amd_fidelityfx_upscaler_dx12.dll','tbb.dll','tbb12.dll','tbbmalloc.dll')
})
if ($Action -eq 'Prepare') {
    & "$PSScriptRoot\Setup.ps1" -Game $Game -View $View -Role $role -LoaderZip $LoaderZip
}
Assert-RuntimePath "$View\$bin\ue4ss\Mods\NativeCoop\Scripts"
$expectedFiles=@{}
foreach ($file in $files) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link in game runtime.'}
    $rel=$file.FullName.Substring($Game.Length+1)
    $dst="$View\$rel"
    $expectedFiles[$dst]=$true
    if ($Action -eq 'Prepare') {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $dst)) | Out-Null
        [IO.File]::Copy($file.FullName,$dst)
    }
    Assert-RuntimePath $dst
    if ((Get-FileHash -LiteralPath $dst).Hash -ne (Get-FileHash -LiteralPath $file.FullName).Hash) {
        throw "Runtime changed at $rel. Use a fresh private folder."
    }
}
# Refuse retired or unexpected libraries as well as changed files. Do not
# enumerate the linked Content tree or UE4SS logs generated by the game.
foreach ($sub in $subtrees) {
    if (Test-Path -LiteralPath "$View\$sub") {
        Assert-RuntimePath "$View\$sub"
        foreach ($cached in Get-RuntimeFiles "$View\$sub") {
            if (!$expectedFiles.ContainsKey($cached.FullName)) {throw 'Unexpected private runtime file. Prepare a fresh folder.'}
        }
    }
}
foreach ($cached in Get-ChildItem -LiteralPath "$View\$bin" -Force -File) {
    if ($cached.Extension -in '.exe','.dll' -and $cached.Name -ne 'dwmapi.dll' -and !$expectedFiles.ContainsKey($cached.FullName)) {
        throw 'Unexpected private runtime file. Prepare a fresh folder.'
    }
}
if ($Action -eq 'Prepare') {
    [ordered]@{kind=$kind;view=$View;game=$Game;role=$role;id=[guid]::NewGuid().ToString('N')} |
        ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding utf8
}
"Verified $($files.Count) private runtime files. Installed mods present."
if ($Action -eq 'Mount' -and !$attached) {
    New-Item -ItemType Junction -Path $link -Target $assets | Out-Null
    Confirm-ContentLink
    'Attached installed Content inside the private folder only.'
}
