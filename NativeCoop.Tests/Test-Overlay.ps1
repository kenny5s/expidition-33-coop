# Disposable files only. Global Mount uses -CheckOnly. Local junctions stay inside scratch.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Packages,
    [Parameter(Mandatory)][string]$Scratch
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Scratch) { throw 'Use a new scratch folder.' }
$Scratch = (New-Item -ItemType Directory -Path $Scratch).FullName
$Packages = (Resolve-Path -LiteralPath $Packages).Path
function Expect-Error([scriptblock]$Operation,[string]$Message) {
    try { & $Operation }
    catch { if ($_.Exception.Message -like $Message) { return }; throw }
    throw "Expected failure matching $Message"
}
function Get-Inventory([string]$Folder) {
    Get-ChildItem -LiteralPath $Folder -Recurse -Force | Sort-Object FullName | ForEach-Object {
        if ($_.PSIsContainer) { $_.FullName }
        else { "$($_.FullName) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }
    }
}
function Test-HelperPolicy([string]$Launcher,[string]$Folder) {
    # Synthetic scope values only. Never change a user's execution policy or start UAC.
    function Start-Process { throw 'Unexpected elevation attempt in -CheckOnly.' }
    function Get-ExecutionPolicy([switch]$List) {
        if (!$List) { throw 'Expected policy scopes.' }
        foreach ($scope in 'MachinePolicy','UserPolicy','Process','CurrentUser','LocalMachine') {
            $value = if ($scope -eq 'Process') { $sessionMode } elseif ($scope -eq $configuredScope) { 'AllSigned' } else { 'Undefined' }
            [pscustomobject]@{Scope=$scope;ExecutionPolicy=$value}
        }
    }
    foreach ($sessionMode in 'Bypass','RemoteSigned','AllSigned') {
        foreach ($configuredScope in 'none','MachinePolicy','UserPolicy','CurrentUser','LocalMachine') {
            $result = & $Launcher Mount -View $Folder -CheckOnly
            $expectedMode = if ($configuredScope -eq 'none' -and $sessionMode -ne 'AllSigned') { 'RemoteSigned for the helper only' } else { 'Windows policy' }
            if (!($result -like "*would use $expectedMode.*")) { throw "Unexpected helper policy for $sessionMode/$configuredScope." }
        }
    }
}
$modroot = "$Scratch\co-op files"
$bin = 'Sandfall\Binaries\Win64'
$paks = 'Sandfall\Content\Paks'
New-Item -ItemType Directory -Path $modroot | Out-Null
foreach ($ext in 'pak','ucas','utoc') {
    Set-Content -LiteralPath "$modroot\expedition33_coop_P.$ext" -Value "fixture $ext"
}
Set-Content -LiteralPath "$modroot\other.pak" -Value 'unrelated'
foreach ($role in 'host','join') {
    $size = if ($role -eq 'host') { 'full' } else { 'small' }
    $package = "$Packages\verify-$size"
    if (!(Test-Path -LiteralPath "$package\Campaign.cmd")) { throw 'Missing campaign launcher.' }
    foreach ($scriptName in 'Trial.cmd','Campaign-NoMount.cmd','LocalRuntime.ps1') {
        if (!(Test-Path -LiteralPath "$package\$scriptName")) {throw "Missing $scriptName"}
    }
    if (!(Test-Path -LiteralPath "$package\Singleplayer.cmd")) { throw 'Missing singleplayer launcher.' }
    $game = "$Scratch\Steam $role"
    $view = "$Scratch\$role"
    New-Item -ItemType Directory -Path "$game\$bin","$game\$paks" | Out-Null
    Set-Content -LiteralPath "$game\Expedition33_Steam.exe" -Value 'fixture launcher'
    Set-Content -LiteralPath "$game\$bin\SandFall-Win64-Shipping.exe" -Value 'fixture game'
    $params = @{Game=$game;Role=$role;View=$view}
    if ($role -eq 'host') {
        Copy-Item -LiteralPath $modroot -Destination "$game\$paks\~mods" -Recurse
        Set-Content -LiteralPath "$game\$bin\dwmapi.dll" -Value 'existing loader'
    } else {
        $params.ModSource = $modroot
    }
    $before = Get-Inventory $game
    $script = "$package\Overlay.ps1"
    Expect-Error { & $script Prepare -Game $game -Role $role -View "$game\unused" } 'Choose a new*'
    Expect-Error { & $script Prepare @params -LoaderZip "$modroot\other.pak" } 'Use Overlay.ps1*'
    & $script Prepare @params
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\campaign.lua")) { throw 'Missing campaign bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\battle.lua")) { throw 'Missing combat bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\rolls.lua")) { throw 'Missing combat rolls.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\encounter.lua")) { throw 'Missing encounter bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\inventory.lua")) { throw 'Missing inventory bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\jump.lua")) { throw 'Missing jump bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\transitions.lua")) { throw 'Missing transitions bridge.' }
    if (!(Test-Path -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\combat_trace.lua")) { throw 'Missing combat tracer.' }
    if ($role -eq 'host') {
        Test-HelperPolicy $script $view
        $fromExe = Join-Path $Scratch 'Windows PowerShell launch'
        powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $script Prepare -Role join -Game $game -View $fromExe
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath "$fromExe\$bin\ue4ss\Mods\NativeCoop\Scripts\menu.lua")) {
            throw 'Standalone Windows PowerShell launch failed to find the bundled loader or menu.'
        }
        $fixture = (New-Item -ItemType Directory -Path "$Scratch\helper tests").FullName
        Copy-Item -LiteralPath $script,"$package\BindAssets.ps1" -Destination $fixture
        $copy = "$fixture\Overlay.ps1"
        Set-Content -LiteralPath "$fixture\BindAssets.ps1" -Stream Zone.Identifier -Value '[ZoneTransfer]','ZoneId=3'
        Expect-Error { & $copy Mount -View $view -CheckOnly } 'Windows marked*'
        Add-Content -LiteralPath "$fixture\BindAssets.ps1" -Value '# modified'
        Expect-Error { & $copy Mount -View $view -CheckOnly } 'BindAssets.ps1 does not match*'
    }
    Expect-Error { & $script Prepare @params } 'Choose a new*'
    Expect-Error { & $script Launch -View $view } 'Run Mount first*'
    & $script Unmount -View $view
    if (Compare-Object $before (Get-Inventory $game)) { throw "Steam fixture changed for $role." }
    if (Test-Path -LiteralPath "$view\$paks\~mods\other.pak") { throw 'Unexpected mod imported.' }
    if (Get-ChildItem -LiteralPath $view -Recurse -File -Filter '*.exe') { throw 'Game executable copied.' }
    $config = Get-Content -LiteralPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts\bridge_config.lua" -Raw
    if (!$config.Contains("$view\$bin\ue4ss\Mods\NativeCoop\") -or !$config.Contains("role='$role'")) { throw 'Bridge routed incorrectly.' }
    $check = & "$package\NativeCoop.exe" check $view $role
    if ($LASTEXITCODE -ne 0) { throw 'Build check failed.' }
    if ($role -eq 'host') { $expected = $check } elseif ($expected -ne $check) { throw 'Package IDs differ.' }
    Write-Output "$role $size OK"
}
Write-Output 'Both packages prepared matching private views with unchanged Steam fixtures.'

# In an ordinary shell use only the private runtime. A second Mount must
# safely reuse the first after an interrupted launcher, never a foreign link.
function Test-LocalRuntime([string]$Package,[string]$Fixture) {
    function Start-Process { throw 'Unexpected elevation in local runtime.' }
    $game="$Fixture\steamapps\common\Expedition 33"
    $view="$Package\LocalPlay"
    $script="$Package\Overlay.ps1"
    $link="$view\Sandfall\Content"
    $assets="$game\Sandfall\Content"
    $options=@{View=$view;LocalRuntime=$true}
    foreach ($dir in "$bin\D3D12","Sandfall\Plugins","Engine","$paks\~mods") {
        New-Item -ItemType Directory -Path "$game\$dir" | Out-Null
    }
    Set-Content -LiteralPath "$Fixture\steamapps\appmanifest_1903340.acf" -Value 'fixture'
    Set-Content -LiteralPath "$game\Expedition33_Steam.exe" -Value 'fixture launcher'
    Set-Content -LiteralPath "$game\$bin\SandFall-Win64-Shipping.exe" -Value 'fixture game'
    Set-Content -LiteralPath "$game\$bin\dwmapi.dll" -Value 'old proxy'
    Set-Content -LiteralPath "$game\$paks\global.utoc" -Value 'fixture content'
    Set-Content -LiteralPath "$game\Engine\test.dll" -Value 'fixture runtime'
    foreach ($ext in 'pak','ucas','utoc') {
        Copy-Item -LiteralPath "$modroot\expedition33_coop_P.$ext" -Destination "$game\$paks\~mods"
    }
    $before=Get-Inventory $game
    Expect-Error { & $script Prepare @options -Game $game -Role host } 'Use the local runtime*'
    & $script Prepare @options -Game $game -Role join
    Expect-Error { & $script Mount -View $view -CheckOnly } 'Invalid or moved view*'
    Expect-Error { & $script Launch @options } 'Use the local runtime*'
    if ((Get-FileHash -LiteralPath "$view\$bin\dwmapi.dll").Hash -eq (Get-FileHash -LiteralPath "$game\$bin\dwmapi.dll").Hash) {
        throw 'Installed proxy copied into private runtime.'
    }
    & $script Mount @options
    & $script Mount @options
    if ((Get-Item -LiteralPath $link).LinkType -ne 'Junction' -or !(Test-Path -LiteralPath "$link\Paks\global.utoc")) {
        throw 'Private assets missing.'
    }
    & $script Unmount @options
    & $script Unmount @options
    if (Test-Path -LiteralPath $link) {throw 'Private junction still present.'}
    $other="$Fixture\foreign"
    New-Item -ItemType Directory -Path $other | Out-Null
    New-Item -ItemType Junction -Path $link -Target $other | Out-Null
    try {
        Expect-Error { & $script Mount @options } 'Unexpected private Content*'
        Expect-Error { & $script Unmount @options } 'Unexpected private Content*'
    } finally {
        $foreign=Get-Item -LiteralPath $link -Force
        if ($foreign.LinkType -ne 'Junction' -or [string]$foreign.Target -ne $other) {throw 'Foreign junction changed.'}
        [IO.Directory]::Delete($link,$false)
    }
    Set-Content -LiteralPath "$view\Engine\retired.dll" -Value 'retired fixture'
    Expect-Error { & $script Mount @options } 'Unexpected private runtime file*'
    Set-Content -LiteralPath "$view\Engine\test.dll" -Value 'stale fixture'
    Expect-Error { & $script Mount @options } 'Runtime changed*'
    if ((Test-Path -LiteralPath $link) -or (Compare-Object $before (Get-Inventory $game))) {throw 'Unsafe private cleanup.'}
    Write-Output 'Private runtime validated content, refused a foreign link and detached without changing the Steam fixture.'
}
# Keep the verified package clean. Test on a disposable extracted copy.
$copy="$Scratch\local package"
Copy-Item -LiteralPath "$Packages\verify-full" -Destination $copy -Recurse
Test-LocalRuntime $copy "$Scratch\local fixture"
