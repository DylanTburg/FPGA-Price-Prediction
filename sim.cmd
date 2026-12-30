@echo off
setlocal
cd /d "%~dp0"
if /i "%~1"=="twelve" (
 call "%~f0" twelve150
 if errorlevel 1 exit /b 1
 call "%~f0" twelve125
 if errorlevel 1 exit /b 1
 exit /b 0
)
set "OPT="
set "MODE=fast"
if not "%~1"=="" if /i not "%~1"=="deep" if /i not "%~1"=="fast" if not "%~1"=="125" if /i not "%~1"=="six" if /i not "%~1"=="eight" if /i not "%~1"=="ten" if /i not "%~1"=="twelve150" if /i not "%~1"=="twelve125" exit /b 2
if "%~1"=="125" set "MODE=125"
if "%~1"=="125" set "OPT=-d CLOCK125"
if /i "%~1"=="deep" set "MODE=deep"
if /i "%~1"=="deep" set "OPT=-d DEEP"
if /i "%~1"=="six" set "MODE=six"
if /i "%~1"=="six" set "OPT=-d CLOCK125 -d SIX"
set "PRED=generated\predictor.v"
if /i "%~1"=="eight" (
 set "MODE=eight"
 set "OPT=-d CLOCK125 -d EIGHT"
 set "PRED=generated\compact.v"
 py -3 tools\compact.py
 if errorlevel 1 exit /b 1
)
if /i "%~1"=="ten" (
 set "MODE=ten"
 set "OPT=-d CLOCK125 -d TEN"
 set "PRED=generated\ten.v"
 py -3 tools\compact.py --ten
 if errorlevel 1 exit /b 1
)
if /i "%~1"=="twelve150" set "MODE=twelve150"
if /i "%~1"=="twelve125" set "MODE=twelve125"
if "%MODE:~0,6%"=="twelve" (
 set "OPT=-d CLOCK%MODE:~6% -d TWELVE"
 set "PRED=generated\twelve.v"
 py -3 tools\compact.py --twelve
 if errorlevel 1 exit /b 1
)
if not exist build mkdir build
call "%~dp0board\vivado_env.cmd"
if errorlevel 1 goto fail
call xvlog -sv %OPT% sim\lut6.v "%PRED%" rtl\uart.v rtl\replay.v sim\predictor_tb.sv sim\replay_tb.sv sim\quad_tb.sv sim\reset_tb.sv
if errorlevel 1 goto fail
call :test reset_tb
if errorlevel 1 goto fail
call :test predictor_tb
if errorlevel 1 goto fail
call :test quad_tb
if errorlevel 1 goto fail
call :test replay_tb
if errorlevel 1 goto fail
echo PASS %MODE% predictor, banks and serial simulation
exit /b 0
:test
set "SNAP=lb_%MODE%_%1"
call xelab %1 -s %SNAP% -timescale 1ns/1ps
if errorlevel 1 exit /b 1
if exist "build\%SNAP%.log" del /q "build\%SNAP%.log"
call xsim %SNAP% -R -log "build\%SNAP%.log"
if errorlevel 1 exit /b 1
findstr /c:"PASS " "build\%SNAP%.log" >nul
if errorlevel 1 exit /b 1
exit /b 0
:fail
echo FAIL simulation
exit /b 1
