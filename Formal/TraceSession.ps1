# Run in PowerShell 7 from the development checkout. No admin rights needed.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$View,
    [ValidateSet('Auto','Manual','Off','Status')][string]$Mode = 'Status',
    [ValidateSet('Core','Effects','Passives')][string]$Detail = 'Effects',
    [string[]]$Probe = @(),
    [switch]$Watch,
    [switch]$CheckAll,
    [switch]$RequireBattle,
    [string]$LeanBin
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$viewPath = (Resolve-Path -LiteralPath $View).ProviderPath.TrimEnd('\')
$meta = Get-Content -LiteralPath "$viewPath\NativeCoop.view.json" -Raw | ConvertFrom-Json
if ($meta.kind -ne 'NativeCoop-Steam-1' -or $meta.view -ne $viewPath) { throw 'Expected a prepared private Play view.' }
$apps = Split-Path -Parent (Split-Path -Parent $meta.game)
if ((Get-Content -LiteralPath "$apps\appmanifest_1903340.acf" -Raw) -notmatch '"buildid"\s+"23765773"') {
    throw 'Review the updated game before enabling this tracer.'
}
$dir = "$viewPath\Sandfall\Binaries\Win64\ue4ss\Mods\NativeCoop"
for ($item = Get-Item -LiteralPath $dir; $item; $item = $item.Parent) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected link in private view.' }
}
foreach ($script in 'main.lua','combat_trace.lua') {
    if ((Get-FileHash -LiteralPath "$dir\Scripts\$script").Hash -ne
        (Get-FileHash -LiteralPath "$root\NativeCoop\Bridge\$script").Hash) {
        throw 'The installed recorder differs from this checkout. Prepare the matching overlay first.'
    }
}
$control = "$dir\combat-control.txt"
$status = "$dir\combat-status.txt"
if ($Mode -eq 'Status') {
    if ($Probe.Count -or $PSBoundParameters.ContainsKey('Detail')) { throw 'Specify -Mode Auto or Manual to change probes.' }
    if (Test-Path -LiteralPath $control) {
        'Requested configuration'
        Get-Content -LiteralPath $control
    }
    if (Test-Path -LiteralPath $status) {
        'Last bridge report'
        Get-Content -LiteralPath $status
    } else { 'No bridge report yet.' }
} else {
    $selected = @($Probe | ForEach-Object { $_ -split ',' })
    if ($selected.Count -gt 16 -or ($selected | Sort-Object -Unique).Count -ne $selected.Count) {
        throw 'Choose up to 16 distinct probes.'
    }
    foreach ($name in $selected) {
        if ($name -cnotmatch '\A(stats|actor|manager|damage|buffs)\.[A-Za-z][A-Za-z0-9_]{0,95}\z' -or
            $name -match '\.ExecuteUbergraph|DelegateSignature') { throw "Invalid observer $name" }
    }
    if ($Mode -ne 'Off' -and $Detail -eq 'Passives' -and !(Test-Path -LiteralPath "$dir\combat-hooks.txt")) {
        & python -I -X utf8 "$PSScriptRoot\TraceHooks.py" $viewPath
        if ($LASTEXITCODE) { throw 'Could not generate passive manifest. Run the atlas scan or choose Effects.' }
    }
    $rev = [guid]::NewGuid().ToString('N')
    $lines = @("$rev $($Mode.ToLowerInvariant()) $($Detail.ToLowerInvariant())") + $selected
    $tmp = "$dir\combat-control-$rev.tmp"
    [IO.File]::WriteAllText($tmp, ($lines -join [char]10) + [char]10, [Text.Encoding]::ASCII)
    [IO.File]::Move($tmp, $control, $true)
    "Requested $Mode / $Detail ($rev). Check Status for activation."
}
if (!$Watch -and !$CheckAll) { return }
$checked = @{}
$failed = 0
do {
    foreach ($file in Get-ChildItem -LiteralPath $dir -Filter 'combat-*.e33trace' -File | Sort-Object Name) {
        if ($checked.ContainsKey($file.Name)) { continue }
        $last = Get-Content -LiteralPath $file.FullName -Tail 1 -ErrorAction SilentlyContinue
        if (!$last -or $last -notmatch '^end ') {
            if (!$Watch) { Write-Warning "$($file.Name) is still open or truncated."; $failed++ }
            continue
        }
        $flags = @()
        if ($RequireBattle) { $flags += '-RequireBattle' }
        if ($LeanBin) { $flags += @('-LeanBin', $LeanBin) }
        & pwsh -NoProfile -File "$PSScriptRoot\VerifyTrace.ps1" -View $viewPath -Recording $file.FullName @flags
        $checked[$file.Name] = $LASTEXITCODE
        if ($LASTEXITCODE) { Write-Warning "$($file.Name) returned $LASTEXITCODE."; $failed++ }
    }
    if ($Watch) { Start-Sleep -Seconds 2 }
} while ($Watch)
if (!$checked.Count) { throw 'No finished recordings found.' }
if ($failed) { throw "$failed rejected or inconclusive recordings." }
