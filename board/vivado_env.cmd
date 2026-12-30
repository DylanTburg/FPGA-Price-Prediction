@echo off
rem Run in the caller's environment so Vivado and XSim remain on PATH.
if defined LUTBOOK_SETTINGS goto configured
where vivado.bat >nul 2>nul
if not errorlevel 1 exit /b 0
if defined XILINX_VIVADO if exist "%XILINX_VIVADO%\settings64.bat" set "LUTBOOK_SETTINGS=%XILINX_VIVADO%\settings64.bat"
if defined LUTBOOK_SETTINGS goto configured
for %%D in ("%~d0\Vivado\2022.1" "%~d0\Xilinx\Vivado\2022.1" "%SystemDrive%\Xilinx\Vivado\2022.1") do if not defined LUTBOOK_SETTINGS if exist "%%~D\settings64.bat" set "LUTBOOK_SETTINGS=%%~D\settings64.bat"
:configured
if not defined LUTBOOK_SETTINGS goto missing
if not exist "%LUTBOOK_SETTINGS%" goto missing
call "%LUTBOOK_SETTINGS%"
if errorlevel 1 exit /b 1
where vivado.bat >nul 2>nul
if not errorlevel 1 exit /b 0
:missing
echo Set LUTBOOK_SETTINGS to your full Vivado settings64.bat path or use Vivado Command Prompt.
exit /b 1
