@echo off
setlocal
cd /d "%~dp0"
echo Singleplayer uses your normal Steam saves. Close the game first.
echo Select the slot to back up, then load that same slot in the game.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -Command "Add-Type -AssemblyName System.Windows.Forms; $f=New-Object System.Windows.Forms.OpenFileDialog; $f.Title='Back up a normal Steam slot before singleplayer'; $f.Filter='Steam slots (EXPEDITION_N.sav)|EXPEDITION_?.sav'; $f.InitialDirectory=Join-Path $env:LOCALAPPDATA 'Sandfall\Saved\SaveGames'; $f.RestoreDirectory=$true; if($f.ShowDialog() -eq 'OK'){ & '.\NativeCoop.exe' singleplayer $f.FileName; exit $LASTEXITCODE }"
if errorlevel 1 pause
