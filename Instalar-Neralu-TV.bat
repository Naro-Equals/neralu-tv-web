@echo off
setlocal
chcp 65001 >nul
title Neralu TV Launcher v2.2.4 - Instalador Automatico Multi-TV Wi-Fi
set "NERALU_FROM_BAT=true"
echo.
echo ================================================================
echo   Neralu TV Launcher v2.2.4 - Instalador Automatico Wi-Fi
echo   Escanea TODOS los TVs y dispositivos de tu red Wi-Fi
echo ================================================================
echo.
set "PS_URL=https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.4b"
set "PS_SCRIPT=%TEMP%\neralu-install-tv.ps1"
if exist "%PS_SCRIPT%" del /f /q "%PS_SCRIPT%" >nul 2>&1
echo Descargando motor de instalacion Wi-Fi...
where curl.exe >nul 2>&1 && curl.exe -fsSL "%PS_URL%" -o "%PS_SCRIPT%"
if not exist "%PS_SCRIPT%" (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -UseBasicParsing -Uri $env:PS_URL -OutFile $env:PS_SCRIPT"
)
if not exist "%PS_SCRIPT%" (
  echo.
  echo [ERROR] No se pudo descargar install-tv.ps1. Verifica tu conexion a Internet.
  goto :END
)
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%"
:END
echo.
pause
endlocal
