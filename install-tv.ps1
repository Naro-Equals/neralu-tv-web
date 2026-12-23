# Neralu TV Launcher v2.2.0 - Instalador Automatico Wi-Fi para Windows PowerShell 5.1 / 7+
# Ejecucion en 1 sola linea:
#   irm https://naro-equals.github.io/neralu-tv-web/install-tv.ps1 | iex

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$appVersion = '2.2.0'
$appId      = 'com.MundoN.NeraluTVLauncher'
$mainAct    = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.MainActivity'
$a11y       = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluRemoteAccessibilityService'
$media      = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluMediaSessionListenerService'

$manualIp   = if ($env:NERALU_TV_IP)       { $env:NERALU_TV_IP.Trim() } else { 'AUTO' }
$port       = if ($env:NERALU_TV_PORT)     { [int]$env:NERALU_TV_PORT } else { 5555 }
$apkUrl     = if ($env:NERALU_APK_URL)     { $env:NERALU_APK_URL.Trim() } else { "https://naro-equals.github.io/neralu-tv-web/downloads/Neralu-TV-Launcher-v$appVersion-release.apk" }
$doInstall  = if ($env:NERALU_DO_INSTALL)  { $env:NERALU_DO_INSTALL -eq 'true' } else { $true }
$doPerms    = if ($env:NERALU_DO_PERMS)    { $env:NERALU_DO_PERMS -eq 'true' } else { $true }
$doServices = if ($env:NERALU_DO_SERVICES) { $env:NERALU_DO_SERVICES -eq 'true' } else { $true }
$doHome     = if ($env:NERALU_DO_HOME)     { $env:NERALU_DO_HOME -eq 'true' } else { $true }
$doLock     = if ($env:NERALU_DO_LOCK)     { $env:NERALU_DO_LOCK -eq 'true' } else { $false }
$doRestore  = if ($env:NERALU_DO_RESTORE)  { $env:NERALU_DO_RESTORE -eq 'true' } else { $false }

$stockPkgs = @(
    'com.google.android.apps.tv.launcherx',
    'com.google.android.tvlauncher',
    'com.google.android.leanbacklauncher',
    'com.mitv.tvhome',
    'com.xiaomi.mitv.tvhome',
    'com.xiaomi.tv.launcher'
)

try { $Host.UI.RawUI.WindowTitle = "Neralu TV Launcher v$appVersion - Instalador Automatico Wi-Fi" } catch {}

Write-Host ''
Write-Host "=== Neralu TV Launcher v$appVersion ($appId) ===" -ForegroundColor Cyan

# 1) Localizar o descargar ADB oficial de Google
$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb) {
    $localAdb = Join-Path $env:TEMP 'neralu-adb\platform-tools\adb.exe'
    if (-not (Test-Path $localAdb)) {
        Write-Host '[1/5] Descargando ADB oficial de Google (solo la primera vez)...' -ForegroundColor Yellow
        $zip = Join-Path $env:TEMP 'platform-tools.zip'
        Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip
        Expand-Archive -Path $zip -DestinationPath (Join-Path $env:TEMP 'neralu-adb') -Force
    }
    $adb = $localAdb
}

function Test-AdbDeviceReady {
    param([string]$AdbPath, [string]$Serial)
    $lines = & $AdbPath devices 2>$null
    foreach ($line in $lines) {
        if ($line -match "^$([regex]::Escape($Serial))\s+device(\s|$)") { return 'device' }
        if ($line -match "^$([regex]::Escape($Serial))\s+unauthorized(\s|$)") { return 'unauthorized' }
    }
    return 'offline'
}

function Find-TvOnWifi {
    param([int]$TargetPort)
    Write-Host "[1/5] Buscando Android TV en tu red Wi-Fi (puerto $TargetPort)..." -ForegroundColor Yellow
    $subnets = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -match '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)' } |
        ForEach-Object { ($_.IPAddress -split '\.')[0..2] -join '.' } |
        Select-Object -Unique

    $found = @()
    foreach ($sub in $subnets) {
        $tasks = @()
        for ($i = 1; $i -le 254; $i++) {
            $cand = "$sub.$i"
            $client = New-Object System.Net.Sockets.TcpClient
            $ar = $client.BeginConnect($cand, $TargetPort, $null, $null)
            $tasks += [PSCustomObject]@{ Ip = $cand; Client = $client; Ar = $ar }
        }
        Start-Sleep -Milliseconds 1000
        foreach ($t in $tasks) {
            if ($t.Ar.IsCompleted -and $t.Client.Connected) {
                $found += $t.Ip
            }
            try { $t.Client.Close() } catch {}
        }
    }
    return @($found | Select-Object -Unique)
}

