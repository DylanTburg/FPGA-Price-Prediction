@echo off
setlocal
cd /d "%~dp0"
if /i "%~1"=="twelve" goto twelve
if /i "%~1"=="twelve125" goto twelve
set "MODE=fast"
set "OUT=quad"
if /i "%~1"=="deep" set "OUT=quad_deep"
if "%~1"=="125" set "MODE=125"
if "%~1"=="125" set "OUT=quad125"
if /i "%~1"=="deep" set "MODE=deep"
if not "%~1"=="" if /i not "%~1"=="deep" if /i not "%~1"=="fast" if not "%~1"=="125" if /i not "%~1"=="six" if /i not "%~1"=="eight" if /i not "%~1"=="ten" exit /b 2
if /i "%~1"=="six" set "MODE=six"
if /i "%~1"=="six" set "OUT=six125"
if /i "%~1"=="eight" set "MODE=eight"
if /i "%~1"=="eight" set "OUT=eight125"
if /i "%~1"=="ten" set "MODE=ten"
if /i "%~1"=="ten" set "OUT=ten125"
if not exist "build\%OUT%" mkdir "build\%OUT%"
if exist "build\%OUT%\pass.txt" del /q "build\%OUT%\pass.txt"
if exist "build\%OUT%\pass.txt" exit /b 1
if "%MODE%"=="eight" (
 py -3 tools\compact.py
 if errorlevel 1 exit /b 1
)
if "%MODE%"=="ten" (
 py -3 tools\compact.py --ten
 if errorlevel 1 exit /b 1
)
call "%~dp0board\vivado_env.cmd"
if errorlevel 1 goto fail
if "%MODE%"=="ten" py -3 tools\ten_reports.py start
if errorlevel 1 goto fail
call vivado -mode batch -source board/build.tcl -tclargs %MODE%
if errorlevel 1 goto fail
if not exist "build\%OUT%\pass.txt" goto fail
if not exist "build\%OUT%\lutbook.bit" goto fail
echo PASS timing checked, program %CD%\build\%OUT%\lutbook.bit
exit /b 0
:fail
if "%MODE%"=="ten" py -3 tools\ten_reports.py collect
echo FAIL no new timing-checked image. Read vivado.log.
exit /b 1

:twelve
call "%~dp0board\vivado_env.cmd"
if errorlevel 1 exit /b 1
py -3 tools\build_twelve.py %1
exit /b %errorlevel%
