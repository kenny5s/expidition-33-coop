# Run only with a trusted, freshly prepared stage from NewSandboxSteam.py.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Stage, [switch]$ReportOnly)
$ErrorActionPreference='Stop'
$local=(Resolve-Path -LiteralPath "$PSScriptRoot\..\.local").ProviderPath
$folder=Get-Item -Force -LiteralPath $Stage
if ($folder.Parent.FullName -ne $local -or $folder.Name -cnotmatch '^sandbox-library-[a-f0-9]{10}$' -or
    $folder.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Expected a project-private sandbox stage.'}
$Stage=$folder.FullName
$source="$Stage\source"
$result="$Stage\result"
$wsb="$Stage\Check.wsb"
if ((Get-FileHash -LiteralPath "$source\Prepare.ps1").Hash -ne
    (Get-FileHash -LiteralPath "$PSScriptRoot\SandboxSteamGuest.ps1").Hash) {throw 'Guest script changed.'}
foreach ($path in $source,$result,$wsb,"$source\index.json") {
    if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link.'}
}
$config=([xml](Get-Content -LiteralPath $wsb -Raw -Encoding UTF8)).Configuration
$maps=@($config.MappedFolders.MappedFolder)
if ($config.Networking -ne 'Disable' -or $config.ClipboardRedirection -ne 'Disable' -or
    $config.AudioInput -ne 'Disable' -or $config.VideoInput -ne 'Disable' -or $config.PrinterRedirection -ne 'Disable' -or
    $config.LogonCommand.Command -cne 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File C:\E33Source\Prepare.ps1 -Verify' -or
    $maps.Count -ne 3 -or $maps[0].HostFolder -ne $source -or $maps[0].ReadOnly -ne 'true' -or
    $maps[0].SandboxFolder -ne 'C:\E33Source' -or $maps[2].SandboxFolder -ne 'C:\E33Result' -or
    $maps[1].SandboxFolder -ne 'C:\Steam\steamapps\common\Expedition 33\Sandfall\Content' -or
    $maps[1].HostFolder -notlike '*\steamapps\common\Expedition 33\Sandfall\Content' -or $maps[1].ReadOnly -ne 'true' -or
    $maps[2].HostFolder -ne $result -or $maps[2].ReadOnly -ne 'false') {throw 'Unexpected sandbox configuration.'}
$index=Get-Content -LiteralPath "$source\index.json" -Raw -Encoding ascii | ConvertFrom-Json
function Confirm-LibraryReport($Report) {
    if ($Report.Failed) {throw "Guest check failed on line $($Report.Line). $($Report.Error)"}
    if ($Report.Complete -isnot [bool] -or !$Report.Complete) {throw 'Guest verification incomplete.'}
    $bytes=($index.assets | Measure-Object -Property size -Sum).Sum
    if ($Report.Games -ne 1 -or $Report.Build -ne $index.build -or
        $Report.ClientFiles -ne $index.clientFiles -or $Report.RuntimeFiles -ne $index.gameFiles -or
        $Report.ContentFiles -ne $index.assets.Count -or $Report.ContentBytes -ne $bytes) {
        throw 'Guest report does not match the staged library.'
    }
    $Report | Format-List
}
if ($ReportOnly) {
    $stored=Get-Item -LiteralPath "$result\status.json" -Force
    if ($stored.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected report link.'}
    Confirm-LibraryReport (Get-Content -LiteralPath $stored.FullName -Raw -Encoding UTF8 | ConvertFrom-Json)
    return
}
if (Get-ChildItem -LiteralPath $result -Force) {throw 'Use a fresh stage or -ReportOnly for an existing check.'}
$names='WindowsSandbox','WindowsSandboxClient','WindowsSandboxRemoteSession','vmmemWindowsSandbox'
if (Get-Process -Name $names -ErrorAction SilentlyContinue) {throw 'Another sandbox is open. Leave it untouched.'}
$start=[DateTime]::Now
$client=$null
$status=$null
Start-Process -FilePath WindowsSandbox.exe -WindowStyle Hidden -ArgumentList ('"'+$wsb+'"')
try {
    $phase=''
    for ($i=0;$i -lt 360;$i++) {
        if (!$client) {
            $windows=@(Get-Process -Name WindowsSandboxRemoteSession -ErrorAction SilentlyContinue |
                Where-Object {$_.StartTime -ge $start -and $_.MainWindowHandle -ne 0})
            if ($windows.Count -eq 1) {$client=$windows[0]}
        }
        if (Test-Path -LiteralPath "$result\status.json") {
            try { $status=Get-Content -LiteralPath "$result\status.json" -Raw -Encoding UTF8|ConvertFrom-Json } catch {}
            if ($status.Phase -and $status.Phase -ne $phase) { $phase=$status.Phase; $phase }
            if ($status.Complete -or $status.Failed) {break}
        }
        if ($client -and $client.HasExited) {throw 'Test sandbox closed unexpectedly.'}
        Start-Sleep -Seconds 1
    }
    if (!$status.Complete -and !$status.Failed) {throw 'Guest verification timed out.'}
    Confirm-LibraryReport $status
} finally {
    if ($client -and !$client.HasExited) {
        $client.Refresh()
        Write-Host 'Requesting close. Windows may ask you to discard the disposable test session.'
        if (!$client.CloseMainWindow()) {Write-Warning 'Close the test sandbox normally to finish cleanup.'}
    }
    for ($i=0;$i -lt 20;$i++) {
        if (!(Get-Process -Name $names -ErrorAction SilentlyContinue)) {break}
        Start-Sleep -Seconds 1
    }
    if (Get-Process -Name $names -ErrorAction SilentlyContinue) {
        Write-Warning 'Cleanup pending. Check Windows Sandbox for a close confirmation.'
    } else {
        'Sandbox closed.'
    }
}
