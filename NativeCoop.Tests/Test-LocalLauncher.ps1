# Launch a trusted package to the title in a brand new private guest profile.
# No lobby actions, controllers, gameplay, save import, or global mount.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PackageZip,[switch]$Trial)
$ErrorActionPreference='Stop'
if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) {throw 'Close the game first.'}
if (!(Get-Process -Name steam -ErrorAction SilentlyContinue)) {throw 'Sign in to Steam first.'}
$root=(Resolve-Path -LiteralPath "$PSScriptRoot\..").ProviderPath
$zip=(Resolve-Path -LiteralPath $PackageZip).ProviderPath
if (!$zip.StartsWith("$root\dist\",[StringComparison]::OrdinalIgnoreCase) -or
    (Split-Path -Leaf $zip) -notmatch '^NativeCoop-overlay-win-x64-(small|full)\.zip$') {throw 'Use a locally built package from dist.'}
$run="$root\.local\guest launch-$([guid]::NewGuid().ToString('N'))"
$view="$run\LocalPlay"
$bin="$view\Sandfall\Binaries\Win64"
$exe="$bin\SandFall-Win64-Shipping.exe"
if (Test-Path -LiteralPath $run) {throw 'Expected a fresh test folder.'}
Expand-Archive -LiteralPath $zip -DestinationPath $run
"Private launcher fixture $run"
$mode=if ($Trial) {'trial-local join'} else {'campaign-local join'}
$launcher=Start-Process -FilePath "$run\NativeCoop.exe" -WorkingDirectory $run -ArgumentList $mode -WindowStyle Hidden -PassThru -RedirectStandardOutput "$run\out.log" -RedirectStandardError "$run\err.log"
$ready=$false
try {
    for ($i=0; $i -lt 180; $i++) {
        if ($launcher.HasExited) {
            Get-Content -LiteralPath "$run\err.log" -Tail 10 | Where-Object {$_ -notmatch '[0-9]{17}'}
            throw "Launcher exited before ready with code $($launcher.ExitCode)."
        }
        $game=Get-Process -Name SandFall-Win64-Shipping -ErrorAction SilentlyContinue | Where-Object Path -eq $exe
        if ($game -and $game.MainWindowHandle -and (Select-String -LiteralPath "$run\out.log" -SimpleMatch 'Private bridge connected.')) {
            $guest=@(Get-ChildItem -LiteralPath "$run\Campaigns" -Directory)
            if ($guest.Count -ne 1 -or $guest[0].Name -notmatch '^join-([0-9a-f]{32})$') {throw 'Expected one new guest campaign.'}
            $key=$Matches[1]
            $saved="$($guest[0].FullName)\Saved"
            $bridge="$bin\ue4ss\Mods\NativeCoop"
            if ((Get-Content -LiteralPath "$saved\NativeCoop-$key.marker" -Raw) -cne $key -or
                (Get-Content -LiteralPath "$bridge\campaign.txt" -Raw).Trim() -cne "$key join probe 0 0") {throw 'Wrong guest marker or order.'}
            $profile=@(Get-ChildItem -LiteralPath "$saved\SaveGames" -Directory | Where-Object Name -Match '^[0-9]{17}$')
            if ($profile.Count -eq 1 -and (Test-Path -LiteralPath "$($profile[0].FullName)\EnhancedInputUserSettings.sav")) {
                if (Get-ChildItem -LiteralPath $profile[0].FullName -File -Filter 'EXPEDITION_*.sav') {throw 'Unexpected guest save.'}
                $ready=$true
                'Private game ready with the guest probe, input settings and no checkpoint.'
                break
            }
        }
        Start-Sleep -Seconds 1
    }
    if (!$ready) {throw 'Timeout waiting for private guest settings.'}
} finally {
    foreach ($proc in Get-Process -Name SandFall-Win64-Shipping -ErrorAction SilentlyContinue | Where-Object Path -eq $exe) {
        if (!$proc.CloseMainWindow() -or !$proc.WaitForExit(45000)) {throw 'Private game did not exit normally.'}
    }
    if (!$launcher.WaitForExit(25000)) {throw 'Launcher did not finish cleanup.'}
    Get-Content -LiteralPath "$run\out.log" | Where-Object {$_ -match '^(Private bridge connected|Detached private Content)'}
}
if ($Trial) {
    if ($launcher.ExitCode -ne 1 -or
        !(Select-String -LiteralPath "$run\out.log" -SimpleMatch 'normal save metadata unchanged.') -or
        !(Select-String -LiteralPath "$run\err.log" -SimpleMatch 'Need one two-PC campaign room.') -or
        (Select-String -LiteralPath "$run\out.log" -SimpleMatch 'Trial comparison code')) {
        throw 'Expected unchanged metadata and no trial confirmation after a menu-only run.'
    }
    'PASS Installation and save metadata unchanged. No trial code at the menu.'
} elseif ($launcher.ExitCode -ne 0) {throw 'Private guest launcher failed.'}
if ((Test-Path -LiteralPath "$view\Sandfall\Content") -or
    !(Select-String -LiteralPath "$run\out.log" -SimpleMatch 'Detached private Content junction.')) {throw 'Private launcher cleanup failed.'}
'PASS Private guest launch and automatic detach.'
