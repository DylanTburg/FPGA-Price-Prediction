@echo off
setlocal
cd /d "%~dp0"
set "OPT="
set "MODE=fast"
if /i "%~1"=="deep" set "MODE=deep"
if /i "%~1"=="deep" set "OPT=-d DEEP"
if not exist build mkdir build
call "%~dp0..\board\vivado_env.cmd"
if errorlevel 1 goto fail
call xvlog -sv %OPT% sim\lut6.v generated\predictor.v rtl\uart.v rtl\replay.v sim\predictor_tb.sv sim\replay_tb.sv
if errorlevel 1 goto fail
call :test predictor_tb
if errorlevel 1 goto fail
call :test replay_tb
if errorlevel 1 goto fail
echo PASS %MODE% predictor and serial simulation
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
