@echo off
setlocal
chcp 65001 >nul
title Neralu TV Launcher v2.2.4 - Instalador Automatico Multi-TV Wi-Fi
echo.
echo ================================================================
echo   Neralu TV Launcher v2.2.4 - Instalador Automatico Wi-Fi
echo   Detecta TODOS los Android TV en tu red y los actualiza
echo ================================================================
echo.
echo Descargando motor de instalacion Wi-Fi...
set "PS_SCRIPT=%TEMP%\neralu-install-tv.ps1"
if exist "%PS_SCRIPT%" del /f /q "%PS_SCRIPT%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -UseBasicParsing -Uri 'https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.4' -OutFile $env:PS_SCRIPT"
if not exist "%PS_SCRIPT%" (
  where curl.exe >nul 2>&1 && curl.exe -fsSL "https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.4" -o "%PS_SCRIPT%"
)
if not exist "%PS_SCRIPT%" (
  echo.
  echo [ERROR] No se pudo descargar install-tv.ps1. Verifica tu conexion a Internet.
  echo.
  pause
  exit /b 1
)
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%"
echo.
pause
endlocal
