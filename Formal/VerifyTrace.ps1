[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$View,
    [string]$Recording,
    [switch]$ShowEvents,
    [switch]$RequireQueuedRevival,
    [switch]$RequireBattle,
    [string]$LeanBin
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$viewPath = (Resolve-Path -LiteralPath $View).ProviderPath.TrimEnd('\')
$meta = Get-Content -LiteralPath "$viewPath\NativeCoop.view.json" -Raw | ConvertFrom-Json
if ($meta.kind -ne 'NativeCoop-Steam-1' -or $meta.view -ne $viewPath) { throw 'Expected an existing private Play view.' }
$apps = Split-Path -Parent (Split-Path -Parent $meta.game)
$build = Get-Content -LiteralPath "$apps\appmanifest_1903340.acf" -Raw
if ($build -notmatch '"buildid"\s+"23765773"') { throw 'Steam build differs from the reviewed trace model.' }
$dir = "$viewPath\Sandfall\Binaries\Win64\ue4ss\Mods\NativeCoop"
if ($Recording) {
    $file = Get-Item -LiteralPath $Recording
} else {
    $file = Get-ChildItem -LiteralPath $dir -Filter 'combat-*.e33trace' -File |
        Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
}
if (!$file -or $file.Extension -ne '.e33trace') { throw 'No recording found. Press F6 to start and again to finish.' }
# Retain known older observers including the pre-hit-check shared roll
# observer from feb1bc7 with either Git line ending convention.
$installed = (Get-FileHash -LiteralPath "$dir\Scripts\combat_trace.lua").Hash
$prior = @('3E908B53074D42876D173021B1CDA8ECA9494B26918A7400CA13D8279F36E1D4',
           '5BB6A6AD3AF7ABE1E67FC175202753B5F81F032203CCE535498C6F72DB2DE86B',
           '97CF02E6B7A588A1F829265A6F73A7593116FDC18DC08358F65712195540D53F',
           '39B3DFCE6233D1699E77F21537861F55F922DB92E6DD469F9DC6B7FFB1D950E6',
           'B2AAAE0F698D5527577C192F20D85E3F7C545F3245695008303B1202E90C7E91')
if ($installed -notin $prior -and
    $installed -ne (Get-FileHash -LiteralPath "$root\NativeCoop\Bridge\combat_trace.lua").Hash) {
    throw 'Trace bridge differs from this checkout. Use the matching version.'
}
$previous = $env:PATH
Push-Location -LiteralPath $PSScriptRoot
try {
    if (!$LeanBin) {
        $pin = (Get-Content -Raw -LiteralPath 'lean-toolchain').Trim().Split(':')[-1].TrimStart('v')
        $portable = "$root\.local\lean-toolchain\lean-$pin-windows\bin"
        if (Test-Path -LiteralPath "$portable\lake.exe") { $LeanBin = $portable }
    }
    if ($LeanBin) { $env:PATH = "$LeanBin;$previous" }
    & lake build Coop.Combat.TraceHit
    if ($LASTEXITCODE) { throw 'Lean build failed' }
    Write-Output "Checking $($file.Name)"
    $flags = @()
    if ($ShowEvents) { $flags += '--verbose' }
    if ($RequireQueuedRevival) { $flags += '--require-queued-revival' }
    if ($RequireBattle) { $flags += '--require-battle' }
    & lake env lean -DwarningAsError=true --run CheckTrace.lean $file.FullName @flags
    $result = $LASTEXITCODE
} finally {
    $env:PATH = $previous
    Pop-Location
}
exit $result
