# Neralu TV Launcher v2.2.2 - Instalador Automatico Wi-Fi para Windows PowerShell 5.1 / 7+
# Ejecucion en 1 sola linea:
#   irm 'https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.2' | iex

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$appVersion = '2.2.2'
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

# Nunca desactiva Couch TV ni Claro TV: solo launchers stock de fabrica (y 100% reversible)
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
$androidRel = (& $adb -s $target shell getprop ro.build.version.release 2>$null | Out-String).Trim()
if ($tvModel) {
    Write-Host "[OK] Conectado a $tvModel (Android $androidRel) en $target" -ForegroundColor Green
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

# 3) Verificar automaticamente version.json en GitHub Pages vs version instalada en el TV
if ($doInstall) {
    $forceInstall = ($env:NERALU_FORCE_INSTALL -eq 'true')
    $manifestUrl = 'https://naro-equals.github.io/neralu-tv-web/version.json?ts=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $remoteCode = 6
    try {
        $manifest = Invoke-RestMethod -UseBasicParsing -Uri $manifestUrl -TimeoutSec 8
        if ($manifest.versionCode) { $remoteCode = [int]$manifest.versionCode }
        if ($manifest.versionName) { $appVersion = [string]$manifest.versionName }
        if (-not $env:NERALU_APK_URL -and $manifest.apkUrl) { $apkUrl = [string]$manifest.apkUrl }
    } catch {}

    $tvDump = (& $adb -s $target shell dumpsys package $appId 2>$null | Out-String)
    $tvCode = 0
    $tvName = ''
    if ($tvDump -match 'versionCode=(\d+)') { $tvCode = [int]$Matches[1] }
    if ($tvDump -match 'versionName=([^\s]+)') { $tvName = $Matches[1].Trim() }

    $needsApkPush = $forceInstall -or ($tvCode -lt $remoteCode)
    if (-not $needsApkPush) {
        Write-Host "[3/5] Tu TV ya esta actualizado en v$tvName (code $tvCode >= $remoteCode). Omitiendo descarga duplicada." -ForegroundColor Green
    } else {
        if ($tvCode -gt 0) {
            Write-Host "[3/5] Actualizacion detectada: TV tiene v$tvName (code $tvCode) -> enviando v$appVersion (code $remoteCode)..." -ForegroundColor Yellow
        } else {
            Write-Host "[3/5] Instalacion nueva: descargando APK oficial v$appVersion..." -ForegroundColor Cyan
        }
        $apkFile = Join-Path $env:TEMP "Neralu-TV-Launcher-v$appVersion-release.apk"
        $downloadUri = if ($apkUrl -match '\?') { "${apkUrl}&v=$appVersion" } else { "${apkUrl}?v=$appVersion" }
        Invoke-WebRequest -UseBasicParsing -Uri $downloadUri -OutFile $apkFile
        $size = (Get-Item $apkFile).Length
        if ($size -lt 10000000) {
            Write-Host "ERROR: APK descargado invalido ($size bytes). Verifica tu conexion a Internet." -ForegroundColor Red
            return
        }
        if ($manifest -and $manifest.sha256 -and -not $env:NERALU_APK_URL) {
            $expectedHash = ([string]$manifest.sha256).Trim().ToLower()
            $actualHash = (Get-FileHash -Path $apkFile -Algorithm SHA256).Hash.ToLower()
            if ($actualHash -ne $expectedHash) {
                Write-Host "ERROR CRITICO: SHA256 del APK descargado no coincide con version.json (esperado: $expectedHash, actual: $actualHash). Abortando." -ForegroundColor Red
                return
            }
            Write-Host "[OK] SHA256 verificado correctamente." -ForegroundColor Green
        }
        Write-Host ("[3/5] Enviando e instalando APK v$appVersion (" + [math]::Round($size / 1MB, 1) + ' MB) en el TV...') -ForegroundColor Cyan
        $installOut = (& $adb -s $target install -r -g $apkFile 2>&1 | Out-String)
        if ($installOut -notmatch 'Success' -and $installOut -notmatch 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
            $installOut = (& $adb -s $target install -r $apkFile 2>&1 | Out-String)
        }

        if ($installOut -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
            Write-Host '[AVISO] La version anterior tiene una firma distinta (INSTALL_FAILED_UPDATE_INCOMPATIBLE).' -ForegroundColor Yellow
            Write-Host '[Anti-Brick] Asegurando launchers de fabrica antes de migrar firma (1 sola vez)...' -ForegroundColor Yellow
            foreach ($p in $stockPkgs) {
                & $adb -s $target shell pm enable $p 2>$null | Out-Null
            }
            Write-Host "[3/5] Desinstalando firma antigua y reinstalando v$appVersion limpio..." -ForegroundColor Yellow
            & $adb -s $target uninstall $appId 2>&1 | Out-Null
            $installOut = (& $adb -s $target install -g $apkFile 2>&1 | Out-String)
            if ($installOut -notmatch 'Success') {
                $installOut = (& $adb -s $target install $apkFile 2>&1 | Out-String)
            }
        }

        if ($installOut -notmatch 'Success') {
            Write-Host 'ERROR CRITICO: adb install fallo y se detuvo el instalador (NO se aplicaron pasos 4 y 5).' -ForegroundColor Red
            Write-Host $installOut.Trim() -ForegroundColor Red
            return
        }

        $verifyDump = (& $adb -s $target shell dumpsys package $appId 2>$null | Out-String)
        $finalCode = 0
        $finalName = ''
        if ($verifyDump -match 'versionCode=(\d+)') { $finalCode = [int]$Matches[1] }
        if ($verifyDump -match 'versionName=([^\s]+)') { $finalName = $Matches[1].Trim() }
        if ($finalCode -lt $remoteCode) {
            Write-Host "ERROR CRITICO: El TV sigue en v$finalName (code $finalCode) en lugar de v$appVersion (code $remoteCode). Abortando." -ForegroundColor Red
            return
        }
        Write-Host "[OK] Verificado en TV: versionName=$finalName (versionCode=$finalCode)" -ForegroundColor Green
    }
}

# 4) Aplicar TODOS los permisos compatibles (incluye READ_TV_LISTINGS + anti-cierre Xiaomi/TCL + coexistencia Couch TV)
if ($doPerms) {
    Write-Host '[4/5] Aplicando permisos TV completos (Seguir viendo, EPG, anti-cierre OEM)...' -ForegroundColor Cyan
    & $adb -s $target shell appops set $appId GET_USAGE_STATS allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId WRITE_SETTINGS allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId SYSTEM_ALERT_WINDOW allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId ACCESS_RESTRICTED_SETTINGS allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId AUTO_START allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId RUN_IN_BACKGROUND allow 2>$null | Out-Null
    & $adb -s $target shell appops set $appId RUN_ANY_IN_BACKGROUND allow 2>$null | Out-Null
    & $adb -s $target shell dumpsys deviceidle whitelist "+$appId" 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId android.permission.WRITE_SECURE_SETTINGS 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId android.permission.POST_NOTIFICATIONS 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId android.permission.READ_TV_LISTINGS 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId com.android.providers.tv.permission.READ_EPG_DATA 2>$null | Out-Null
    & $adb -s $target shell pm grant $appId com.android.providers.tv.permission.WRITE_EPG_DATA 2>$null | Out-Null
}

if ($doServices) {
    # Coexistencia segura: conserva servicios ya activos (ej. Couch TV) y anexa Neralu TV sin sobrescribirlos
    $curA11y = (& $adb -s $target shell settings get secure enabled_accessibility_services 2>$null | Out-String).Trim()
    $a11yList = @()
    if ($curA11y -and $curA11y -ne 'null') {
        $a11yList = @($curA11y -split ':' | Where-Object { $_ -and $_.Trim() -ne '' })
    }
    if ($a11yList -notcontains $a11y) { $a11yList += $a11y }
    $mergedA11y = ($a11yList -join ':')
    & $adb -s $target shell settings put secure enabled_accessibility_services $mergedA11y 2>$null | Out-Null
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
        Write-Host '[Anti-Brick OK] Desactivando launcher stock de forma reversible (Couch TV y Claro TV intactos)...' -ForegroundColor Yellow
        foreach ($p in $stockPkgs) {
            & $adb -s $target shell pm disable-user --user 0 $p 2>$null | Out-Null
        }
    }
}

