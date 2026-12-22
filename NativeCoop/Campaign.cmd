@echo off
setlocal
cd /d "%~dp0"
echo NativeCoop - private campaign
echo.
echo [1] Host - continue my last private campaign
echo [2] Host - start from a copy of a Steam save
echo [3] Join - use a new private guest folder
echo [4] Solo - play my private host campaign alone
echo [Q] Quit
echo Hosting shares your private save and its index automatically with the joining guest.
echo The index may include other slot metadata. Share your invite privately.
echo.
choice /C 1234Q /N /M "Choose 1, 2, 3, 4 or Q "
if errorlevel 5 exit /b
if errorlevel 4 goto solo
if errorlevel 3 goto guest
if errorlevel 2 goto import
if errorlevel 1 goto resume
exit /b
:guest
"%~dp0NativeCoop.exe" campaign join
goto done
:solo
"%~dp0NativeCoop.exe" campaign solo
goto done
:resume
"%~dp0NativeCoop.exe" campaign host
goto done
:import
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -Command "Add-Type -AssemblyName System.Windows.Forms; $f=New-Object System.Windows.Forms.OpenFileDialog; $f.Title='Choose a save to copy. Joining guests automatically receive the copy and its index.'; $f.Filter='Campaign slots (EXPEDITION_N.sav)|EXPEDITION_?.sav'; $f.InitialDirectory=Join-Path $env:LOCALAPPDATA 'Sandfall\Saved\SaveGames'; $f.RestoreDirectory=$true; if($f.ShowDialog() -eq 'OK'){ & '.\NativeCoop.exe' campaign host $f.FileName; exit $LASTEXITCODE }"
:done
if errorlevel 1 pause
