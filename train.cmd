@echo off
setlocal
cd /d "%~dp0"
if not exist .ml\Scripts\python.exe py -3 -m venv .ml
if not exist .ml\Scripts\python.exe exit /b 1
set "PY=.ml\Scripts\python.exe"
"%PY%" -m pip install --only-binary=:all: -r requirements.txt
if errorlevel 1 exit /b 1
"%PY%" tools\train.py
if errorlevel 1 exit /b 1
"%PY%" tools\generate.py
if errorlevel 1 exit /b 1
"%PY%" tools\evaluate.py
if errorlevel 1 exit /b 1
"%PY%" tools\verify.py
if errorlevel 1 exit /b 1
echo PASS. Generated model and fixtures refreshed. Rebuild CPU and FPGA before testing.
