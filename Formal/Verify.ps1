[CmdletBinding()]
param(
    [switch] $NoRestore,
    [switch] $ProofsOnly,
    [switch] $Atlas,
    [switch] $Kismet,
    [string] $LeanBin,
    [string] $DotNetRoot
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$oldPath = $env:PATH
$oldDotNet = $env:DOTNET_ROOT
$oldHome = $env:DOTNET_CLI_HOME
$oldPackages = $env:NUGET_PACKAGES
$oldCert = $env:DOTNET_GENERATE_ASPNET_CERTIFICATE
$separator = [IO.Path]::PathSeparator
Push-Location -LiteralPath $PSScriptRoot
try {
    $pin = (Get-Content -Raw -LiteralPath 'lean-toolchain').Trim().Split(':')[-1].TrimStart('v')
    if (!$LeanBin) {
        $portable = Join-Path $root ".local/lean-toolchain/lean-$pin-windows/bin"
        if (Test-Path -LiteralPath "$portable/lake.exe") { $LeanBin = $portable }
    }
    if ($LeanBin) { $env:PATH = "$LeanBin$separator$env:PATH" }
    $version = & lean --version
    if ($LASTEXITCODE -ne 0 -or $version -notmatch ("version " + [regex]::Escape($pin) + "[, ]")) {
        throw "Expected Lean $pin from lean-toolchain. Supply -LeanBin or install elan."
    }
    Write-Output $version
    & lake build
    if ($LASTEXITCODE -ne 0) { throw 'Lean verification failed.' }
    & lake env lean -DwarningAsError=true Audit.lean
    if ($LASTEXITCODE -ne 0) { throw 'Axiom audit failed.' }
    & lake env lean -DwarningAsError=true CheckTransitions.lean
    if ($LASTEXITCODE -ne 0) { throw 'Transition trace checker failed.' }
    if ($Kismet) {
        $cache = Join-Path $root '.local/atlas'
        & python -I -X utf8 TestKismet.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Kismet projection mutation tests failed.' }
        & python -I -X utf8 Kismet.py $cache .lake/KismetProof.lean
        if ($LASTEXITCODE -ne 0) { throw 'Kismet extraction failed. Check the two private atlas caches.' }
        & lake env lean -DwarningAsError=true .lake/KismetProof.lean
        if ($LASTEXITCODE -ne 0) { throw 'Kismet certificate verification failed.' }
        & python -I -X utf8 TestEffectReturn.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Native action effect return changed.' }
        & python -I -X utf8 TestJump.py $cache .lake/JumpProof.lean
        if ($LASTEXITCODE -ne 0) { throw 'Jump counter projection failed.' }
        & python -I -X utf8 TestQueuedRevival.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Native revival queue changed.' }
        & python -I -X utf8 TestSelectors.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Enemy skill selectors changed.' }
        & python -I -X utf8 TestCruler.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Cruler attack routing changed.' }
        & python -I -X utf8 TestLuster.py $cache
        if ($LASTEXITCODE -ne 0) { throw 'Luster attack routing or timing changed.' }
        & lake env lean -DwarningAsError=true .lake/JumpProof.lean
        if ($LASTEXITCODE -ne 0) { throw 'Jump counter certificate verification failed.' }
        Write-Output 'Lean checked the cached selection, QTE, effect and forced-turn certificates.'
    }
    & lake env lean -DwarningAsError=true --run LobbyDemo.lean
    if ($LASTEXITCODE -ne 0) { throw 'Lobby and combat scenario checks failed.' }
    & lake env lean -DwarningAsError=true --run CombatDemo.lean
    if ($LASTEXITCODE -ne 0) { throw 'Combat projection checks failed.' }
    if ($Atlas) {
        $data = Join-Path $root 'dist/combat-atlas'
        $stamp = Join-Path $root '.local/atlas/complete.txt'
        $mapping = (Get-FileHash -LiteralPath "$root/Mappings.usmap").Hash
        $scanner = (Get-FileHash -LiteralPath "$root/Tools/CombatAtlas/Program.cs").Hash
        if (!(Test-Path -LiteralPath $stamp) -or
            (Get-Content -LiteralPath $stamp -Raw).Trim() -ne "23765773 $mapping $scanner") {
            throw 'The local scan is incomplete, stale or for another build. Review the build and rerun Mine.ps1.'
        }
        & python -I -X utf8 CheckRollSites.py "$root/.local/atlas"
        if ($LASTEXITCODE -ne 0) { throw 'Critical roll script checks failed.' }
        & python -I -X utf8 TestSlices.py
        if ($LASTEXITCODE -ne 0) { throw 'Operand extraction tests failed.' }
        & python -I -X utf8 "$root/Tools/CombatAtlas/test_dependencies.py"
        if ($LASTEXITCODE -ne 0) { throw 'Dependency decoder checks failed.' }
        & python -I -X utf8 "$root/Tools/CombatAtlas/verify.py" $data
        if ($LASTEXITCODE -ne 0) { throw 'Regenerate the local combat atlas before checking deadlines.' }
        & python -I -X utf8 Mined.py $data .lake/Mined.lean
        if ($LASTEXITCODE -ne 0) { throw 'Could not collect dependency groups.' }
        & lake env lean -DwarningAsError=true .lake/Mined.lean
        if ($LASTEXITCODE -ne 0) { throw 'Mined deadline verification failed.' }
        Write-Output "Lean checked the local deadline plans."
        & python -I -X utf8 Encode.py $data .lake/Combat.json "$root/dist/combat-lean/coverage.csv" "$root/.local/atlas" .lake/Flow.json
        if ($LASTEXITCODE -ne 0) { throw 'Could not export the local combat catalog.' }
        & python -I -X utf8 Slices.py "$root/.local/atlas" .lake/Flow.json .lake/Combat.json .lake/Operands.json "$root/dist/combat-lean/operands.csv"
        if ($LASTEXITCODE -ne 0) { throw 'Could not export the local operand slices.' }
        & lake env lean -DwarningAsError=true --run CombatCheck.lean .lake/Combat.json .lake/Flow.json .lake/Operands.json
        if ($LASTEXITCODE -ne 0) { throw 'Combat catalog checks failed.' }
    }
    if ($ProofsOnly) { return }

    $vectors = Join-Path $PSScriptRoot '.lake/decisions.txt'
    & lake env lean -DwarningAsError=true --run Oracle.lean $vectors
    if ($LASTEXITCODE -ne 0) { throw 'Decision generation failed.' }
    if ($DotNetRoot) {
        $env:DOTNET_ROOT = $DotNetRoot
        $env:PATH = "$DotNetRoot$separator$env:PATH"
        $env:DOTNET_CLI_HOME = Join-Path $root '.local/home'
        $env:NUGET_PACKAGES = Join-Path $root '.local/packages'
        $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    }
    $tests = Join-Path $root 'NativeCoop.Tests'
    # A running two-game test keeps its driver DLL open throughout the fight.
    # Verification must never replace the companion under a live session.
    $verifyBin = Join-Path $PSScriptRoot '.lake/native-tests'
    $options = @('build', $tests, '-c', 'Release', '-p:UseSharedCompilation=false', '-o', $verifyBin)
    if ($NoRestore) { $options += '--no-restore' }
    & dotnet @options
    if ($LASTEXITCODE -ne 0) { throw 'Test project build failed.' }
    $dll = Join-Path $verifyBin 'NativeCoop.Tests.dll'
    & dotnet $dll --lean-decisions $vectors
    if ($LASTEXITCODE -ne 0) { throw 'Implementation disagrees with the model.' }
    $fixture = Join-Path $PSScriptRoot '.lake/bridge.e33trace'
    & dotnet $dll --trace-fixture $fixture
    if ($LASTEXITCODE -ne 0) { throw 'Combat trace fixture failed.' }
    & lake env lean -DwarningAsError=true --run CheckTrace.lean $fixture
    if ($LASTEXITCODE -ne 0) { throw 'The Lean checker rejected the Lua combat trace.' }
    $hitFixture = Join-Path $PSScriptRoot '.lake/bridge.session.hit.e33trace'
    & lake env lean -DwarningAsError=true --run CheckTrace.lean $hitFixture --require-battle
    if ($LASTEXITCODE -ne 0) { throw 'Invalid shared hit fixture.' }
    & lake env lean -DwarningAsError=true --run CombatDemo.lean $hitFixture
    if ($LASTEXITCODE -ne 0) { throw 'Shared hit did not refine the expected host transition.' }
    & python -I -X utf8 TestTrace.py $fixture
    if ($LASTEXITCODE -ne 0) { throw 'Combat trace mutation checks failed.' }
    if ($Atlas) {
        & dotnet $dll --shadow-atlas (Join-Path $PSScriptRoot '.lake/Mined.shadow.txt')
        if ($LASTEXITCODE -ne 0) { throw 'Shadow replay disagrees with the verified deadline plans.' }
    }
    & dotnet $dll
    if ($LASTEXITCODE -ne 0) { throw 'Companion regression tests failed.' }
    & dotnet $dll --paired-lobby
    if ($LASTEXITCODE -ne 0) { throw 'Two-process lobby test failed.' }
    & dotnet $dll --paired-lobby --latency 40/80 --jitter 15 --seed 42 --pause 800
    if ($LASTEXITCODE -ne 0) { throw 'Delayed lobby or interruption recovery failed.' }
    & dotnet $dll --paired-lobby --latency 600
    if ($LASTEXITCODE -ne 0) { throw 'Excessive latency did not suspend remote controls.' }
} finally {
    $env:PATH = $oldPath
    $env:DOTNET_ROOT = $oldDotNet
    $env:DOTNET_CLI_HOME = $oldHome
    $env:NUGET_PACKAGES = $oldPackages
    $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = $oldCert
    Pop-Location
}
