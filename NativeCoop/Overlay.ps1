[CmdletBinding()]
param(
    [Parameter(Mandatory,Position=0)][ValidateSet('Prepare','Mount','Launch','Unmount')][string]$Action,
    [string]$Game,
    [ValidateSet('host','join')][string]$Role,
    [string]$View,
    [string]$ModSource,
    [string]$UserDir,
    [string]$LoaderZip,
    [switch]$LocalRuntime,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 can bind script parameters before PSScriptRoot is
# available when the executable is invoked with -File by the launcher.
if (!$View -and $LocalRuntime) { $View = Join-Path $PSScriptRoot 'LocalPlay' }
if (!$View) { $View = Join-Path $PSScriptRoot 'Play' }
if (!$LoaderZip) { $LoaderZip = Join-Path $PSScriptRoot 'ue.zip' }
if ($CheckOnly -and $Action -notin 'Mount','Unmount') { throw '-CheckOnly applies to Mount and Unmount.' }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Use an ordinary PowerShell window. Only BindAssets.ps1 needs elevation.'
}
if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) { throw 'Close the game first.' }
$View = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($View).TrimEnd('\')
$marker = "$View\NativeCoop.view.json"
$paks = 'Sandfall\Content\Paks'
$shipping = 'Sandfall\Binaries\Win64\SandFall-Win64-Shipping.exe'
$launcher = 'Expedition33_Steam.exe'
function Assert-OrdinaryPath([string]$Path) {
    if ($Path -notmatch '^[a-z]:\\' -or $Path -match '[\[\]"]|[. ](\\|$)' -or [IO.Path]::GetFullPath($Path) -ne $Path) {
        throw "Use a simple, absolute local path. Found $Path"
    }
    $item = Get-Item -LiteralPath $Path -Force
    while ($item) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link $item" }
        if ($item.PSIsContainer) { $item = $item.Parent } else { $item = $item.Directory }
    }
}

function Get-ModFiles([string]$Folder) {
    foreach ($item in Get-ChildItem -LiteralPath $Folder) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link $item" }
        if ($item.PSIsContainer) { Get-ModFiles $item.FullName }
        elseif ($item.Name -match '^expedition33_coop(_rebinduibuttons)?_P\.(pak|utoc|ucas)$') { $item }
    }
}

