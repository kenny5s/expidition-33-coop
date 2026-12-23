# Test only. A process-local game tree avoids mounting anything over Steam.
# Run with the signed-in Steam user. Never distribute this directory.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Game,
    [ValidateSet('Prepare','Check','Menu','Trial','Solo','Inventory','Attack','Recovery','FollowUpSkill','Defense','Cruler')][string]$Action='Check',
    [string]$PrivateCampaign,
    [ValidateSet('m','p','s','f')][string]$Press='m',
    [switch]$GuestOwner,
    [switch]$RoomLobby,
    [switch]$CompleteTrial,
    [switch]$FullCombo,
    [switch]$JumpProbe,
    [switch]$NestedJumpProbe,
    [ValidateSet('None','Parry','Dodge')][string]$Response='None',
    [ValidateSet('None','Queue','Auto')][string]$FollowUp='None',
    [string]$Latency='0',
    [int]$Jitter=0,
    [int]$Seed=33
)
$ErrorActionPreference='Stop'
if ($CompleteTrial -and (!$RoomLobby -or $Press -ne 'p')) {throw 'CompleteTrial requires RoomLobby and Press p.'}
if ($FullCombo -and $Action -ne 'Defense') {throw 'FullCombo requires Defense.'}
if ($JumpProbe -and $Action -ne 'Trial') {throw 'Use JumpProbe only with Trial.'}
if ($NestedJumpProbe -and !$JumpProbe) {throw 'NestedJumpProbe requires JumpProbe.'}
if ($Response -ne 'None' -and ($FullCombo -or $Action -ne 'Defense')) {throw 'Choose Defense without FullCombo for a timed response.'}
if ($PSVersionTable.PSVersion -lt [version]'7.4' -or !$IsWindows) {throw 'Use PowerShell 7.4 or newer on Windows.'}
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Use an ordinary Steam user session.'}
function Assert-LocalTestPath([string]$Path) {
    for ($d=Get-Item -LiteralPath $Path -Force; $d; $d=$d.Parent) {
        if ($d -isnot [IO.DirectoryInfo] -or $d.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw "Unexpected directory link at $d"}
    }
}
function Assert-LocalTestClosed {
    if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) {throw 'Close the game first.'}
}
Assert-LocalTestClosed
$Game=(Resolve-Path -LiteralPath $Game).ProviderPath.TrimEnd('\')
$root=(Resolve-Path -LiteralPath "$PSScriptRoot\..").ProviderPath
$base="$root\.local\private-engine"
$view="$base\Play"
$bin='Sandfall\Binaries\Win64'
$exe="$bin\SandFall-Win64-Shipping.exe"
$assets="$Game\Sandfall\Content"
$link="$view\Sandfall\Content"
$marker="$view\NativeCoop.view.json"
if ($Game -notmatch '^[A-Za-z]:\\' -or $root -notmatch '^[A-Za-z]:\\' -or
    $base.StartsWith("$Game\",[StringComparison]::OrdinalIgnoreCase) -or
    $Game.StartsWith("$base\",[StringComparison]::OrdinalIgnoreCase)) {throw 'Expected separate local game and development folders.'}
foreach ($path in $Game,"$Game\$bin",$assets,"$assets\Paks\~mods","$root\.local") {Assert-LocalTestPath $path}
if (!(Test-Path -LiteralPath "$Game\$exe" -PathType Leaf) -or
    !(Test-Path -LiteralPath "$assets\Paks\global.utoc" -PathType Leaf) -or
    !(Test-Path -LiteralPath "$Game\..\..\appmanifest_1903340.acf" -PathType Leaf)) {throw 'Expected the installed Expedition 33 Steam game.'}
# Share the installed content only when the original local co-op mod is
# already present. No test asset is copied through the junction.
$mods=@(Get-ChildItem -LiteralPath "$assets\Paks\~mods" -Recurse -Force)
foreach ($item in $mods) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or
        (!$item.PSIsContainer -and $item.Name -notmatch '^expedition33_coop(_rebinduibuttons)?_P\.(pak|utoc|ucas)$')) {throw 'Unexpected mods or links. Use an isolated overlay instead.'}
}
foreach ($stem in 'expedition33_coop_P','expedition33_coop_rebinduibuttons_P') {
    if ($stem -like '*rebind*' -and !($mods | Where-Object BaseName -eq $stem)) {continue}
    foreach ($ext in 'pak','ucas','utoc') {
        if (@($mods | Where-Object Name -eq "$stem.$ext").Count -ne 1) {throw "Missing or duplicate $stem.$ext"}
    }
}
$files=@(foreach ($sub in 'Engine','Sandfall\Plugins',"$bin\D3D12") {
    Assert-LocalTestPath "$Game\$sub"
    Get-ChildItem -LiteralPath "$Game\$sub" -File -Recurse
})
$files+=@(Get-ChildItem -LiteralPath "$Game\$bin" -File | Where-Object {
    $_.Name -eq 'SandFall-Win64-Shipping.exe' -or $_.Name -in @('OpenColorIO_2_3.dll','OpenImageDenoise.dll',
    'amd_fidelityfx_framegeneration_dx12.dll','amd_fidelityfx_upscaler_dx12.dll','tbb.dll','tbb12.dll','tbbmalloc.dll')
})
if ($Action -eq 'Prepare') {
    if (Test-Path -LiteralPath $base) {throw 'Test tree already exists. Use Check first.'}
    New-Item -ItemType Directory -Path $base | Out-Null
    & "$root\NativeCoop\Setup.ps1" -Game $Game -View $view -Role host -LoaderZip "$root\.local\ue.zip"
}
Assert-LocalTestPath "$view\$bin\ue4ss\Mods\NativeCoop\Scripts"
foreach ($file in $files) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link in game runtime'}
    Assert-LocalTestPath $file.DirectoryName
    $rel=$file.FullName.Substring($Game.Length+1)
    $dst="$view\$rel"
    $dir=Split-Path -Parent $dst
    if ($Action -eq 'Prepare') {
        [IO.Directory]::CreateDirectory($dir) | Out-Null
        Assert-LocalTestPath $dir
        [IO.File]::Copy($file.FullName,$dst)
    }
    Assert-LocalTestPath $dir
    if ((Get-Item -LiteralPath $dst).Attributes -band [IO.FileAttributes]::ReparsePoint -or
        (Get-FileHash -LiteralPath $dst).Hash -ne (Get-FileHash -LiteralPath $file.FullName).Hash) {throw "Runtime changed at $rel. Prepare another test tree."}
}
if ($Action -eq 'Prepare') {
    [ordered]@{kind='NativeCoop-Dual-1';view=$view;game=$Game;id=[guid]::NewGuid().ToString('N')} |
        ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding utf8
}
$meta=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
if ($meta.kind -cne 'NativeCoop-Dual-1' -or $meta.game -ne $Game -or $meta.view -ne $view) {throw 'Wrong private game tree'}
if (Test-Path -LiteralPath $link) {throw 'Unexpected content path. Inspect the previous test before running.'}
"Verified $($files.Count) private runtime files. Installed mods present."
if ($Action -in 'Prepare','Check') {return}
if ($RoomLobby -and ($Action -ne 'FollowUpSkill' -or !$GuestOwner)) {throw 'Use RoomLobby with FollowUpSkill and GuestOwner.'}
if ($Action -ne 'Recovery' -and $FollowUp -ne 'None') {throw 'Only Recovery can stage a forced follow-up.'}
if ($Action -notin 'Recovery','FollowUpSkill' -and ($Press -ne 'm' -or ($GuestOwner -and $Action -notin 'Defense','Cruler'))) {throw 'Choose a timed skill for timing or a defense for owner choices.'}
if (($Action -in 'Trial','Solo','Inventory','Attack','Recovery','FollowUpSkill','Defense','Cruler') -ne [bool]$PrivateCampaign) {throw 'Gameplay tests require a private checkpoint.'}
$options=@{View=$view; Action='Run'; SecondLaunch='Game'; Multiprocess=$true; Compact=$true}
$sessionLog=$null
if ($PrivateCampaign) {
    $options.SessionLog=[ref]$sessionLog
    $options.PrivateCampaign=$PrivateCampaign
    $options.FirstTrial=$Action -in 'Trial','Attack','Recovery','FollowUpSkill','Defense','Cruler'
    $options.DefenseTest=$Action -in 'Defense','Cruler'
    $options.Cruler=$Action -eq 'Cruler'
    $options.FullCombo=$FullCombo
    $options.Response=$Response
    if ($options.DefenseTest) { $options.TimeoutSeconds=135 }
    $options.AttackTest=$Action -in 'Attack','Recovery','FollowUpSkill'
    $options.RecoveryTest=$Action -eq 'Recovery'
    $options.FollowUpSkill=$Action -eq 'FollowUpSkill'
    $options.Press=$Press
    $options.GuestOwner=$GuestOwner
    $options.RoomLobby=$RoomLobby
    if ($CompleteTrial) { $options.CompleteTrial=$true; $options.TimeoutSeconds=420 }
    $options.FollowUp=$FollowUp
    $options.StopAtChoice=$Action -eq 'Trial'
    $options.JumpProbe=$JumpProbe
    $options.NestedJumpProbe=$NestedJumpProbe
    if ($JumpProbe) { $options.TimeoutSeconds=120 }
    $options.SoloLoad=$Action -eq 'Solo'
    $options.InventoryTest=$Action -eq 'Inventory'
    $options.Latency=$Latency
    $options.Jitter=$Jitter
    $options.Seed=$Seed
}
$junction=New-Item -ItemType Junction -Path $link -Target $assets
try {
    & "$PSScriptRoot\Test-DualSteam.ps1" @options
} finally {
    Assert-LocalTestClosed
    Assert-LocalTestPath "$view\Sandfall"
    $current=Get-Item -LiteralPath $link -Force
    if ($current.LinkType -ne 'Junction' -or $current.FullName -ne $link -or $current.LinkTarget -ne $assets) {throw 'Unexpected content junction. Inspect manually.'}
    # Nonrecursive deletion of the validated private junction only.
    [IO.Directory]::Delete($current.FullName,$false)
    'Detached private Content junction.'
}

# Run the trace checker after cleanup so a failed proof never leaves
# either game or the private Content junction attached.
if ($sessionLog -and $Action -ne 'Solo') {
    & "$PSScriptRoot\Test-TrialReports.ps1" -SessionLog $sessionLog -Full:$CompleteTrial
    $pin=(Get-Content -Raw -LiteralPath "$root\Formal\lean-toolchain").Trim().Split(':')[-1].TrimStart('v')
    $toolchain="$root\.local\lean-toolchain\lean-$pin-windows\bin"
    $extra=@()
    if ($CompleteTrial) { $extra+='--tower-reload' }
    elseif ($Action -eq 'FollowUpSkill') { $extra+='--effect' }
    if ($Action -eq 'Inventory') { $extra+='--roles-available' }
    if ($NestedJumpProbe) { $extra+='--jump-pair' }
    elseif ($JumpProbe) { $extra+='--jump' }
    if ($FullCombo) { $extra+='--combo' }
    elseif ($Response -ne 'None') { $extra+='--'+$Response.ToLowerInvariant() }
    elseif ($Action -eq 'Defense') { $extra+='--defense' }
    elseif ($Action -eq 'Cruler') { $extra+='--cruler-replay' }
    if (Test-Path -LiteralPath "$toolchain\lake.exe") {
        $oldPath=$env:PATH
        Push-Location -LiteralPath "$root\Formal"
        try {
            $env:PATH="$toolchain;$oldPath"
            & lake env lean -DwarningAsError=true --run CheckTransitions.lean $sessionLog @extra
            if ($LASTEXITCODE) { throw 'Lean rejected the private transition trace.' }
        } finally {
            $env:PATH=$oldPath
            Pop-Location
        }
    } else {
        Write-Warning "Missing private Lean toolchain. Run from Formal with Lean $pin to verify this session."
        "lake env lean --run CheckTransitions.lean `"$sessionLog`" $extra"
    }
}