# 2) Detectar y conectar con el televisor (con auto-recuperacion si la IP manual fallo)
$target = $null
if ($manualIp -and $manualIp.ToUpper() -ne 'AUTO') {
    $candidate = if ($manualIp -match ':\d+$') { $manualIp } else { "${manualIp}:${port}" }
    Write-Host "[2/5] Probando conexion con $candidate..." -ForegroundColor Cyan
    & $adb connect $candidate | Out-Null
    $st = Test-AdbDeviceReady -AdbPath $adb -Serial $candidate
    if ($st -eq 'device' -or $st -eq 'unauthorized') {
        $target = $candidate
    } else {
        Write-Host "[AVISO] No respondio $candidate. Buscando la IP real de tu TV automaticamente..." -ForegroundColor Yellow
    }
}

if (-not $target) {
    $existingLine = (& $adb devices 2>$null | Select-String '^\S+\s+device$' | Select-Object -First 1)
    if ($existingLine) {
        $target = ($existingLine.Line -split '\s+')[0].Trim()
        Write-Host "[1/5] TV ya conectado por ADB: $target" -ForegroundColor Green
    }
}

if (-not $target) {
    $foundIps = Find-TvOnWifi -TargetPort $port
    if ($foundIps.Count -eq 1) {
        $target = "$($foundIps[0]):$port"
        Write-Host "[OK] TV detectado automaticamente: $target" -ForegroundColor Green
    } elseif ($foundIps.Count -gt 1) {
        Write-Host 'Se encontraron varios dispositivos con ADB Wi-Fi:' -ForegroundColor Cyan
        for ($k = 0; $k -lt $foundIps.Count; $k++) {
            Write-Host "  [$($k + 1)] $($foundIps[$k])"
        }
        $sel = Read-Host 'Elige numero (Enter = 1)'
        if (-not $sel) { $sel = '1' }
        $idx = [int]$sel - 1
        if ($idx -lt 0 -or $idx -ge $foundIps.Count) { $idx = 0 }
        $target = "$($foundIps[$idx]):$port"
    } else {
        $typed = Read-Host "No se encontro TV con puerto $port abierto. Escribe la IP de tu TV (ej. 192.168.100.5)"
        if ($typed) {
            $typed = $typed.Trim()
            $target = if ($typed -match ':\d+$') { $typed } else { "${typed}:${port}" }
        }
    }
}

if (-not $target) {
    Write-Host 'ERROR: Cancelado por falta de IP del televisor.' -ForegroundColor Red
    return
}

if ($target -match ':\d+$') {
    Write-Host "[2/5] Conectando a $target (acepta el aviso en la pantalla del TV si aparece)..." -ForegroundColor Cyan
    & $adb connect $target | Out-Null
}

$deviceState = Test-AdbDeviceReady -AdbPath $adb -Serial $target
if ($deviceState -eq 'unauthorized') {
    Write-Host '>> Acepta "Permitir depuracion USB" en tu televisor (esperando 20s)...' -ForegroundColor Yellow
    for ($w = 0; $w -lt 10; $w++) {
        Start-Sleep -Seconds 2
        $deviceState = Test-AdbDeviceReady -AdbPath $adb -Serial $target
        if ($deviceState -eq 'device') { break }
    }
}

if ($deviceState -ne 'device') {
    Write-Host "ERROR: No se pudo conectar con $target (estado: $deviceState)." -ForegroundColor Red
    Write-Host 'Verifica que el TV este encendido en la misma red Wi-Fi y con Depuracion ADB activa.' -ForegroundColor Yellow
    return
}

$tvModel = (& $adb -s $target shell getprop ro.product.model 2>$null | Out-String).Trim()
if ($tvModel) {
    Write-Host "[OK] Conectado a $tvModel ($target)" -ForegroundColor Green
}

