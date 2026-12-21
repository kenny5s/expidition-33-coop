# Explicit local title-screen test only. Requires an already mounted view.
# No save import, network session, controller reservation or change to Steam settings.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$View,
    [ValidateSet('Check','Run','Restore')][string]$Action='Check',
    [ValidateSet('Launcher','Game')][string]$SecondLaunch='Launcher',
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
$files=@('main.lua','battle.lua','menu.lua','sync.lua','campaign.lua','probe.lua','combat_trace.lua')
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
    foreach ($file in $files) {Copy-TestScript "$backup\$file" "$scripts\$file"}
    [IO.Directory]::Move($backup,"$base\DualBackup-$([guid]::NewGuid().ToString('N'))")
    'Restored and verified the original private bridge.'
}
Assert-TestDirectory $scripts
Assert-TestClosed
if ($Action -eq 'Restore') {Restore-TestScripts; return}
if (Test-Path -LiteralPath $backup) {throw 'Restore previous test first'}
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
foreach ($role in 'host','join') {
    $key=[guid]::NewGuid().ToString('N')
    $dir="$base\DualRuns\$role-$key"
    $mail="$dir\Bridge"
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
    if (Test-Path -LiteralPath $p.Dir) {throw 'Private directory already exists'}
    [IO.Directory]::CreateDirectory("$($p.Dir)\Saved") | Out-Null
    [IO.Directory]::CreateDirectory($p.Mail) | Out-Null
    [IO.File]::WriteAllText("$($p.Dir)\Saved\NativeCoop-$($p.Id).marker",$p.Id)
}
New-Item -ItemType Directory -Path $backup | Out-Null
foreach ($file in $files) {Copy-TestScript "$scripts\$file" "$backup\$file"}
[IO.File]::WriteAllText("$backup\view.txt",$meta.id)
[IO.File]::WriteAllText("$backup\test.lua",$wrapper)
try {
    foreach ($file in $files) {
        $from=if($file -eq 'main.lua') {"$backup\test.lua"} else {"$source\$file"}
        Copy-TestScript $from "$scripts\$file"
    }
    Publish-TestMenu
    $flags='-windowed -ResX=800 -ResY=600 -nosplash -nosound -WinY=50'
    $args1='-applaunch 1903340 -UserDir="'+$profiles[0].Dir+'" -WinX=20 '+$flags
    Start-Process -FilePath $steam -ArgumentList $args1 -WindowStyle Hidden
    Wait-TestTitle $profiles[0]
    $args2='-UserDir="'+$profiles[1].Dir+'" -WinX=850 '+$flags
    $second=if ($SecondLaunch -eq 'Game') {"$game\$bin\SandFall-Win64-Shipping.exe"} else {"$game\Expedition33_Steam.exe"}
    $child=Start-Process -FilePath $second -WorkingDirectory (Split-Path -Parent $second) -ArgumentList $args2 -WindowStyle Normal -PassThru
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
} finally {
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
