@echo off
setlocal
cd /d "%~dp0"
if "%~1"=="" (
 echo Usage: run.cmd COM3 [fast/deep/125/six/eight/ten/twelve]
 exit /b 2
)
if not exist ".board\Scripts\python.exe" py -3 -m venv .board
if not exist ".board\Scripts\python.exe" exit /b 1
.board\Scripts\python.exe -c "import serial" >nul 2>nul
if errorlevel 1 .board\Scripts\python.exe -m pip install pyserial==3.5
.board\Scripts\python.exe tools\board.py %*
exit /b %errorlevel%
