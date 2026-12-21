# Local title-screen test unless an explicitly selected private campaign
# is supplied. Never reserve controllers or change Steam settings.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$View,
    [ValidateSet('Check','Run','Restore')][string]$Action='Check',
    [ValidateSet('Launcher','Game')][string]$SecondLaunch='Launcher',
    [switch]$Multiprocess,
    [string]$PrivateCampaign,
    [ValidateRange(30,180)][int]$TimeoutSeconds=90
)
$ErrorActionPreference='Stop'
$View=(Resolve-Path -LiteralPath $View).ProviderPath.TrimEnd('\')
$meta=Get-Content -LiteralPath "$View\NativeCoop.view.json" -Raw | ConvertFrom-Json
if ($meta.kind -cne 'NativeCoop-Steam-1' -or $meta.view -ne $View -or $meta.id -cnotmatch '^[a-f0-9]{32}$') {throw 'Bad overlay'}
$bin='Sandfall\Binaries\Win64'
$game=$meta.game
$base=Split-Path -Parent $View
$scripts="$View\$bin\ue4ss\Mods\NativeCoop\Scripts"
$backup="$base\DualBackup"
$source="$PSScriptRoot\..\NativeCoop\Bridge"
$files=@('main.lua','battle.lua','rolls.lua','menu.lua','sync.lua','campaign.lua','probe.lua','combat_trace.lua')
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
        if ($file -eq 'rolls.lua' -and (Test-Path -LiteralPath "$backup\absent-rolls.txt")) {
            # Older overlays have no rolls.lua. Archive only the staged copy.
            if (Test-Path -LiteralPath "$scripts\$file") {
                $item=Get-Item -LiteralPath "$scripts\$file"
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    (Get-FileHash -LiteralPath $item.FullName).Hash -cne [IO.File]::ReadAllText("$backup\absent-rolls.txt")) {
                    throw 'Unexpected change to the test roll script. Inspect the backup before restoring.'
                }
                [IO.File]::Move($item.FullName,"$backup\staged-rolls.lua")
            }
        } else {Copy-TestScript "$backup\$file" "$scripts\$file"}
    }
    [IO.Directory]::Move($backup,"$base\DualBackup-$([guid]::NewGuid().ToString('N'))")
    'Restored and verified the original private bridge.'
}
Assert-TestDirectory $scripts
Assert-TestClosed
if ($Action -eq 'Restore') {Restore-TestScripts; return}
if ($SecondLaunch -eq 'Game' -and !(Get-Command Start-Process).Parameters.ContainsKey('Environment')) {
    throw 'Use PowerShell 7.4 or later for the direct second launch.'
}
if (Test-Path -LiteralPath $backup) {throw 'Restore previous test first'}
foreach ($file in $files) {
    if (!(Test-Path -LiteralPath "$source\$file" -PathType Leaf)) {throw "Missing source script $file"}
    if ($file -ne 'rolls.lua' -and !(Test-Path -LiteralPath "$scripts\$file" -PathType Leaf)) {
        throw "Missing installed script $file"
    }
}
if (!(Test-Path -LiteralPath "$game\$bin\ue4ss\NativeCoop-$($meta.id).view") -or
    !(Test-Path -LiteralPath "$game\Sandfall\Content\Paks\~mods\NativeCoop-$($meta.id).view")) {throw 'Mount this Play view first'}
