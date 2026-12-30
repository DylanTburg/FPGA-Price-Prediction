@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0"
if "%~1"=="" goto usage
if /i "%~1"=="prepare" goto prep
if /i "%~1"=="build" goto build
if /i "%~1"=="ethernet" goto build
if /i "%~1"=="serve" goto simple
if /i "%~1"=="board" goto board
if /i "%~1"=="collect" goto simple
if /i "%~1"=="gpu" if defined CUDA_PATH set "PATH=%CUDA_PATH%\bin;%PATH%"
where cl.exe >nul 2>nul
if not errorlevel 1 if /i "%VSCMD_ARG_TGT_ARCH%"=="x64" goto launch
set "VSF=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSF%" goto missing
if not exist "build\path" mkdir "build\path"
if not exist "build\path" exit /b 1
rem Call vswhere directly. Nested CMD quoting can split the Program Files path.
set "VSPATH="
set "VSLIST=build\path\vswhere-%RANDOM%-%RANDOM%.txt"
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
py -3 path\run.py %*
exit /b %errorlevel%
:lookupfailed
del /q "%VSLIST%" >nul 2>nul
echo Visual Studio lookup failed.
:missing
echo Could not initialize Visual Studio 2022 x64 C++ tools.
echo Open x64 Native Tools Command Prompt for VS 2022 and run quote.cmd again.
exit /b 1
:prep
if not exist ".ml\Scripts\python.exe" py -3 -m venv .ml
if not exist ".ml\Scripts\python.exe" exit /b 1
.ml\Scripts\python.exe -c "import numpy,pandas" >nul 2>nul
if errorlevel 1 .ml\Scripts\python.exe -m pip install numpy pandas
.ml\Scripts\python.exe path\run.py %*
exit /b %errorlevel%
:board
if not exist ".board\Scripts\python.exe" py -3 -m venv .board
if not exist ".board\Scripts\python.exe" exit /b 1
.board\Scripts\python.exe -c "import serial" >nul 2>nul
if errorlevel 1 .board\Scripts\python.exe -m pip install pyserial==3.5
.board\Scripts\python.exe path\run.py %*
exit /b %errorlevel%
:build
call board\vivado_env.cmd
if errorlevel 1 exit /b 1
:simple
py -3 path\run.py %*
exit /b %errorlevel%
:usage
echo quote.cmd prepare [--synthetic] / cpu [2] / clang [2] / gpu / build / board [COM3] / collect / ethernet / serve cpu or gpu
exit /b 2
