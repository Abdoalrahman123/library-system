@echo off
setlocal
cd /d "%~dp0"
set "NET=%SystemRoot%\Microsoft.NET\Framework64\v4.0.30319"
if not exist "%NET%\csc.exe" set "NET=%SystemRoot%\Microsoft.NET\Framework\v4.0.30319"
"%NET%\csc.exe" /nologo /target:winexe /out:Pickup.exe /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll /r:System.Security.dll /r:"%NET%\WPF\WindowsBase.dll" /r:"%NET%\WPF\UIAutomationClient.dll" /r:"%NET%\WPF\UIAutomationTypes.dll" Pickup.cs
if errorlevel 1 goto error
start "" /wait "Pickup.exe" --test
if errorlevel 1 goto error
if /i "%~1"=="test" exit /b 0
start "" "Pickup.exe"
exit /b 0
:error
echo Build or self-test failed. Requires Windows 10/11 and .NET Framework 4.8.
if /i not "%~1"=="test" pause
exit /b 1
