@echo off
setlocal
set ROOT=%~dp0..
set CSC=%SystemRoot%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" set CSC=%SystemRoot%\Microsoft.NET\Framework\v4.0.30319\csc.exe
if not exist "%CSC%" (
    echo ERROR: .NET Framework csc.exe not found.
    pause
    exit /b 1
)

echo Building windows\AgentMITM.exe ...
"%CSC%" /nologo /target:winexe /optimize+ ^
  /r:System.Windows.Forms.dll ^
  /r:System.Drawing.dll ^
  /out:"%~dp0AgentMITM.exe" ^
  "%~dp0TrayApp.cs"

if errorlevel 1 (
    echo Build failed!
    pause
    exit /b 1
)

echo Built successfully: %~dp0AgentMITM.exe
echo Launching tray app...
start "" "%~dp0AgentMITM.exe"
endlocal
