@echo off
setlocal
cd /d "%~dp0"
set "MODE=fast"
if /i "%~1"=="deep" set "MODE=deep"
if not "%~1"=="" if /i not "%~1"=="deep" if /i not "%~1"=="fast" exit /b 2
if not exist "build\%MODE%" mkdir "build\%MODE%"
if exist "build\%MODE%\pass.txt" del /q "build\%MODE%\pass.txt"
if exist "build\%MODE%\pass.txt" exit /b 1
call "%~dp0..\board\vivado_env.cmd"
if errorlevel 1 goto fail
call vivado -mode batch -source board/build.tcl -tclargs %MODE%
if errorlevel 1 goto fail
if not exist "build\%MODE%\pass.txt" goto fail
if not exist "build\%MODE%\lutbook.bit" goto fail
echo PASS timing checked, program %CD%\build\%MODE%\lutbook.bit
exit /b 0
:fail
echo FAIL no new timing-checked image. Read vivado.log.
exit /b 1
