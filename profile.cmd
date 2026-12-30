@echo off
setlocal
cd /d "%~dp0"
call "%~dp0board\vivado_env.cmd"
if errorlevel 1 exit /b 1
py -3 tools\profile_board.py
exit /b %errorlevel%
