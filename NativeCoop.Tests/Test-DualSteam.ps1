# Local title-screen test unless an explicitly selected private campaign
# is supplied. Never reserve controllers or change Steam settings.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$View,
    [ValidateSet('Check','Run','Restore')][string]$Action='Check',
    [ValidateSet('Launcher','Game')][string]$SecondLaunch='Launcher',
    [switch]$Multiprocess,
    [switch]$Compact,
    [switch]$FirstTrial,
    [switch]$StopAtChoice,
    [switch]$JumpProbe,
    [switch]$NestedJumpProbe,
    [switch]$InventoryTest,
    [switch]$AttackTest,
    [switch]$DefenseTest,
    [switch]$Cruler,
    [switch]$FullCombo,
    [ValidateSet('None','Parry','Dodge')][string]$Response='None',
    [switch]$RecoveryTest,
    [switch]$FollowUpSkill,
    [ref]$SessionLog,
    [ValidateSet('m','p','s','f')][string]$Press='m',
    [switch]$GuestOwner,
    [switch]$RoomLobby,
    [switch]$CompleteTrial,
    [ValidateSet('None','Queue','Auto')][string]$FollowUp='None',
    [switch]$SoloLoad,
    [string]$PrivateCampaign,
    [ValidatePattern('\A[0-9]{1,4}(/[0-9]{1,4})?\z')][string]$Latency='0',
    [ValidateRange(0,1000)][int]$Jitter=0,
    [ValidateRange(0,2147483647)][int]$Seed=33,
    [ValidateSet('Host','Guest','Both')][string]$GamepadSide='Host',
    [ValidateRange(0,900)][int]$MenuTestSeconds=0,
    [ValidateRange(30,600)][int]$TimeoutSeconds=90
)
$ErrorActionPreference='Stop'
if ($Cruler -and (!$DefenseTest -or $FullCombo -or $Response -ne 'None')) {throw 'Use Cruler only on a separate defense trial.'}
if ($FullCombo -and !$DefenseTest) {throw 'FullCombo requires a defense test.'}
if ($Response -ne 'None' -and ($FullCombo -or !$DefenseTest)) {throw 'Use a timed response only on a dedicated defense test.'}
$View=(Resolve-Path -LiteralPath $View).ProviderPath.TrimEnd('\')
$meta=Get-Content -LiteralPath "$View\NativeCoop.view.json" -Raw | ConvertFrom-Json
$privateTree=$meta.kind -ceq 'NativeCoop-Dual-1'
if ((!$privateTree -and $meta.kind -cne 'NativeCoop-Steam-1') -or $meta.view -ne $View -or $meta.id -cnotmatch '^[a-f0-9]{32}$') {throw 'Bad overlay'}
$bin='Sandfall\Binaries\Win64'
$game=$meta.game
if ($privateTree) {
    if ($View -ne "$((Resolve-Path "$PSScriptRoot\..").ProviderPath)\.local\private-engine\Play" -or
        $Action -ne 'Restore' -and (!$Multiprocess -or $SecondLaunch -ne 'Game')) {throw 'Expected the private test launcher.'}
    $game=$View
}
$base=Split-Path -Parent $View
$scripts="$View\$bin\ue4ss\Mods\NativeCoop\Scripts"
$backup="$base\DualBackup"
$source="$PSScriptRoot\..\NativeCoop\Bridge"
$files=@('main.lua','battle.lua','rolls.lua','menu.lua','sync.lua','campaign.lua','probe.lua','combat_trace.lua','encounter.lua','inventory.lua','transitions.lua','jump.lua')
function Assert-TestDirectory([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Contains(']]')) {throw 'Expected a simple local folder'}
    for($d=Get-Item -LiteralPath $Path -Force;$d;$d=$d.Parent) {
        if ($d -isnot [IO.DirectoryInfo] -or $d.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link in test folder'}
    }
}
function Assert-TestClosed {
    if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) {
        throw 'Close both games normally before changing the private bridge.'
    }
}
function Copy-TestScript([string]$From,[string]$To) {
    if ((Get-Item -LiteralPath $From).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Linked source'}
    $tmp="$To-$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::Copy($From,$tmp)
    [IO.File]::Move($tmp,$To,$true)
    if ((Get-FileHash -LiteralPath $From).Hash -ne (Get-FileHash -LiteralPath $To).Hash) {throw 'Script copy mismatch'}
}
function Restore-TestScripts {
    Assert-TestClosed
    Assert-TestDirectory $backup
    if ([IO.File]::ReadAllText("$backup\view.txt") -cne $meta.id) {throw 'Wrong backup'}
    foreach ($file in $files) {
        $stem=[IO.Path]::GetFileNameWithoutExtension($file)
        if ($file -in 'rolls.lua','encounter.lua','inventory.lua','transitions.lua','jump.lua' -and (Test-Path -LiteralPath "$backup\absent-$stem.txt")) {
            # Older overlays lack some scripts. Archive only the staged copy.
            if (Test-Path -LiteralPath "$scripts\$file") {
                $item=Get-Item -LiteralPath "$scripts\$file"
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    (Get-FileHash -LiteralPath $item.FullName).Hash -cne [IO.File]::ReadAllText("$backup\absent-$stem.txt")) {
                    throw "Unexpected change to test script $file. Inspect the backup before restoring."
                }
                [IO.File]::Move($item.FullName,"$backup\staged-$file")
            }
        } else {Copy-TestScript "$backup\$file" "$scripts\$file"}
    }
    [IO.Directory]::Move($backup,"$base\DualBackup-$([guid]::NewGuid().ToString('N'))")
    'Restored and verified the original private bridge.'
}
Assert-TestDirectory $scripts
Assert-TestClosed
if ($Action -eq 'Restore') {Restore-TestScripts; return}
if ($PrivateCampaign -and $MenuTestSeconds) {throw 'Choose a menu test or a private campaign.'}
if ($FirstTrial -and (!$PrivateCampaign -or $Action -ne 'Run')) {throw 'FirstTrial requires a private campaign run.'}
if ($StopAtChoice -and !$FirstTrial) {throw 'StopAtChoice needs FirstTrial.'}
if ($JumpProbe -and (!$privateTree -or !$StopAtChoice)) {throw 'JumpProbe requires an isolated first choice.'}
if ($NestedJumpProbe -and !$JumpProbe) {throw 'NestedJumpProbe requires JumpProbe.'}
if ($AttackTest -and (!$privateTree -or !$FirstTrial -or $StopAtChoice)) {throw 'Attack test requires a private first trial.'}
$timedSkill=$RecoveryTest -or $FollowUpSkill
if ($timedSkill -and (!$AttackTest -or ($RecoveryTest -and $FollowUpSkill))) {throw 'Select one skill in a private attack test.'}
if (!$RecoveryTest -and $FollowUp -ne 'None') {throw 'Forced follow-up requires a private Recovery test.'}
if ($DefenseTest -and (!$privateTree -or !$FirstTrial -or $AttackTest -or $StopAtChoice)) {throw 'Defense test requires a separate private first trial.'}
if ($CompleteTrial -and (!$RoomLobby -or $Press -ne 'p' -or $FollowUp -ne 'None')) {throw 'Expected the private room Perfect fixture.'}
if ($RoomLobby -and (!$FollowUpSkill -or !$GuestOwner)) {throw 'RoomLobby requires the guest Follow Up fixture.'}
if (!$timedSkill -and ($Press -ne 'm' -or ($GuestOwner -and !$DefenseTest))) {throw 'Select a timed skill or a defense owner.'}
if ($InventoryTest -and (!$privateTree -or !$PrivateCampaign -or $FirstTrial -or $SoloLoad -or $Action -ne 'Run')) {
    throw 'Inventory test requires a separate private campaign run.'
}
if ($SoloLoad -and (!$privateTree -or !$PrivateCampaign -or $FirstTrial -or $Action -ne 'Run')) {throw 'Solo requires a separate private load.'}
if (!$PrivateCampaign -and ($Latency -ne '0' -or $Jitter -or $Seed -ne 33)) {throw 'Network simulation requires a private campaign.'}
$times=$Latency.Split('/')
$down=[int]$times[0]
if ($times.Count -eq 1) {
    $down=$down -shr 1
    $up=[int]$times[0]-$down
} else { $up=[int]$times[1] }
if ($down -gt 1000 -or $up -gt 1000 -or $Jitter -gt [Math]::Min($down,$up)) {
    throw 'Use at most 1000 ms per direction and jitter no greater than either delay.'
}
if (!('DualWindows' -as [type])) {Add-Type -Path "$PSScriptRoot\DualWindows.cs"}
$work=[DualWindows]::WorkArea()
$left=[DualWindows]::Half($work,$true)
$right=[DualWindows]::Half($work,$false)
if ($Compact) {
    $left=[DualWindows]::Compact($left,$true)
    $right=[DualWindows]::Compact($right,$false)
}
$leftPad=$GamepadSide -ne 'Guest'
$rightPad=$GamepadSide -ne 'Host'
$devices=foreach ($isPad in $leftPad,$rightPad) {if ($isPad) {'Controller'} else {'Keyboard / free cursor'}}
"Host (left) $left / $($devices[0])"
"Guest (right) $right / $($devices[1])"
if ($SecondLaunch -eq 'Game' -and !(Get-Command Start-Process).Parameters.ContainsKey('Environment')) {
    throw 'Use PowerShell 7.4 or later for the direct second launch.'
}
if (Test-Path -LiteralPath $backup) {throw 'Restore previous test first'}
foreach ($file in $files) {
    if (!(Test-Path -LiteralPath "$source\$file" -PathType Leaf)) {throw "Missing source script $file"}
    if ($file -notin 'rolls.lua','encounter.lua','inventory.lua','transitions.lua','jump.lua' -and !(Test-Path -LiteralPath "$scripts\$file" -PathType Leaf)) {
        throw "Missing installed script $file"
    }
}
if ($privateTree) {
    $content=Get-Item -LiteralPath "$View\Sandfall\Content"
    if ($content.LinkType -ne 'Junction' -or $content.LinkTarget -ne "$($meta.game)\Sandfall\Content") {throw 'Missing private content junction.'}
} elseif (!(Test-Path -LiteralPath "$game\$bin\ue4ss\NativeCoop-$($meta.id).view") -or
    !(Test-Path -LiteralPath "$game\Sandfall\Content\Paks\~mods\NativeCoop-$($meta.id).view")) {throw 'Mount this Play view first'}
$steam=(Get-Process -Name steam | Select-Object -First 1).Path
if (!$steam -or !(Test-Path -LiteralPath "$($meta.game)\Expedition33_Steam.exe")) {throw 'Expected a running Steam client and the registered installation'}
$code=[IO.File]::ReadAllText("$source\main.lua")
$config='local Config = require("bridge_config")'
$call='local ok, err=pcall(Menu.draw,world,controller,mapName=="Level_MainMenu",tick,Battle.hint)'
if (!$code.Contains($config) -or !$code.Contains($call)) {throw 'Review changed entry point'}
$code=$code.Replace($config,'').Replace($call,$call+"`n"+@'
        if ok and err and mapName=="Level_MainMenu" and tick%10==0 then
            local f=io.open(folder.."title.txt","wb")
            if f then f:write(Config.id) f:close() end
        end
'@)
if ($FirstTrial -or $InventoryTest) {
    $trialFile=if ($InventoryTest) {'InventoryTrial.lua'} else {'TowerTrial.lua'}
    $trial=[IO.File]::ReadAllText("$PSScriptRoot\$trialFile")
    $code=$trial+"`n"+$code
    $point='Entry=Entry or require("encounter")'
    if (!$code.Contains($point)) {throw 'Review changed encounter entry point'}
    $attach=if ($Cruler) {'firstTrial(Config,Entry,true)'} else {'firstTrial(Config,Entry)'}
    if ($JumpProbe) {
        $jump=[IO.File]::ReadAllText("$source\jump.lua")
        $probe=[IO.File]::ReadAllText("$PSScriptRoot\JumpTrial.lua")
        $code="local jumpGate=(function()`n$jump`nend)()`n$probe`n$code"
        $attach+=' jumpTrial(Config,Entry,jumpGate,'+$NestedJumpProbe.ToString().ToLowerInvariant()+')'
    }
    if ($AttackTest) {
        $code=[IO.File]::ReadAllText("$PSScriptRoot\AttackTrial.lua")+"`n"+$code
        $skill=if ($FollowUpSkill) {'"FollowUp"'} elseif ($RecoveryTest) {'"PerfectRecovery"'} else {'nil'}
        $attach+=' attackTrial(Config,Entry,'+$skill+',"'+$Press.ToLowerInvariant()+'",'+$GuestOwner.ToString().ToLowerInvariant()+',"'+$FollowUp.ToLowerInvariant()+'",'+$CompleteTrial.ToString().ToLowerInvariant()+')'
    }
    if ($CompleteTrial) {
        if (!$code.Contains('local function requestReload()')) { throw 'Review the host reload guard.' }
        $code=[IO.File]::ReadAllText("$PSScriptRoot\CompleteTrial.lua")+"`n"+$code
        $code=[IO.File]::ReadAllText("$PSScriptRoot\DefenseTrial.lua")+"`n"+$code
        $attach+=' completeTrial(Config,Entry,requestReload,defenseTrial(Config,Entry,Battle,"p",true))'
    }
    if ($DefenseTest) {
        $code=[IO.File]::ReadAllText("$PSScriptRoot\DefenseTrial.lua")+"`n"+$code
        $move=if ($Cruler) {'"j"'} elseif ($Response -eq 'Parry') {'"p"'} elseif ($Response -eq 'Dodge') {'"d"'} else {'nil'}
        $attach+=' defenseTrial(Config,Entry,Battle,'+$move+')'
    }
    $code=$code.Replace($point,'if not Entry then Entry=require("encounter") '+$attach+' end')
    if ($InventoryTest -or $AttackTest -or $DefenseTest -or $JumpProbe) {
        $anchor='local Campaign = require("campaign")'
        if (!$code.Contains($anchor)) {throw 'Review changed campaign entry point'}
        $code=$code.Replace($anchor,$anchor+"`n"+@'
-- Stagger the two expensive map loads on a single GPU. Keep the real
-- isolation, readiness, transfer and post-load checks in Campaign.poll.
if Config.role=="join" then
    local original,untilTime=Campaign.poll
    Campaign.poll=function(current,gi)
        if current and current.page=="campaignjoin" then
            local f=io.open(Config.folder.."campaign.txt","rb")
            if f then
                local line=f:read(128)
                f:close()
                if line==Config.id.." join load 1 0\n" then
                    untilTime=untilTime or os.time()+15
                    if os.time()<untilTime then return end
                end
            end
        end
        return original(current,gi)
    end
end
'@)
    }
}
$wrapper=[IO.File]::ReadAllText("$PSScriptRoot\DualMenu.lua").Replace('-- BRIDGE_BODY',$code)
$wrapper=$wrapper.Replace('HOST_KEYS',(!$leftPad).ToString().ToLowerInvariant()).Replace('GUEST_KEYS',(!$rightPad).ToString().ToLowerInvariant())
$wrapper=$wrapper.Replace('TEST_MENU',(!$PrivateCampaign -and $MenuTestSeconds -gt 0).ToString().ToLowerInvariant())
$profiles=@()
$driver=$null
if ($PrivateCampaign -and $Action -eq 'Run') {
    if (!$Multiprocess -or $SecondLaunch -ne 'Game') { throw 'Use -SecondLaunch Game -Multiprocess for live tests.' }
    $previous=(Resolve-Path -LiteralPath $PrivateCampaign).ProviderPath
    Assert-TestDirectory $previous
    if ((Split-Path -Leaf $previous) -cnotmatch '^host-[a-f0-9]{32}$' -or
        (Split-Path -Leaf (Split-Path -Parent $previous)) -cne 'Campaigns') {throw 'Expected a private host campaign'}
    $dll=(Resolve-Path -LiteralPath "$PSScriptRoot\bin\Release\net10.0\NativeCoop.Tests.dll").ProviderPath
    $session="$base\DualRuns\session-$([guid]::NewGuid().ToString('N'))"
    [IO.Directory]::CreateDirectory($session) | Out-Null
    Assert-TestDirectory $session
    $mode=if ($SoloLoad) {'--dual-solo'} else {'--dual-live'}
    $driver=Start-Process -FilePath (Get-Command dotnet -CommandType Application | Select-Object -First 1).Source -WindowStyle Hidden -PassThru `
        -ArgumentList ('"'+$dll+'" '+$mode+' "'+$session+'" "'+$previous+'" --latency '+$Latency+' --jitter '+$Jitter+' --seed '+$Seed) `
        -RedirectStandardOutput "$base\DualRuns\$([IO.Path]::GetFileName($session)).log" `
        -RedirectStandardError "$base\DualRuns\$([IO.Path]::GetFileName($session)).err"
    for($attempt=0;$attempt -lt 120 -and !$driver.HasExited -and !(Test-Path "$session\prepared");$attempt++) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path "$session\prepared")) {throw "Dual session setup failed. See $session.err"}
    $pair=[IO.File]::ReadAllText("$session\prepared")
    if ($pair -cnotmatch '^[a-f0-9]{32} [a-f0-9]{32}$') {throw 'Bad test IDs'}
    "Two private copies under $session"
    if ($SessionLog) { $SessionLog.Value="$session.log" }
}
foreach ($role in 'host','join') {
    $key=[guid]::NewGuid().ToString('N')
    $dir="$base\DualRuns\$role-$key"
    $mail="$dir\Bridge"
    if ($driver) {
        $key=$pair.Split(' ')[$profiles.Count]
        $dir="$session\$role-$key"
        $mail="$session\$role-mail"
        Assert-TestDirectory $dir
        Assert-TestDirectory $mail
        if (!$CompleteTrial) {
            [IO.File]::WriteAllText("$mail\combat-control.txt","$key auto passives`nstats.TryParryHitFromCharacter`ndamage.GetCriticalRollToBeat`ndamage.RollCriticalHit`n")
        }
    }
    $tag=if ($role -eq 'host') {'HOST'} else {'GUEST'}
    $wrapper=$wrapper.Replace($tag+'_ID',$key).Replace($tag+'_MAIL',$mail)
    $profiles+=[pscustomobject]@{Id=$key; Role=$role; Dir=$dir; Mail=$mail; Pid=0; Device=$devices[$profiles.Count]}
}
if ($Action -eq 'Check') { 'Ready for two private profiles. No files changed.'; return }
$started=[datetime]::UtcNow
function Publish-TestMenu {
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    foreach ($p in $profiles) {
        $page=if ($p.Role -eq 'host') {'players'} else {'guests'}
        $note="Local test $($p.Role) / $($p.Device)"
        $choice="$($p.Mail)\choice.txt"
        if ($MenuTestSeconds -and (Test-Path -LiteralPath $choice)) {
            try {
                $line=[IO.File]::ReadAllText($choice)
                if ($line -cmatch "^\d+ $($p.Id) 1 $page (names|test|slots|back)\s*$") {
                    $note+=" / Received $($Matches[1])"
                }
            } catch [IO.IOException] {} # The game is replacing the choice.
        }
        [IO.File]::WriteAllText("$($p.Mail)\lobby.txt","$now $($p.Id) 0 $page $($p.Role) $note`n")
    }
}
function Get-TestProcess($p) {
    $processes=@(Get-CimInstance Win32_Process -Filter "Name='SandFall-Win64-Shipping.exe'" | Where-Object {
        $_.CreationDate.ToUniversalTime() -ge $started -and $_.ExecutablePath -eq "$game\$bin\SandFall-Win64-Shipping.exe" -and
        $_.CommandLine -and $_.CommandLine.Contains($p.Dir,[StringComparison]::OrdinalIgnoreCase)
    })
    if ($processes.Count -eq 1) {return Get-Process -Id $processes[0].ProcessId -ErrorAction SilentlyContinue}
}
$navigation=[DualWindows+Navigation]::new()
function Update-TestInput([bool]$Interactive) {
    if (!$script:keyboardProcess -or $script:keyboardProcess.HasExited) {return}
    $count=if (!$Interactive) {0} elseif ($leftPad) {3} else {4}
    $p=$profiles[[int]$leftPad]
    $action=$navigation.Poll($script:keyboardProcess.MainWindowHandle,$p.Pid,$count)
    if ($action) {
        [IO.File]::WriteAllText("$($p.Mail)\navigate.txt","$($p.Id) $action`n")
        "$($p.Role) menu $action"
    }
}
function Set-TestLayout {
    $windows=foreach ($p in $profiles) {
        $proc=Get-TestProcess $p
        if (!$proc -or $proc.Id -ne $p.Pid -or $proc.MainWindowTitle -eq 'Fatal Error!') {throw 'Lost test window.'}
        $proc
    }
    for ($attempt=0; $attempt -lt 25; $attempt++) {
        $placed=$true
        foreach ($i in 0,1) {
            $process=$windows[$i]
            $process.Refresh()
            $bounds=if ($i -eq 0) {$left} else {$right}
            if (![DualWindows]::Place($process.MainWindowHandle,$process.Id,$bounds)) {$placed=$false}
        }
        if ($placed) {break}
        Publish-TestMenu
        Start-Sleep -Milliseconds 150
    }
    if (!$placed) {throw 'The games did not accept the requested side-by-side window bounds.'}
    $script:testWindows=@($windows[0].MainWindowHandle,$windows[1].MainWindowHandle)
    'PASS Verified both outer window rectangles.'
    if ($GamepadSide -ne 'Both') {
        $keyboard=$windows[[int]$leftPad]
        $script:keyboardProcess=$keyboard
        if (![DualWindows]::Focus($keyboard.MainWindowHandle,$keyboard.Id)) {
            Write-Warning 'Click the keyboard and mouse window once to give it focus.'
        }
    }
}
function Wait-TestTitle($p) {
    $end=[datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Publish-TestMenu
        Start-Sleep -Milliseconds 500
        $proc=Get-TestProcess $p
        if ($proc -and $p.Pid -eq 0) { $p.Pid=$proc.Id; "$($p.Role) started, PID $($p.Pid)." }
        if ($proc -and $proc.MainWindowTitle -eq 'Fatal Error!') {throw "$($p.Role) reported Fatal Error before the menu."}
        if (!$proc -and $p.Pid) {throw "$($p.Role) exited before reaching the menu."}
        if ($proc -and [IO.File]::Exists("$($p.Mail)\title.txt") -and
            [IO.File]::ReadAllText("$($p.Mail)\title.txt") -ceq $p.Id) {
            "$($p.Role) private profile and native title entries confirmed."
            return
        }
    } while ([datetime]::UtcNow -lt $end)
    throw "$($p.Role) did not report an isolated title screen. Check Steam prompts and the UE4SS log."
}
[IO.Directory]::CreateDirectory("$base\DualRuns") | Out-Null
Assert-TestDirectory "$base\DualRuns"
foreach ($p in $profiles) {
    if ($driver) {continue}
    if (Test-Path -LiteralPath $p.Dir) {throw 'Private directory already exists'}
    [IO.Directory]::CreateDirectory("$($p.Dir)\Saved") | Out-Null
    [IO.Directory]::CreateDirectory($p.Mail) | Out-Null
    [IO.File]::WriteAllText("$($p.Dir)\Saved\NativeCoop-$($p.Id).marker",$p.Id)
}
foreach ($p in $profiles) {
    if ($p.Device -eq 'Controller' -and !$DefenseTest -and !$JumpProbe) {continue}
    # Only newly prepared, private profiles. Never edit an existing INI.
    Assert-TestDirectory "$($p.Dir)\Saved"
    $config=New-Item -ItemType Directory -Path "$($p.Dir)\Saved\Config\Windows"
    Assert-TestDirectory $config.FullName
    if ($DefenseTest -or $JumpProbe) {
        $render=@'
[SystemSettings]
t.MaxFPS=30
r.ScreenPercentage=45
r.Streaming.PoolSize=768
r.Streaming.MipBias=2
r.ShadowQuality=0
r.ReflectionMethod=0
r.DynamicGlobalIlluminationMethod=0
'@
        New-Item -ItemType File -Path (Join-Path $config.FullName 'Engine.ini') -Value $render | Out-Null
    }
    if ($p.Device -eq 'Controller') {continue}
    $inputFile=Join-Path $config.FullName 'Input.ini'
    $ini="[/Script/Engine.InputSettings]`r`nbCaptureMouseOnLaunch=False`r`nDefaultViewportMouseLockMode=DoNotLock`r`nDefaultViewportMouseCaptureMode=NoCapture`r`n"
    New-Item -ItemType File -Path $inputFile -Value $ini | Out-Null
}
New-Item -ItemType Directory -Path $backup | Out-Null
foreach ($file in $files) {
    if ($file -in 'rolls.lua','encounter.lua','inventory.lua','transitions.lua','jump.lua' -and !(Test-Path -LiteralPath "$scripts\$file")) {
        $stem=[IO.Path]::GetFileNameWithoutExtension($file)
        [IO.File]::WriteAllText("$backup\absent-$stem.txt",(Get-FileHash -LiteralPath "$source\$file").Hash)
    } else {Copy-TestScript "$scripts\$file" "$backup\$file"}
}
[IO.File]::WriteAllText("$backup\view.txt",$meta.id)
[IO.File]::WriteAllText("$backup\test.lua",$wrapper)
try {
    foreach ($file in $files) {
        $from=if($file -eq 'main.lua') {"$backup\test.lua"} else {"$source\$file"}
        Copy-TestScript $from "$scripts\$file"
    }
    Publish-TestMenu
    $flags='-nosplash -nosound'
    if ($InventoryTest -or $AttackTest) { $flags+=' -ini:Engine:[ConsoleVariables]:t.MaxFPS=30 -ini:Engine:[ConsoleVariables]:r.ScreenPercentage=55' }
    if ($Multiprocess) { $flags += ' -multiprocess' }
    $args1='-UserDir="'+$profiles[0].Dir+'" '+[DualWindows]::Options($left,$leftPad)+' '+$flags
    if ($privateTree) {
        [IO.File]::WriteAllText("$($profiles[0].Dir)\steam_appid.txt",'1903340',[Text.Encoding]::ASCII)
        $parent=Start-Process -FilePath "$game\$bin\SandFall-Win64-Shipping.exe" -WorkingDirectory $profiles[0].Dir -Environment @{SteamAppId='1903340';SteamGameId='1903340'} -ArgumentList $args1 -WindowStyle Normal -PassThru
        if ($parent.WaitForExit(3000)) {throw "Private Steam host exited with code $($parent.ExitCode)."}
    } else {
        Start-Process -FilePath $steam -ArgumentList ('-applaunch 1903340 '+$args1) -WindowStyle Hidden
    }
    Wait-TestTitle $profiles[0]
    $args2='-UserDir="'+$profiles[1].Dir+'" '+[DualWindows]::Options($right,$rightPad)+' '+$flags
    $second=if ($SecondLaunch -eq 'Game') {"$game\$bin\SandFall-Win64-Shipping.exe"} else {"$game\Expedition33_Steam.exe"}
    $guestOptions=@{WorkingDirectory=(Split-Path -Parent $second)}
    if ($SecondLaunch -eq 'Game') {
        # Local Steamworks development context, using this installed game's
        # actual ID. Never write to the Steam installation or change the
        # parent environment. Both processes use the signed-in Steam client.
        $guestOptions.WorkingDirectory=$profiles[1].Dir
        $guestOptions.Environment=@{SteamAppId='1903340'; SteamGameId='1903340'}
        [IO.File]::WriteAllText("$($profiles[1].Dir)\steam_appid.txt",'1903340',[Text.Encoding]::ASCII)
    }
    $child=Start-Process -FilePath $second @guestOptions -ArgumentList $args2 -WindowStyle Normal -PassThru
    if ($child.WaitForExit(3000)) { "Second $SecondLaunch process exited with code $($child.ExitCode)." }
    Wait-TestTitle $profiles[1]
    if ($profiles[0].Pid -eq $profiles[1].Pid) {throw 'Reused process'}
    Set-TestLayout
    $both=[datetime]::UtcNow
    $settle=if ($InventoryTest -or $AttackTest -or $DefenseTest -or $JumpProbe) {20} else {6}
    1..$settle | ForEach-Object { Publish-TestMenu; Start-Sleep -Milliseconds 500 }
    foreach ($p in $profiles) {
        $proc=Get-TestProcess $p
        if (!$proc -or $proc.Id -ne $p.Pid -or [IO.File]::GetLastWriteTimeUtc("$($p.Mail)\title.txt") -le $both -or
            [IO.File]::GetLastWriteTimeUtc("$($p.Mail)\state.txt") -le $both) {throw 'No simultaneous heartbeat'}
    }
    'PASS Two live title screens with independent profiles and bridge heartbeats.'
    if ($MenuTestSeconds) {
        $until=[datetime]::UtcNow.AddSeconds($MenuTestSeconds)
        "Menu test until $until UTC. Select Player Names using one device at a time."
        $heartbeat=[datetime]::MinValue
        while ([datetime]::UtcNow -lt $until) {
            if ([datetime]::UtcNow -ge $heartbeat) {
                if ((Test-Path -LiteralPath "$backup\stop-test") -or
                    @(Get-Process -Id $profiles.Pid -ErrorAction SilentlyContinue).Count -ne 2) {break}
                Publish-TestMenu
                $heartbeat=[datetime]::UtcNow.AddMilliseconds(500)
            }
            Update-TestInput $true
            Start-Sleep -Milliseconds 12
        }
    }
    if ($driver) {
        $play=if ($CompleteTrial) {'room-full'} elseif ($RoomLobby) {'room-guest'} elseif ($InventoryTest) {'inventory'} elseif ($Cruler) {if ($GuestOwner) {'cruler-guest'} else {'cruler'}} elseif ($DefenseTest) {if ($GuestOwner) {'defense-guest'} else {'defense-host'}} elseif ($GuestOwner) {'guest-owner'} else {'start'}
        [IO.File]::WriteAllText("$session\play",$play)
        $repairs=@(0,0)
        $choiceLimit=[datetime]::UtcNow.AddSeconds($TimeoutSeconds)
        $matched=$false
        while (!$driver.HasExited -and !(Test-Path -LiteralPath "$session\stop")) {
            for ($j=0; $j -lt 20; $j++) {
                Update-TestInput $false
                Start-Sleep -Milliseconds 75
            }
            $pairProcesses=@(Get-Process -Id $profiles.Pid -ErrorAction SilentlyContinue)
            $crashed=$pairProcesses.MainWindowTitle -match 'Fatal Error!|UE-Sandfall Game has crashed'
            if ($pairProcesses.Count -ne 2 -or $crashed) {
                foreach ($p in $profiles) {
                    if ($p.Pid -notin $pairProcesses.Id) {Write-Warning "$($p.Role) exited during the private test."}
                    $proc=$pairProcesses | Where-Object Id -eq $p.Pid
                    if ($proc.MainWindowTitle -match 'Fatal Error!|UE-Sandfall Game has crashed') {
                        try { $category=[DualWindows]::CrashCategory($proc.MainWindowHandle,$p.Pid) }
                        catch { $category='Error window already closed' }
                        Write-Warning "$($p.Role) reported a crash during the private test. $category."
                    }
                }
                if ($child.HasExited) {Write-Warning "Second launch exit code $($child.ExitCode)."}
                if ($privateTree -and $parent.HasExited) {Write-Warning "First launch exit code $($parent.ExitCode)."}
                if ($crashed) {throw 'Game reported a crash during the private test.'}
                if ($child.HasExited -and $child.ExitCode -ne 0) {throw 'Guest exited abnormally during the private test.'}
                break
            }
            if ($InventoryTest) {
                $reports=@(foreach ($p in $profiles) {
                    $path="$($p.Mail)\inventory.txt"
                    if (Test-Path -LiteralPath $path) {Get-Content -LiteralPath $path -Tail 1}
                })
                if ($reports -match '^FAIL') {throw "Inventory check failed. $reports"}
                if ($reports.Count -eq 2 -and @($reports -match '^PASS ').Count -eq 2) {
                    if ($reports[0] -cne $reports[1]) {throw 'Inventory results differ.'}
                    $reports[0]
                    $matched=$true
                    break
                }
                if ([datetime]::UtcNow -gt $choiceLimit) {throw "Inventory test timed out. $reports"}
            }
            if ($CompleteTrial) {
                $log=Get-Content -LiteralPath "$session.log" -Tail 400
                if ($log -match '\b(conflict|scriptError)\b') {throw 'Full trial conflict. Check both bridge logs.'}
                foreach ($p in $profiles) {
                    foreach ($name in 'attack.txt','trial-drive.txt','defense.txt') {
                        $path="$($p.Mail)\$name"
                        if ((Test-Path -LiteralPath $path) -and (Get-Content -LiteralPath $path) -match '^(FAIL|probe error)') {
                            throw "Trial stopped on $($p.Role). See $name."
                        }
                    }
                }
                $grant="$session\host-mail\trial-drive.txt"
                if ((Test-Path -LiteralPath $grant) -and (Get-Content -LiteralPath $grant -Tail 1) -ceq 'PASS fresh exploration grant' -and
                    ($log -match 'campaignhost \w+ / campaignjoin \w+' | Select-Object -Last 1) -match 'campaignhost live / campaignjoin live') {
                    $matched=$true
                    'Both games are live after a host reload. Checking the final reports after shutdown.'
                    break
                }
                if ([datetime]::UtcNow -gt $choiceLimit) {throw 'Full trial deadline exceeded.'}
            }
            elseif ($AttackTest) {
                $log=Get-Content -LiteralPath "$session.log" -Tail 400
                if ($log -match '\b(conflict|scriptError)\b') {throw 'Private attack conflict.'}
                foreach ($p in $profiles) {
                    $path="$($p.Mail)\attack.txt"
                    if ((Test-Path -LiteralPath $path) -and (Get-Content -LiteralPath $path) -match '^(FAIL|probe error)') {
                        throw "Attack stopped on $($p.Role). See the private attack log."
                    }
                }
                $attack=if ($FollowUpSkill) {'5\.FollowUp'} elseif ($RecoveryTest) {'5\.PerfectRecovery'} else {'1\.Attack'}
                $commit='script 4 v pick\.Level_Side_CleasTower@1\.1\.1\.\d+\.'+$attack+'\.\d+'
                $seat=if ($GuestOwner) {2} else {1}
                $grade='script 5 v grade\.Level_Side_CleasTower@1\.1\.1\.\d+\.\d+\.'+$seat+'\.1\.'+$Press+'0\b'
                $turnTwo=$log -match 'Matched choice Level_Side_CleasTower@1 encounter 1 turn 2 '
                if ($FollowUp -ne 'None') {
                    $forced='script 6 v forced\.Level_Side_CleasTower@1\.1\.2\.7\.'
                    $forced+=if ($FollowUp -eq 'Auto') {'[pe]\.\d+'} else {'skill\.BP_Battle_SkillScript_PerfectRecovery_C\.'}
                    if ($turnTwo) {throw 'Expected forced action, saw an ordinary choice.'}
                    $turnTwo=$log -match "Host .* $forced" -and $log -match "Guest .* $forced" -and
                        @($profiles | Where-Object {(Get-Content "$($_.Mail)\attack.txt" -Tail 1) -cmatch '^executed once '}).Count -eq 2
                    if ($FollowUp -eq 'Auto') {
                        $turnTwo=$turnTwo -and $log -match 'Matched choice Level_Side_CleasTower@1 encounter 1 turn 3 '
                    }
                }
                if ($log -match "Host .* $commit" -and $log -match "Guest .* $commit" -and
                    (!$timedSkill -or ($log -match "Host .* $grade" -and $log -match "Guest .* $grade")) -and
                    $turnTwo -and
                    ($log -match 'campaignhost \w+ / campaignjoin \w+' | Select-Object -Last 1) -match 'campaignhost live / campaignjoin live') {
                    $matched=$true
                    'PASS Both games verified the host attack and reached turn two.'
                    break
                }
                if ([datetime]::UtcNow -gt $choiceLimit) {throw 'No agreed second choice before deadline.'}
            }
            if ($DefenseTest) {
                $log=Get-Content -LiteralPath "$session.log" -Tail 400
                if ($log -match '\b(conflict|scriptError)\b|campaign(host|join) missed') {throw 'Defense trial conflict or missed opening.'}
                foreach ($p in $profiles) {
                    $path="$($p.Mail)\defense.txt"
                    if ((Test-Path -LiteralPath $path) -and (Get-Content -LiteralPath $path) -match '^FAIL') {
                        throw "Defense stopped on $($p.Role). Check defense.txt."
                    }
                }
                $seat=if ($GuestOwner) {2} else {1}
                if ($Cruler) {
                    $counter=' script \d+ v jump\.Level_Side_CleasTower@1\.1\.\d+\.\d+\.\d+\.'+$seat+'\.1\.\d+-\d+'
                    if ($log -match " Host .+$counter" -and $log -match " Guest .+$counter") {
                        $matched=$true
                        'PASS Both games verified the Cruler group jump.'
                        break
                    }
                    if ($log -match ' BP_EnemyBattle_Cruler_C\.\S+ Seq\.SEQ_Cruler(Combo2Hit|_ApplyShield) ') {throw 'Cruler chose a different native move.'}
                    if ([datetime]::UtcNow -gt $choiceLimit) {throw 'No verified Cruler jump before deadline.'}
                    continue
                }
                $hit=' \d+ BP_EnemyBattle_\S+ \S+ \d+ s'+$seat+' a h\d+'
                if ($Response -ne 'None') {
                    $kind=if ($Response -eq 'Parry') {'p'} else {'d'}
                    $hit=' \d+ BP_EnemyBattle_Luster_C\.\S+ Seq\.\S+ 0 s'+$seat+' a '+$kind+'\d+ \w+ hits 0 '
                    if ($log -match ' receipt 1 p ' -and !($log -match " Host$hit" -and $log -match " Guest$hit")) {
                        throw "The requested $Response was not observed in both games before damage."
                    }
                }
                $count=1
                if ($FullCombo) {
                    $first=$log -match ' Host \d+ BP_EnemyBattle_\S+ Seq\.\S+ 0 s\d a - \w+ hits 0 ' | Select-Object -First 1
                    if ($first -match ' Seq\.SEQ_LusterMeleeCombo_Simple ') { $count=2 }
                    elseif (!$first -or $first -match ' Seq\.SEQ_(LusterMeleeCombo|EnemyAttack5_CloseSide_Luster_1) ') { $count=3 }
                    else {throw 'Unrecognized first enemy combo. Review both defense logs.'}
                }
                $lastPhase=@($log -match 'campaignhost \w+ / campaignjoin \w+') | Select-Object -Last 1
                if ($log -match " Host$hit" -and $log -match " Guest$hit" -and
                    $log -match "Verified hit $count in Level_Side_CleasTower@1 encounter 1," -and
                    $lastPhase -match 'campaignhost live / campaignjoin live') {
                    $matched=$true
                    if ($Response -ne 'None') {"PASS Both games observed the P$seat $Response before the next contact."}
                    "PASS Reciprocal enemy impacts through hit $count for P$seat."
                    break
                }
                if ([datetime]::UtcNow -gt $choiceLimit) {throw 'No matching enemy hit receipts before deadline.'}
            }
            if ($StopAtChoice) {
                $log=Get-Content -LiteralPath "$session.log" -Tail 100
                if ($log -match '\b(conflict|scriptError)\b') {throw 'Private trial conflict.'}
                if ($JumpProbe) {
                    $ready=0
                    foreach ($p in $profiles) {
                        $file="$($p.Mail)\jump.txt"
                        if (!(Test-Path -LiteralPath $file)) {continue}
                        $events=Get-Content -LiteralPath $file
                        if ($events -match '^FAIL') {throw "Jump interception failed on $($p.Role). See jump.txt."}
                        if ($NestedJumpProbe -and $events -contains 'PASS expired without counter' -and
                            (($events -contains 'request nested') -ne ($p.Role -eq 'join'))) {
                            throw "The private $($p.Role) did not take the expected nested jump branch."
                        }
                        if (($events -join '|') -match '^begin\|held at sound\|(request nested\|nested held\|)?(nested held\|)?confirmed opening\|manual held\|awaiting expiry\|PASS expired without counter$') {$ready++}
                    }
                    if ([datetime]::UtcNow -gt $choiceLimit) {throw 'Missing native jump evidence.'}
                }
                $lastPhase=@($log -match 'campaignhost \w+ / campaignjoin \w+') | Select-Object -Last 1
                if ((!$JumpProbe -or $ready -eq 2) -and $log -match 'Matched choice Level_Side_CleasTower@1 encounter 1 turn 1 ' -and
                    $lastPhase -match 'campaignhost live / campaignjoin live') {
                    $matched=$true
                    if ($JumpProbe) {'PASS Both native jump flags held before the manual attempts and expired without damage.'}
                    'PASS Both private games reached a matching first choice.'
                    break
                }
                if ([datetime]::UtcNow -gt $choiceLimit) {throw 'No agreed first choice before deadline.'}
            }
            # Recheck independently of the title probe. Never overwrite live lobby mail.
            foreach ($i in 0,1) {
                $p=$profiles[$i]
                $bounds=if ($i -eq 0) {$left} else {$right}
                if ([DualWindows]::Repair($script:testWindows[$i],$p.Pid,$bounds)) {
                    if (++$repairs[$i] -gt 5) {throw "$($p.Role) could not keep the requested window bounds."}
                    "Reapplying $($p.Role) window bounds $bounds."
                } else {
                    if ($repairs[$i]) {"Rechecked $($p.Role) window bounds."}
                    $repairs[$i]=0
                }
            }
        }
        if ($driver.HasExited -and $driver.ExitCode -ne 0) {throw "Dual session ended. See $session.err"}
        if ($SoloLoad) {
            $done=Get-Content -LiteralPath "$session.log" -Tail 1
            if (!$driver.HasExited -or $done -cne 'PASS Isolated solo load, verified backup and new host continuation.') {throw 'Private solo test incomplete.'}
            $done
        }
        if ($StopAtChoice -and !$matched) {throw 'Incomplete trial.'}
        if ($InventoryTest -and !$matched) {throw 'Incomplete inventory test.'}
        if ($AttackTest -and !$matched) {throw 'Incomplete attack test.'}
        if ($DefenseTest -and !$matched) {throw 'Incomplete defense test.'}
    }
} finally {
    "Released keyboard window cursor confinement $($navigation.Releases) times."
    if ($driver) {
        [IO.File]::WriteAllText("$session\stop","stop")
        if (!$driver.WaitForExit(6000)) {Write-Warning 'Waiting for the local companion to finish.'}
    }
    foreach ($p in $profiles[1,0]) {
        $proc=Get-TestProcess $p
        if ($proc) {
            $sent=$proc.CloseMainWindow()
            "Requested normal exit for $($p.Role) PID $($proc.Id), sent=$sent."
        }
    }
    for ($n=0; $n -lt 45; $n++) {
        if (!(Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue)) {break}
        Start-Sleep -Seconds 1
    }
    if (Get-Process -Name SandFall-Win64-Shipping,Expedition33_Steam -ErrorAction SilentlyContinue) {
        Write-Warning 'Close any remaining game normally, then run this script with -Action Restore.'
    } else {Restore-TestScripts}
}
