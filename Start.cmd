@echo off
setlocal
pushd "%~dp0" || exit /b 1
python -B tools\pack.py && python -B host\server.py %*
if errorlevel 1 pause
popd