if ($doHome) {
    & $adb -s $target shell am start -n $mainAct 2>$null | Out-Null
}

# Diagnostico final en vivo del televisor (permisos + apps detectadas)
Write-Host ''
Write-Host '=== Diagnostico de permisos en tu TV ===' -ForegroundColor Cyan
$opsOut = (& $adb -s $target shell appops get $appId 2>$null | Out-String)
$usageOk = if ($opsOut -match 'GET_USAGE_STATS:\s*allow') { 'OK' } else { 'Revisar' }
$writeOk = if ($opsOut -match 'WRITE_SETTINGS:\s*allow') { 'OK' } else { 'Revisar' }
$overOk  = if ($opsOut -match 'SYSTEM_ALERT_WINDOW:\s*allow') { 'OK' } else { 'Revisar' }
$a11yNow = (& $adb -s $target shell settings get secure enabled_accessibility_services 2>$null | Out-String).Trim()
$a11yOk  = if ($a11yNow -match [regex]::Escape($appId)) { 'OK' } else { 'Revisar' }
$pkgDumpFinal = (& $adb -s $target shell dumpsys package $appId 2>$null | Out-String)
$tvListOk = if ($pkgDumpFinal -match 'android\.permission\.READ_TV_LISTINGS:\s*granted=true') { 'OK' } else { 'Revisar' }
$pkgsOut = (& $adb -s $target shell pm list packages 2>$null | Out-String)
$detectedApps = @()
if ($pkgsOut -match 'youtube|smarttube') { $detectedApps += 'YouTube' }
if ($pkgsOut -match 'movio') { $detectedApps += 'Movio' }
if ($pkgsOut -match 'claro|com\.dla\.android') { $detectedApps += 'Claro TV/Video' }
if ($pkgsOut -match 'couchtv') { $detectedApps += 'Couch TV (coexistencia segura OK)' }
Write-Host "  READ_TV_LISTINGS: $tvListOk | GET_USAGE_STATS: $usageOk | WRITE_SETTINGS: $writeOk | OVERLAY: $overOk | ACCESIBILIDAD: $a11yOk" -ForegroundColor Green
if ($detectedApps.Count -gt 0) {
    Write-Host ("  Apps detectadas en tu TV: " + ($detectedApps -join ', ')) -ForegroundColor Cyan
}
Write-Host ''
Write-Host "LISTO! Neralu TV Launcher v$appVersion instalado y ejecutandose en $target." -ForegroundColor Green
Write-Host 'Consejo: en la pantalla de Inicio del TV, pulsa "Sincronizar videos TV" y acepta el aviso USB una sola vez.' -ForegroundColor Cyan