if ($doRestore) {
    Write-Host 'Restaurando launchers originales de fabrica...' -ForegroundColor Yellow
    foreach ($p in $stockPkgs) {
        & $adb -s $target shell pm enable $p 2>$null | Out-Null
        & $adb -s $target shell pm install-existing $p 2>$null | Out-Null
    }
    Write-Host 'Launchers originales restaurados correctamente.' -ForegroundColor Green
    return
}

# 3) Descargar y verificar APK real v2.2.0
if ($doInstall) {
    $apkFile = Join-Path $env:TEMP "Neralu-TV-Launcher-v$appVersion-release.apk"
    $downloadUri = if ($apkUrl -match '\?') { "${apkUrl}&v=$appVersion" } else { "${apkUrl}?v=$appVersion" }
    Write-Host "[3/5] Descargando APK oficial v$appVersion..." -ForegroundColor Cyan
    Invoke-WebRequest -UseBasicParsing -Uri $downloadUri -OutFile $apkFile
    $size = (Get-Item $apkFile).Length
    if ($size -lt 10000000) {
        Write-Host "ERROR: APK descargado invalido ($size bytes). Verifica tu conexion a Internet." -ForegroundColor Red
        return
    }
    Write-Host ("[3/5] Instalando APK v$appVersion (" + [math]::Round($size / 1MB, 1) + ' MB) en el TV...') -ForegroundColor Cyan
    & $adb -s $target install -r -g $apkFile
    if ($LASTEXITCODE -ne 0) {
        & $adb -s $target install -r $apkFile
    }
    $pkgPath = (& $adb -s $target shell pm path $appId 2>$null | Out-String).Trim()
    if (-not ($pkgPath -match 'package:')) {
        Write-Host "ERROR: No se pudo instalar $appId en el televisor." -ForegroundColor Red
        return
    }
    $verInfo = (& $adb -s $target shell dumpsys package $appId 2>$null | Select-String 'versionName=' | Select-Object -First 1)
    if ($verInfo) {
        Write-Host ("[OK] Verificado en TV: " + $verInfo.Line.Trim()) -ForegroundColor Green
    }
}

# 4) Aplicar permisos y servicios (silenciando avisos de versiones Android que no tengan algun permiso)
if ($doPerms) {
    Write-Host '[4/5] Aplicando permisos automaticos compatibles con tu Android TV...' -ForegroundColor Cyan
    & $adb -s $target shell appops set $appId GET_USAGE_STATS allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId WRITE_SETTINGS allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId SYSTEM_ALERT_WINDOW allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId ACCESS_RESTRICTED_SETTINGS allow 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId android.permission.WRITE_SECURE_SETTINGS 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId android.permission.POST_NOTIFICATIONS 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId com.android.providers.tv.permission.READ_EPG_DATA 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId com.android.providers.tv.permission.WRITE_EPG_DATA 2>$null | Out-Null
}

if ($doServices) {
    & $adb -s $target shell settings put secure enabled_accessibility_services $a11y 2>$null | Out-Null
    & $adb -s $target shell settings put secure accessibility_enabled 1 2>$null | Out-Null
    & $adb -s $target shell cmd notification allow_listener $media 2>$null | Out-Null
}

# 5) Fijar Neralu TV como pantalla de Inicio y abrirlo
if ($doHome) {
    Write-Host '[5/5] Fijando Neralu TV Launcher como Inicio...' -ForegroundColor Cyan
    & $adb -s $target shell cmd role add-role-holder android.app.role.HOME $appId 2>$null | Out-Null
    & $adb -s $target shell pm set-home-activity $mainAct 2>$null | Out-Null
}

if ($doLock) {
    $check = (& $adb -s $target shell pm path $appId 2>$null | Out-String)
    if ($check -match 'package:') {
        Write-Host '[Anti-Brick OK] Desactivando launcher stock de forma reversible...' -ForegroundColor Yellow
        foreach ($p in $stockPkgs) {
            & $adb -s $target shell pm disable-user --user 0 $p 2>$null | Out-Null
        }
    }
}

if ($doHome) {
    & $adb -s $target shell am start -n $mainAct 2>$null | Out-Null
}

Write-Host ''
Write-Host "LISTO! Neralu TV Launcher v$appVersion instalado y ejecutandose en $target." -ForegroundColor Green
Write-Host 'Consejo: en la pantalla de Inicio del TV, pulsa "Sincronizar videos TV" y acepta el aviso USB una sola vez.' -ForegroundColor Cyan
