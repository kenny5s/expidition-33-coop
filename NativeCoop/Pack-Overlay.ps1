# Run from the development checkout. Build in a clean directory, never from a play folder.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$LoaderZip,
    [Parameter(Mandatory)][string]$Output,
    [switch]$NoRestore
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Output) { throw 'Choose a new output folder.' }
if ((Get-FileHash -LiteralPath $LoaderZip).Hash -ne '7d0bd7bd9f7a36a481664635b34e59b4f10cd7911d4fb515209a63995968f5f7') {
    throw 'Use the pinned Expedition 33 UE4SS ZIP.'
}
$folder = (New-Item -ItemType Directory -Path $Output).FullName
$loader = "$folder\loader"
Expand-Archive -LiteralPath $LoaderZip -DestinationPath $loader
$expected = @('NativeCoop.exe','HOST.md','JOIN.md','README.md','START-HERE.md','TRANSITIONS.md',
    'Campaign.cmd','Campaign-NoMount.cmd','Trial.cmd','LocalRuntime.ps1','Singleplayer.cmd','Setup.ps1','Overlay.ps1','BindAssets.ps1','ViGEm-LICENSE.txt','LICENSE',
    'Bridge\main.lua','Bridge\probe.lua','Bridge\sync.lua','Bridge\menu.lua','Bridge\campaign.lua','Bridge\battle.lua',
    'Bridge\rolls.lua','Bridge\combat_trace.lua','Bridge\encounter.lua','Bridge\inventory.lua','Bridge\transitions.lua','Bridge\jump.lua','ue.zip','UE4SS-LICENSE.txt')
foreach ($size in 'small','full') {
    $publish = "$folder\$size"
    $options = @('publish',"$PSScriptRoot\NativeCoop.csproj",'-c','Release','-r','win-x64','-p:DebugType=None','-p:UseSharedCompilation=false','-o',$publish)
    if ($NoRestore) { $options += '--no-restore' }
    $contents = $expected
    if ($size -eq 'small') {
        $options += @('--self-contained','false')
        $contents += @('NativeCoop.deps.json','NativeCoop.dll','NativeCoop.runtimeconfig.json','Nefarius.ViGEm.Client.dll')
    } else {
        $options += @('--self-contained','true','-p:PublishSingleFile=true','-p:IncludeNativeLibrariesForSelfExtract=true')
    }
    dotnet @options
    if ($LASTEXITCODE -ne 0) { throw 'Publish failed.' }
    Copy-Item -LiteralPath $LoaderZip -Destination "$publish\ue.zip"
    Copy-Item -LiteralPath "$loader\ue4ss\LICENSE" -Destination "$publish\UE4SS-LICENSE.txt"
    $actual = Get-ChildItem -LiteralPath $publish -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($publish.Length+1) }
    if (Compare-Object $contents $actual) { throw "Unexpected files in $publish. Refusing to package." }
    $zip = "$folder\NativeCoop-overlay-win-x64-$size.zip"
    Compress-Archive -Path "$publish\*" -DestinationPath $zip -CompressionLevel Optimal
    $unpacked = "$folder\verify-$size"
    Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
    foreach ($rel in $contents) {
        if ((Get-FileHash -LiteralPath "$publish\$rel").Hash -ne (Get-FileHash -LiteralPath "$unpacked\$rel").Hash) {
            throw "Archive verification failed for $rel."
        }
    }
    Get-Item -LiteralPath $zip | Select-Object Name,Length
}
Get-ChildItem -LiteralPath $folder -File -Filter '*.zip' | ForEach-Object {
    "$((Get-FileHash -LiteralPath $_.FullName).Hash)  $($_.Name)"
} | Set-Content -LiteralPath "$folder\SHA256SUMS.txt" -Encoding ascii
