@echo off
setlocal
cd /d "%~dp0"
set "campaignMode=campaign"
if /I "%~1"=="local" set "campaignMode=campaign-local"
if /I "%~1"=="trial" set "campaignMode=trial-local"
echo NativeCoop - private campaign
if "%campaignMode%"=="trial-local" (
    echo Two-PC trial - no system mount. Checks installed files and normal save
    echo names, sizes and timestamps locally. No normal save contents are
    echo inspected by the audit. No automatic upload. Use a test checkpoint.
    echo Select Host or Join in Multiplayer. Assign Verso to the guest.
)
if "%campaignMode%"=="campaign-local" echo Using a private runtime. Keep LocalPlay private and leave this window open.
echo.
echo [1] Host - continue my last private campaign
echo [2] Host - start from a copy of a Steam save
echo [3] Join - use a new private guest folder
if not "%campaignMode%"=="trial-local" echo [4] Solo - play my private host campaign alone
echo [Q] Quit
echo Hosting shares your private save and its index automatically with the joining guest.
echo The index may include other slot metadata. Share your invite privately.
echo.
if "%campaignMode%"=="trial-local" (
    choice /C 123Q /N /M "Choose 1, 2, 3 or Q "
    if errorlevel 4 exit /b
    if errorlevel 3 goto guest
    if errorlevel 2 goto import
    if errorlevel 1 goto resume
    exit /b
)
choice /C 1234Q /N /M "Choose 1, 2, 3, 4 or Q "
if errorlevel 5 exit /b
if errorlevel 4 goto solo
if errorlevel 3 goto guest
if errorlevel 2 goto import
if errorlevel 1 goto resume
exit /b
:guest
"%~dp0NativeCoop.exe" %campaignMode% join
goto done
:solo
"%~dp0NativeCoop.exe" %campaignMode% solo
goto done
:resume
"%~dp0NativeCoop.exe" %campaignMode% host
goto done
:import
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -Command "Add-Type -AssemblyName System.Windows.Forms; $f=New-Object System.Windows.Forms.OpenFileDialog; $f.Title='Choose a save to copy. Joining guests automatically receive the copy and its index.'; $f.Filter='Campaign slots (EXPEDITION_N.sav)|EXPEDITION_?.sav'; $f.InitialDirectory=Join-Path $env:LOCALAPPDATA 'Sandfall\Saved\SaveGames'; $f.RestoreDirectory=$true; if($f.ShowDialog() -eq 'OK'){ & '.\NativeCoop.exe' $env:campaignMode host $f.FileName; exit $LASTEXITCODE }"
:done
if "%campaignMode%"=="trial-local" (
    pause
) else if errorlevel 1 pause
