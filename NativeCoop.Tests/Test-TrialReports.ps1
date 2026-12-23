# Check the two private player reports after shutdown, before inspecting
# any skill-specific trace. Never enumerate the ordinary Steam save tree.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SessionLog,[switch]$Full)
$ErrorActionPreference='Stop'
if (![IO.File]::Exists($SessionLog) -or [IO.Path]::GetExtension($SessionLog) -ne '.log') { throw 'Expected a dual session log.' }
$path=[IO.Path]::GetFullPath($SessionLog)
$folder=Join-Path ([IO.Path]::GetDirectoryName($path)) ([IO.Path]::GetFileNameWithoutExtension($path))
if ([IO.Path]::GetFileName($folder) -notmatch '^session-[a-f0-9]{32}$') {throw 'Expected a private dual run.'}
$reports=foreach($role in 'host','join') {
    $matchesForRole=@(Get-ChildItem -Directory -LiteralPath $folder |
        Where-Object { $_.Name -match ('^'+$role+'-[a-f0-9]{32}$') })
    if ($matchesForRole.Count -ne 1) {throw "Expected one $role profile."}
    Join-Path $matchesForRole[0].FullName 'trial.txt'
}
& dotnet "$PSScriptRoot\bin\Release\net10.0\NativeCoop.dll" check-loads $reports[0] $reports[1]
if ($LASTEXITCODE) {throw 'The two campaign load reports did not match.'}
if ($Full) {
    & dotnet "$PSScriptRoot\bin\Release\net10.0\NativeCoop.dll" check-trial $reports[0] $reports[1]
    if ($LASTEXITCODE) {throw 'Incomplete or mismatched full trial reports.'}
    $readback=[IO.File]::ReadAllText((Join-Path $folder 'guest-reload.txt'))
    if ($readback -cnotmatch '\ALOAD 2 [0-9A-F]{64}\z' -or (Get-Content -LiteralPath $reports[0]) -cnotcontains $readback) {
        throw 'Guest files at the second load order did not match the host transfer.'
    }
    'PASS The guest slot and index on disk matched the host transfer again on reload.'
}