if ($LocalRuntime) {
    if ($CheckOnly -or $ModSource -or $UserDir -or $Action -eq 'Launch' -or ($Role -and $Role -ne 'join')) {
        throw 'Use the local runtime only with the private campaign launcher.'
    }
    if ($Action -ne 'Prepare') {
        & "$PSScriptRoot\LocalRuntime.ps1" -Action $Action -View $View
        return
    }
}
if ($Action -eq 'Prepare') {
    if (!$Role) { throw 'Prepare requires -Role host or join.' }
    if (!$Game) {
        $steam = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath).SteamPath
        $libraries = @($steam)
        foreach ($line in Get-Content -LiteralPath "$steam\steamapps\libraryfolders.vdf" -Encoding UTF8) {
            if ($line -match '^\s*"path"\s+"([A-Za-z]:[\\/][^"]+)"') {
                $libraries += $Matches[1].Replace('\\','\')
            }
        }
        $found = @($libraries | ForEach-Object {
            $library = [IO.Path]::GetFullPath($_)
            $candidate = "$library\steamapps\common\Expedition 33"
            if ((Test-Path -LiteralPath "$library\steamapps\appmanifest_1903340.acf") -and
                (Test-Path -LiteralPath "$candidate\$launcher")) { $candidate }
        } | Sort-Object -Unique)
        if ($found.Count -ne 1) { throw 'Could not identify one installation. Run Overlay.ps1 Prepare -Game <game folder> -Role join.' }
        $Game = $found[0]
    }
    $Game = (Resolve-Path -LiteralPath $Game).ProviderPath.TrimEnd('\')
    Assert-OrdinaryPath $Game
    Assert-OrdinaryPath (Split-Path -Parent $View)
    if ((Test-Path -LiteralPath $View) -or $View.StartsWith("$Game\",[StringComparison]::OrdinalIgnoreCase) -or
        $View -match '[\[\]"]|[. ](\\|$)' -or $View.Substring(2).Contains(':')) {
        throw 'Choose a new -View outside the Steam game folder. For an existing view use Mount.'
    }
    if ($LocalRuntime) {
        & "$PSScriptRoot\LocalRuntime.ps1" -Action Prepare -Game $Game -View $View -LoaderZip $LoaderZip
        return
    }
    if (!$ModSource) { $ModSource = "$Game\$paks\~mods" }
    if (!(Test-Path -LiteralPath $ModSource -PathType Container)) {
        throw 'Supply -ModSource with the extracted original co-op mod folder. See START-HERE.md.'
    }
    $ModSource = (Resolve-Path -LiteralPath $ModSource).ProviderPath
    Assert-OrdinaryPath $ModSource
    $mods = @(Get-ModFiles $ModSource)
    foreach ($stem in 'expedition33_coop_P','expedition33_coop_rebinduibuttons_P') {
        if ($stem -like '*rebind*' -and !($mods | Where-Object BaseName -eq $stem)) { continue }
        foreach ($ext in 'pak','ucas','utoc') {
            if (@($mods | Where-Object Name -eq "$stem.$ext").Count -ne 1) {
                throw "Expected one $stem.$ext. Supply -ModSource with one extracted copy of the co-op mod."
            }
        }
    }
    Assert-OrdinaryPath "$Game\$launcher"
    Assert-OrdinaryPath "$Game\$shipping"
    Assert-OrdinaryPath "$Game\$paks"
    & "$PSScriptRoot\Setup.ps1" -Game $Game -View $View -Role $Role -LoaderZip $LoaderZip
    [IO.Directory]::CreateDirectory("$View\$paks\~mods") | Out-Null
    foreach ($file in $mods) { [IO.File]::Copy($file.FullName, "$View\$paks\~mods\$($file.Name)") }
    $id = [guid]::NewGuid().ToString('N')
    foreach ($rel in "$paks\~mods",'Sandfall\Binaries\Win64\ue4ss') {
        [IO.File]::WriteAllText("$View\$rel\NativeCoop-$id.view", $id)
    }
    [ordered]@{kind='NativeCoop-Steam-1';view=$View;game=$Game;role=$Role;id=$id} |
        ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding UTF8
    Write-Output "Prepared $View. Mount before play. Keep this folder private."
    return
}

Assert-OrdinaryPath $marker
$info = Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.kind -cne 'NativeCoop-Steam-1' -or $info.view -ne $View -or $info.game -eq $View -or
    $info.id -cnotmatch '\A[a-f0-9]{32}\z') { throw 'Invalid or moved view.' }
$Game = $info.game
$bin = 'Sandfall\Binaries\Win64'
$ue = "$bin\ue4ss"
$mods = "$paks\~mods"
Assert-OrdinaryPath "$Game\$shipping"
Assert-OrdinaryPath "$Game\$paks"
function Test-Mounted {
    $loader = Test-Path -LiteralPath "$Game\$ue\NativeCoop-$($info.id).view"
    $localMods = Test-Path -LiteralPath "$Game\$mods\NativeCoop-$($info.id).view"
    if ($loader -ne $localMods) { throw 'Incomplete overlay. Restart Windows to clear the links.' }
    return $loader
}
$mounted = Test-Mounted
if ($Action -eq 'Launch') {
    if (!$mounted) { throw 'Run Mount first.' }
    if (!(Get-Process -Name steam -ErrorAction SilentlyContinue)) { throw 'Sign in to Steam first.' }
    $state = "$View\$ue\Mods\NativeCoop\state.txt"
    $started = [DateTime]::UtcNow
    if ($UserDir) {
        Assert-OrdinaryPath "$UserDir\Saved"
        if ((Split-Path -Parent $UserDir) -ne "$PSScriptRoot\Campaigns" -or
            (Split-Path -Leaf $UserDir) -cnotmatch '^(host|join)-[a-f0-9]{32}$') { throw 'Invalid campaign directory.' }
        $steamExe = (Get-Process -Name steam | Select-Object -First 1).Path
        if (!$steamExe -or (Split-Path -Leaf $steamExe) -ne 'steam.exe') { throw 'Steam not running.' }
        Start-Process -FilePath $steamExe -ArgumentList ('-applaunch 1903340 -UserDir="' + $UserDir + '"') -WindowStyle Hidden
    } else {
        Start-Process -FilePath 'steam://rungameid/1903340'
    }
    for ($i=0; $i -lt 120; $i++) {
        Start-Sleep -Milliseconds 750
        $proc = Get-Process -Name SandFall-Win64-Shipping -ErrorAction SilentlyContinue
        if (!$proc) { continue }
        if ($proc.Path -ne "$Game\$shipping") { throw 'Steam opened another installation. Close it and stop the companion.' }
        if ([IO.File]::GetLastWriteTimeUtc($state) -gt $started) {
            Write-Output "Private bridge active in $View."
            return
        }
    }
    throw 'Private bridge has not reported in 90 seconds. Close the game and check the private UE4SS.log.'
}
if ($mounted -eq ($Action -eq 'Mount')) { Write-Output "No change needed for $Action."; return }
if ($Action -eq 'Mount') {
    if (!(Test-Path -LiteralPath ([IO.Path]::Combine([Environment]::SystemDirectory,'bindfltapi.dll')))) {
        throw 'This Windows build does not support the tested Bind Link API.'
    }
    foreach ($rel in $ue,$mods) {
        if (Test-Path -LiteralPath "$Game\$rel") {
            Assert-OrdinaryPath "$Game\$rel"
            if ([IO.Directory]::GetFiles("$Game\$rel",'NativeCoop-*.view').Length) { throw 'Unmount the other view first.' }
        }
    }
    if ((Test-Path -LiteralPath "$Game\$bin\dwmapi.dll") -or (Test-Path -LiteralPath "$Game\$ue")) {
        Write-Output 'An existing loader will be temporarily hidden until unmount.'
    }
    if (Test-Path -LiteralPath "$Game\$mods") { Write-Output 'Only the private co-op mods will be visible in ~mods until unmount.' }
}
$helper = "$PSScriptRoot\BindAssets.ps1"
Assert-OrdinaryPath $helper
# Only elevate the reviewed helper, allowing either Git line ending convention.
$digest = (Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash
if ($digest -notin '358E1C3FD1CDE3EDF55AACFDCF403653BBC7EF8F0F60B4754579F17CD000B287',
                 '21E2911D1B085616B0BD12DA1689C058F57045E274E2AD71C1CFDB1C31182A7D') {
    throw 'BindAssets.ps1 does not match this build. Extract a trusted package into a fresh folder.'
}
$origin = Get-Content -LiteralPath $helper -Stream Zone.Identifier -ErrorAction SilentlyContinue
if ($origin -match '^\s*ZoneId\s*=\s*[34]\s*$') {
    throw 'Windows marked BindAssets.ps1 as downloaded. Verify the source and follow "If Mount fails" in START-HERE.md.'
}

$shell = if ($PSVersionTable.PSEdition -eq 'Core') { "$PSHOME\pwsh.exe" } else { "$PSHOME\powershell.exe" }
$argsList = @('-NoProfile','-NonInteractive')
# UAC can drop the parent's process policy. Preserve a signed-download requirement
# for this one local helper. Never forward Bypass or override a configured policy.
$policies = Get-ExecutionPolicy -List
$configured = $policies | Where-Object { $_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined' }
$processPolicy = ($policies | Where-Object Scope -eq 'Process').ExecutionPolicy
if (!$configured -and $processPolicy -in 'RemoteSigned','Unrestricted','Bypass') {
    $argsList += @('-ExecutionPolicy','RemoteSigned')
}
$argsList += @('-File',('"{0}"' -f $helper),$Action,('"{0}"' -f $View))
if ($CheckOnly) {
    $mode = if ($argsList -contains 'RemoteSigned') { 'RemoteSigned for the helper only' } else { 'Windows policy' }
    Write-Output "Verified BindAssets.ps1. $Action would use $mode. No links changed."
    return
}
$worker = Start-Process -FilePath $shell -ArgumentList $argsList -Verb RunAs -WindowStyle Hidden -WorkingDirectory ([Environment]::SystemDirectory) -Wait -PassThru
switch ($worker.ExitCode) {
    0 { }
    1 { throw "$Action failed (exit 1). PowerShell could not run or validate the helper. Check execution policy and the prepared folder. See START-HERE.md." }
    2 { throw "$Action failed (exit 2). Windows could not create a Bind Link. Check Bind Link support and close any open game files." }
    3 { throw "$Action failed (exit 3). Some links could not be removed. Restart Windows before playing or updating." }
    default { throw "$Action failed (exit $($worker.ExitCode)). Leave the game closed and check the helper." }
}
if ((Test-Mounted) -ne ($Action -eq 'Mount')) { throw 'Unexpected mount result. Restart Windows to clear links.' }
Write-Output "$Action succeeded. Game folder: $Game. Private files: $View."
