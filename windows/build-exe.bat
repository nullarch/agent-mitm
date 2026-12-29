@echo off
setlocal
rem /silent: no pause and no launch (used by Start-AgentMITM.vbs, whose hidden window nobody could close)
set SILENT=
if /i "%~1"=="/silent" set SILENT=1
set ROOT=%~dp0..
set CSC=%SystemRoot%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" set CSC=%SystemRoot%\Microsoft.NET\Framework\v4.0.30319\csc.exe
if not exist "%CSC%" (
    echo ERROR: .NET Framework csc.exe not found.
    if not defined SILENT pause
    exit /b 1
)

echo Building windows\AgentMITM.exe ...
"%CSC%" /nologo /target:winexe /optimize+ ^
  /r:System.Windows.Forms.dll ^
  /r:System.Drawing.dll ^
  /out:"%~dp0AgentMITM.exe" ^
  "%~dp0TrayApp.cs"

if errorlevel 1 (
    echo Build failed! If Agent MITM is running, quit it from the tray and try again.
    if not defined SILENT pause
    exit /b 1
)

echo Built successfully: %~dp0AgentMITM.exe
if defined SILENT exit /b 0
echo Launching tray app...
start "" "%~dp0AgentMITM.exe"
endlocal
