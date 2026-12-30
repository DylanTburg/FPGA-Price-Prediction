@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0"
where nvcc >nul 2>nul
if not errorlevel 1 goto compiler
if defined CUDA_PATH if exist "%CUDA_PATH%\bin\nvcc.exe" set "PATH=%CUDA_PATH%\bin;%PATH%"
where nvcc >nul 2>nul
if not errorlevel 1 goto compiler
echo CUDA Toolkit compiler nvcc was not found. Install the NVIDIA CUDA Toolkit for Windows with the CUDA compiler, then reopen CMD.
echo https://developer.nvidia.com/cuda-downloads
exit /b 1
:compiler
where cl.exe >nul 2>nul
if not errorlevel 1 if /i "%VSCMD_ARG_TGT_ARCH%"=="x64" goto launch
set "VSF=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSF%" goto missing
if not exist "build\gpu" mkdir "build\gpu"
if not exist "build\gpu" exit /b 1
rem Call vswhere directly. Nested CMD quoting can split the Program Files path.
set "VSPATH="
set "VSLIST=build\gpu\vswhere-%RANDOM%-%RANDOM%.txt"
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
echo Using MSVC x64 and CUDA
where cl.exe
where nvcc.exe
py -3 tools\gpu.py %*
exit /b %errorlevel%
:lookupfailed
del /q "%VSLIST%" >nul 2>nul
echo Visual Studio lookup failed.
:missing
echo Could not initialize Visual Studio 2022 x64 C++ tools.
echo Open x64 Native Tools Command Prompt for VS 2022 and run gpu.cmd again.
exit /b 1