$steam=(Get-Process -Name steam | Select-Object -First 1).Path
if (!$steam -or !(Test-Path -LiteralPath "$game\Expedition33_Steam.exe")) {throw 'Expected a running Steam client and the registered installation'}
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
$wrapper=[IO.File]::ReadAllText("$PSScriptRoot\DualMenu.lua").Replace('-- BRIDGE_BODY',$code)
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
    $driver=Start-Process -FilePath (Get-Command dotnet -CommandType Application | Select-Object -First 1).Source -WindowStyle Hidden -PassThru `
        -ArgumentList ('"'+$dll+'" --dual-live "'+$session+'" "'+$previous+'"') `
        -RedirectStandardOutput "$base\DualRuns\$([IO.Path]::GetFileName($session)).log" `
        -RedirectStandardError "$base\DualRuns\$([IO.Path]::GetFileName($session)).err"
    for($attempt=0;$attempt -lt 120 -and !$driver.HasExited -and !(Test-Path "$session\prepared");$attempt++) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path "$session\prepared")) {throw "Dual session setup failed. See $session.err"}
    $pair=[IO.File]::ReadAllText("$session\prepared")
    if ($pair -cnotmatch '^[a-f0-9]{32} [a-f0-9]{32}$') {throw 'Bad test IDs'}
    "Two private copies under $session"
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
        [IO.File]::WriteAllText("$mail\combat-control.txt","$key auto passives`nstats.TryParryHitFromCharacter`ndamage.GetCriticalRollToBeat`ndamage.RollCriticalHit`n")
    }
    $tag=if ($role -eq 'host') {'HOST'} else {'GUEST'}
    $wrapper=$wrapper.Replace($tag+'_ID',$key).Replace($tag+'_MAIL',$mail)
    $profiles+=[pscustomobject]@{Id=$key; Role=$role; Dir=$dir; Mail=$mail; Pid=0}
}
if ($Action -eq 'Check') { 'Ready for two private profiles. No files changed.'; return }
$started=[datetime]::UtcNow
function Publish-TestMenu {
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    foreach ($p in $profiles) {
        $page=if ($p.Role -eq 'host') {'players'} else {'guests'}
        [IO.File]::WriteAllText("$($p.Mail)\lobby.txt","$now $($p.Id) 0 $page $($p.Role) Local test $($p.Role)`n")
    }
}
function Get-TestProcess($p) {
    $processes=@(Get-CimInstance Win32_Process -Filter "Name='SandFall-Win64-Shipping.exe'" | Where-Object {
        $_.CreationDate.ToUniversalTime() -ge $started -and $_.ExecutablePath -eq "$game\$bin\SandFall-Win64-Shipping.exe" -and
        $_.CommandLine -and $_.CommandLine.Contains($p.Dir,[StringComparison]::OrdinalIgnoreCase)
    })
    if ($processes.Count -eq 1) {return Get-Process -Id $processes[0].ProcessId -ErrorAction SilentlyContinue}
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
New-Item -ItemType Directory -Path $backup | Out-Null
foreach ($file in $files) {
    if ($file -eq 'rolls.lua' -and !(Test-Path -LiteralPath "$scripts\$file")) {
        [IO.File]::WriteAllText("$backup\absent-rolls.txt",(Get-FileHash -LiteralPath "$source\$file").Hash)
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
    $flags='-windowed -ResX=800 -ResY=600 -nosplash -nosound -WinY=50'
    if ($Multiprocess) { $flags += ' -multiprocess' }
    $args1='-applaunch 1903340 -UserDir="'+$profiles[0].Dir+'" -WinX=20 '+$flags
    Start-Process -FilePath $steam -ArgumentList $args1 -WindowStyle Hidden
    Wait-TestTitle $profiles[0]
    $args2='-UserDir="'+$profiles[1].Dir+'" -WinX=850 '+$flags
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
    $both=[datetime]::UtcNow
    1..6 | ForEach-Object { Publish-TestMenu; Start-Sleep -Milliseconds 500 }
    foreach ($p in $profiles) {
        $proc=Get-TestProcess $p
        if (!$proc -or $proc.Id -ne $p.Pid -or [IO.File]::GetLastWriteTimeUtc("$($p.Mail)\title.txt") -le $both -or
            [IO.File]::GetLastWriteTimeUtc("$($p.Mail)\state.txt") -le $both) {throw 'No simultaneous heartbeat'}
    }
    'PASS Two live title screens with independent profiles and bridge heartbeats.'
    if ($driver) {
        [IO.File]::WriteAllText("$session\play","start")
        while (!$driver.HasExited -and !(Test-Path -LiteralPath "$session\stop")) {
            Start-Sleep -Seconds 2
            $pairProcesses=@(Get-Process -Id $profiles.Pid -ErrorAction SilentlyContinue)
            if ($pairProcesses.Count -ne 2 -or 'Fatal Error!' -in $pairProcesses.MainWindowTitle) {break}
        }
        if ($driver.HasExited -and $driver.ExitCode -ne 0) {throw "Dual session ended. See $session.err"}
    }
} finally {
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
