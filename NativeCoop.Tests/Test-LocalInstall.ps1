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
$root=(Resolve-Path -LiteralPath "$PSScriptRoot\..").ProviderPath
$base="$root\.local\private-engine"
$view="$base\Play"
$runtime="$root\NativeCoop\LocalRuntime.ps1"
$engine=@{View=$view; Game=(Resolve-Path -LiteralPath $Game).ProviderPath.TrimEnd('\'); TestPair=$true}
if ($Action -eq 'Prepare') {
    if (Test-Path -LiteralPath $base) {throw 'Test tree already exists. Use Check first.'}
    New-Item -ItemType Directory -Path $base | Out-Null
    & $runtime @engine -Action Prepare -LoaderZip "$root\.local\ue.zip"
    return
}
if ($Action -eq 'Check') {
    & $runtime @engine -Action Check
    return
}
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
& $runtime @engine -Action Mount
try {
    & "$PSScriptRoot\Test-DualSteam.ps1" @options
} finally {
    & $runtime @engine -Action Unmount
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
