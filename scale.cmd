@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0"
where cl.exe >nul 2>nul
if not errorlevel 1 if /i "%VSCMD_ARG_TGT_ARCH%"=="x64" goto launch
set "VSF=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSF%" goto missing
if not exist "build\scale" mkdir "build\scale"
if not exist "build\scale" exit /b 1
rem Call vswhere directly. Nested CMD quoting can split the Program Files path.
set "VSPATH="
set "VSLIST=build\scale\vswhere-%RANDOM%-%RANDOM%.txt"
"%VSF%" -latest -version "[17.0,18.0)" -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath > "%VSLIST%"
if errorlevel 1 goto lookupfailed
set /p "VSPATH="<"%VSLIST%"
del /q "%VSLIST%" >nul 2>nul
if not defined VSPATH goto missing
if not exist "%VSPATH%\VC\Auxiliary\Build\vcvars64.bat" goto missing
call "%VSPATH%\VC\Auxiliary\Build\vcvars64.bat"
if errorlevel 1 goto missing
:launch
where cl.exe >nul 2>nul
if errorlevel 1 goto missing
py -3 tools\scale.py %*
exit /b %errorlevel%
:lookupfailed
del /q "%VSLIST%" >nul 2>nul
echo Visual Studio lookup failed.
:missing
echo Could not initialize Visual Studio 2022 x64 C++ tools.
echo Open x64 Native Tools Command Prompt for VS 2022 and run scale.cmd again.
exit /b 1
