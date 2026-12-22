[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Game,
    [ValidateSet('host','join')][string]$Role,
    [string]$LoaderZip,
    [string]$View,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$bin = (Resolve-Path -LiteralPath (Join-Path $Game 'Sandfall\Binaries\Win64')).Path
if (!(Test-Path -LiteralPath "$bin\SandFall-Win64-Shipping.exe")) { throw 'Wrong game folder' }
if (Get-Process -Name SandFall-Win64-Shipping -ErrorAction SilentlyContinue) { throw 'Close the game first.' }
if ($PSBoundParameters.ContainsKey('View')) {
    if (!$View -or $Remove -or (Test-Path -LiteralPath $View)) { throw 'Expected a new private view folder.' }
    if (![IO.Path]::IsPathRooted($View) -or !$Role -or !$LoaderZip -or
        (Get-FileHash -LiteralPath $LoaderZip).Hash -ne '7d0bd7bd9f7a36a481664635b34e59b4f10cd7911d4fb515209a63995968f5f7') {
        throw 'Use Overlay.ps1 Prepare with the bundled UE4SS archive.'
    }
    New-Item -ItemType Directory -Path $View | Out-Null
    $bin = [IO.Directory]::CreateDirectory("$View\Sandfall\Binaries\Win64").FullName
}
$loader = "$bin\ue4ss"
$proxy = "$bin\dwmapi.dll"
$mod = "$loader\Mods\NativeCoop"
$marker = "$loader\NativeCoop.install.json"
if ($Remove) {
    if (!(Test-Path -LiteralPath $marker)) { throw 'No NativeCoop-managed loader here.' }
    $manifest = Get-Content -Raw -LiteralPath $marker | ConvertFrom-Json
    if ($manifest.kind -ne 'NativeCoop-1') { throw 'Unrecognized install marker.' }
    foreach ($path in @($loader,$proxy)) {
        if ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link at $path" }
    }
    if ((Get-FileHash -LiteralPath $proxy).Hash -ne $manifest.proxy) { throw 'Loader proxy has changed. Check it manually.' }
    # Keep logs, caches and any subsequent modifications. No recursive removal.
    $backup = "$bin\NativeCoop-disabled-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $backup | Out-Null
    Move-Item -LiteralPath $proxy -Destination "$backup\dwmapi.dll"
    Move-Item -LiteralPath $loader -Destination "$backup\ue4ss"
    Write-Output "Disabled. Backup in $backup"
    return
}
if (!$Role -or !$LoaderZip) { throw 'Supply -Role host or join and -LoaderZip.' }
if ((Test-Path -LiteralPath $proxy) -or (Test-Path -LiteralPath $loader)) {
    throw 'Existing loader or proxy. Refusing to overwrite it. See README.'
}
if ((Get-FileHash -LiteralPath $LoaderZip -Algorithm SHA256).Hash -ne '7d0bd7bd9f7a36a481664635b34e59b4f10cd7911d4fb515209a63995968f5f7') {
    throw 'Expected the pinned Expedition 33 UE4SS archive. See README.'
}
if ($mod.Contains(']]')) { throw 'Unsupported path.' }
$stage = Join-Path $bin "NativeCoop-stage-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    Expand-Archive -LiteralPath $LoaderZip -DestinationPath "$stage\unpacked"
    $source = "$stage\unpacked\ue4ss"
    $target = "$stage\ue4ss"
    $scripts = "$target\Mods\NativeCoop\Scripts"
    New-Item -ItemType Directory -Path $scripts | Out-Null
    foreach ($item in 'UE4SS.dll','UE4SS-settings.ini','UE4SS_SDK_Backends','LICENSE','Mods\shared') {
        Copy-Item -LiteralPath "$source\$item" -Destination "$target\$item" -Recurse
    }
    Set-Content -LiteralPath "$target\Mods\mods.txt" -Value 'NativeCoop : 1' -Encoding ascii
    foreach ($script in 'main.lua','sync.lua','probe.lua','menu.lua','campaign.lua','battle.lua','rolls.lua','combat_trace.lua','encounter.lua','inventory.lua','transitions.lua','jump.lua') {
        Copy-Item -LiteralPath "$PSScriptRoot\Bridge\$script" -Destination $scripts
    }
    $config = "return {folder=[[$mod\]], role='$Role'}"
    [IO.File]::WriteAllText("$scripts\bridge_config.lua", $config)
    Set-Content -LiteralPath "$target\Mods\NativeCoop\role.txt" -Value $Role -Encoding ascii
    $hash = (Get-FileHash -LiteralPath "$stage\unpacked\dwmapi.dll").Hash
    @{kind='NativeCoop-1'; proxy=$hash} | ConvertTo-Json | Set-Content -LiteralPath "$target\NativeCoop.install.json" -Encoding ascii
    # Enable the loader only after every script and configuration file is in place.
    [IO.Directory]::Move($target, $loader)
    [IO.File]::Move("$stage\unpacked\dwmapi.dll", $proxy)
    if ($View) { Write-Output 'Private bridge ready. Choose Host or Join under Multiplayer.' }
    else { Write-Output "Installed for $Role. F8 toggles sync after both players load the same checkpoint." }
} finally {
    if ([IO.Path]::GetDirectoryName($stage) -eq $bin -and [IO.Path]::GetFileName($stage) -match '^NativeCoop-stage-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $stage -Force -Recurse
    }
}
