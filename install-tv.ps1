# Neralu TV Launcher v2.2.4 - Instalador Automatico Multi-TV Wi-Fi (PowerShell 5.1 / 7+)
# Ejecucion recomendada: doble clic en Instalar-Neralu-TV.bat
# Ejecucion en 1 linea:
#   irm 'https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.4' | iex

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-NeraluBoolFlag {
    param(
        [string[]]$Names,
        [bool]$Default = $false
    )
    foreach ($n in $Names) {
        $val = [Environment]::GetEnvironmentVariable($n)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $t = $val.Trim().ToLower()
            if ($t -in @('true', '1', 'yes', 'si', 'on')) { return $true }
            if ($t -in @('false', '0', 'no', 'off')) { return $false }
        }
    }
    return $Default
}

$appVersion   = '2.2.4'
$remoteCode   = 8
$appId        = 'com.MundoN.NeraluTVLauncher'
$mainAct      = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.MainActivity'
$a11y         = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluRemoteAccessibilityService'
$media        = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluMediaSessionListenerService'

$manualIp     = if ($env:NERALU_TV_IP)   { $env:NERALU_TV_IP.Trim() } else { 'AUTO' }
$port         = if ($env:NERALU_TV_PORT) { [int]$env:NERALU_TV_PORT } else { 5555 }
$apkUrl       = if ($env:NERALU_APK_URL) { $env:NERALU_APK_URL.Trim() } else { "https://naro-equals.github.io/neralu-tv-web/downloads/Neralu-TV-Launcher-v$appVersion-release.apk" }
$forceInstall = Get-NeraluBoolFlag -Names @('NERALU_FORCE_INSTALL') -Default $false
$allDevices   = Get-NeraluBoolFlag -Names @('NERALU_ALL_DEVICES') -Default $false

# Soporta ambos nombres de variable (NERALU_DO_* y NERALU_*)
$doInstall    = Get-NeraluBoolFlag -Names @('NERALU_DO_INSTALL', 'NERALU_INSTALL') -Default $true
$doPerms      = Get-NeraluBoolFlag -Names @('NERALU_DO_PERMS', 'NERALU_PERMS') -Default $true
$doServices   = Get-NeraluBoolFlag -Names @('NERALU_DO_SERVICES', 'NERALU_SERVICES') -Default $true
$doHome       = Get-NeraluBoolFlag -Names @('NERALU_DO_HOME', 'NERALU_HOME') -Default $true
$doLock       = Get-NeraluBoolFlag -Names @('NERALU_DO_LOCK', 'NERALU_LOCK_STOCK') -Default $false
$doRestore    = Get-NeraluBoolFlag -Names @('NERALU_DO_RESTORE', 'NERALU_RESTORE_STOCK') -Default $false

# Nunca desactiva Couch TV ni Claro TV: solo launchers stock de fabrica (y 100% reversible)
$stockPkgs = @(
    'com.google.android.apps.tv.launcherx',
    'com.google.android.tvlauncher',
    'com.google.android.leanbacklauncher',
    'com.mitv.tvhome',
    'com.xiaomi.mitv.tvhome',
    'com.xiaomi.tv.launcher'
)

try { $Host.UI.RawUI.WindowTitle = "Neralu TV Launcher v$appVersion - Instalador Automatico Multi-TV Wi-Fi" } catch {}

Write-Host ''
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  Neralu TV Launcher v$appVersion ($appId)" -ForegroundColor Cyan
Write-Host "  Instalador Automatico Multi-TV Wi-Fi (MundoN)" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ''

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

function Test-PrivateLanIp {
    param([string]$Ip)
    if (-not $Ip) { return $false }
    if ($Ip -match '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)') {
        if ($Ip -match '\.(0|255)$') { return $false }
        if ($Ip -match '^172\.17\.') { return $false }
        return $true
    }
    return $false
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

function Get-PhysicalLanSubnets {
    $subnets = [System.Collections.Generic.List[string]]::new()
    $virtualPattern = 'Hyper-V|WSL|vEthernet|VirtualBox|VMware|Loopback|TAP|Tailscale|ZeroTier|Docker|Bluetooth|Npcap|VPN|WireGuard'

    # Fuente 1: Adaptadores fisicos activos Wi-Fi/Ethernet
    try {
        $upIfaces = Get-NetAdapter -ErrorAction Stop | Where-Object {
            $_.Status -eq 'Up' -and ($_.InterfaceDescription -notmatch $virtualPattern) -and ($_.Name -notmatch $virtualPattern)
        }
        foreach ($iface in $upIfaces) {
            $ips = Get-NetIPAddress -InterfaceIndex $iface.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            foreach ($ipObj in $ips) {
                $ip = [string]$ipObj.IPAddress
                if (Test-PrivateLanIp -Ip $ip) {
                    $sub = (($ip -split '\.')[0..2] -join '.')
                    if (-not $subnets.Contains($sub)) { $subnets.Add($sub) }
                }
            }
        }
    } catch {}

    # Fuente 2 (fallback): todos los IPv4 privados no virtuales
    if ($subnets.Count -eq 0) {
        try {
            $allIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
                $_.InterfaceAlias -notmatch $virtualPattern
            }
            foreach ($ipObj in $allIps) {
                $ip = [string]$ipObj.IPAddress
                if (Test-PrivateLanIp -Ip $ip) {
                    $sub = (($ip -split '\.')[0..2] -join '.')
                    if (-not $subnets.Contains($sub)) { $subnets.Add($sub) }
                }
            }
        } catch {}
    }

    # Fuente 3 (fallback): ipconfig
    if ($subnets.Count -eq 0) {
        try {
            $cfg = ipconfig 2>$null
            foreach ($line in $cfg) {
                if ($line -match 'IPv4.*?:\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})') {
                    $ip = $Matches[1]
                    if (Test-PrivateLanIp -Ip $ip) {
                        $sub = (($ip -split '\.')[0..2] -join '.')
                        if (-not $subnets.Contains($sub)) { $subnets.Add($sub) }
                    }
                }
            }
        } catch {}
    }

    return @($subnets)
}

function Get-ArpNeighborIps {
    $ips = [System.Collections.Generic.List[string]]::new()
    try {
        $arpLines = arp -a 2>$null
        foreach ($line in $arpLines) {
            if ($line -match '^\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s+[0-9a-fA-F-]{17}\s+(din|dyn|dynamic)') {
                $ip = $Matches[1]
                if ((Test-PrivateLanIp -Ip $ip) -and -not $ips.Contains($ip)) {
                    $ips.Add($ip)
                }
            } elseif ($line -match '^\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s+([0-9a-fA-F]{2}-){5}[0-9a-fA-F]{2}\s+') {
                $ip = $Matches[1]
                if ((Test-PrivateLanIp -Ip $ip) -and -not $ips.Contains($ip)) {
                    $ips.Add($ip)
                }
            }
        }
    } catch {}
    return @($ips)
}

function Invoke-ParallelPortProbe {
    param(
        [string[]]$IpList,
        [int]$TargetPort,
        [int]$TimeoutMs = 1500
    )
    $openIps = [System.Collections.Generic.List[string]]::new()
    if (-not $IpList -or $IpList.Count -eq 0) { return @() }

    $tasks = [System.Collections.Generic.List[object]]::new()
    foreach ($cand in $IpList) {
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $ar = $client.BeginConnect($cand, $TargetPort, $null, $null)
            $tasks.Add([PSCustomObject]@{ Ip = $cand; Client = $client; Ar = $ar })
        } catch {}
    }

    $elapsed = 0
    while ($elapsed -lt $TimeoutMs) {
        $pending = $false
        foreach ($t in $tasks) {
            if (-not $t.Ar.IsCompleted) { $pending = $true; break }
        }
        if (-not $pending) { break }
        Start-Sleep -Milliseconds 100
        $elapsed += 100
    }

    foreach ($t in $tasks) {
        try {
            if ($t.Ar.IsCompleted -and $t.Client.Connected) {
                $openIps.Add($t.Ip)
            }
        } catch {}
        try { $t.Client.Close() } catch {}
        try { $t.Client.Dispose() } catch {}
    }

    return @($openIps)
}

function Find-AllTvsOnWifi {
    param(
        [string]$AdbPath,
        [int]$TargetPort
    )

    $candidates = [System.Collections.Generic.List[string]]::new()
    $addCand = {
        param([string]$Serial)
        if ($Serial -and -not $candidates.Contains($Serial)) {
            $candidates.Add($Serial)
        }
    }

    # Fuente 1: dispositivos ya conocidos en ADB (USB o TCP)
    $adbLines = & $AdbPath devices 2>$null
    foreach ($line in $adbLines) {
        if ($line -match '^(\S+)\s+(device|unauthorized)(\s|$)') {
            & $addCand $Matches[1].Trim()
        }
    }

    # Fuente 2: mDNS nativo de ADB (Android TV 11-16 wireless debugging)
    try {
        $mdnsLines = & $AdbPath mdns services 2>$null
        foreach ($line in $mdnsLines) {
            if ($line -match '(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}:\d+)') {
                & $addCand $Matches[1].Trim()
            }
        }
    } catch {}

    # Fuente 3: Escaneo TCP paralelo en TODAS las subredes fisicas Wi-Fi/Ethernet
    $subnets = Get-PhysicalLanSubnets
    $scannedIps = [System.Collections.Generic.HashSet[string]]::new()
    if ($subnets.Count -gt 0) {
        Write-Host ("[1/5] Escaneando subred(es) Wi-Fi: " + (($subnets | ForEach-Object { "$_.0/24" }) -join ', ') + " (puerto $TargetPort)...") -ForegroundColor Yellow
    } else {
        Write-Host "[1/5] Escaneando red Wi-Fi (puerto $TargetPort)..." -ForegroundColor Yellow
    }

    foreach ($sub in $subnets) {
        $ipBatch = [System.Collections.Generic.List[string]]::new()
        for ($i = 1; $i -le 254; $i++) {
            $candIp = "$sub.$i"
            if ($scannedIps.Add($candIp)) {
                $ipBatch.Add($candIp)
            }
        }
        $open = Invoke-ParallelPortProbe -IpList @($ipBatch) -TargetPort $TargetPort -TimeoutMs 1600
        foreach ($hit in $open) {
            & $addCand "${hit}:${TargetPort}"
        }
    }

    # Fuente 4: Vecinos dinamicos de tabla ARP no escaneados aun
    $arpIps = Get-ArpNeighborIps
    $extraIps = @($arpIps | Where-Object { -not $scannedIps.Contains($_) })
    if ($extraIps.Count -gt 0) {
        $openArp = Invoke-ParallelPortProbe -IpList $extraIps -TargetPort $TargetPort -TimeoutMs 800
        foreach ($hit in $openArp) {
            & $addCand "${hit}:${TargetPort}"
        }
    }

    # Deduplicar entradas IP si ya existe IP:puerto
    return [PSCustomObject]@{
        Candidates = @($candidates)
        Subnets    = @($subnets)
        ArpIps     = @($arpIps)
    }
}

function Probe-TvDevice {
    param(
        [string]$AdbPath,
        [string]$Serial,
        [string]$PkgId
    )
    if ($Serial -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}:\d+$') {
        & $AdbPath connect $Serial 2>$null | Out-Null
    }
    $state = Test-AdbDeviceReady -AdbPath $AdbPath -Serial $Serial
    if ($state -eq 'unauthorized') {
        Write-Host ">> [$Serial] Acepta 'Permitir depuracion USB' en la pantalla de tu TV (esperando hasta 20s)..." -ForegroundColor Yellow
        for ($w = 0; $w -lt 10; $w++) {
            Start-Sleep -Seconds 2
            $state = Test-AdbDeviceReady -AdbPath $AdbPath -Serial $Serial
            if ($state -eq 'device') { break }
        }
    }
    if ($state -ne 'device') {
        return $null
    }

    $model = (& $AdbPath -s $Serial shell getprop ro.product.model 2>$null | Out-String).Trim()
    if (-not $model) { $model = 'Android TV' }
    $androidRel = (& $AdbPath -s $Serial shell getprop ro.build.version.release 2>$null | Out-String).Trim()
    if (-not $androidRel) { $androidRel = '?' }
    $dump = (& $AdbPath -s $Serial shell dumpsys package $PkgId 2>$null | Out-String)
    $tvCode = 0
    $tvName = ''
    if ($dump -match 'versionCode=(\d+)') { $tvCode = [int]$Matches[1] }
    if ($dump -match 'versionName=([^\s]+)') { $tvName = $Matches[1].Trim() }

    return [PSCustomObject]@{
        Serial     = $Serial
        Model      = $model
        AndroidRel = $androidRel
        TvCode     = $tvCode
        TvName     = $tvName
    }
}

# 2) Leer version.json UNA sola vez antes del bucle
$manifest = $null
try {
    $manifestUrl = 'https://naro-equals.github.io/neralu-tv-web/version.json?ts=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $manifest = Invoke-RestMethod -UseBasicParsing -Uri $manifestUrl -TimeoutSec 10
    if ($manifest.versionCode) { $remoteCode = [int]$manifest.versionCode }
    if ($manifest.versionName) { $appVersion = [string]$manifest.versionName }
    if (-not $env:NERALU_APK_URL -and $manifest.apkUrl) { $apkUrl = [string]$manifest.apkUrl }
} catch {
    Write-Host "[AVISO] No se pudo leer version.json en linea; usando v$appVersion (code $remoteCode)." -ForegroundColor Yellow
}

# 3) Detectar TODOS los dispositivos Android TV disponibles en Wi-Fi / USB
$discoveredDevices = [System.Collections.Generic.List[object]]::new()
$seenSerials = [System.Collections.Generic.HashSet[string]]::new()

if ($manualIp -and $manualIp.ToUpper() -ne 'AUTO') {
    $candidate = if ($manualIp -match ':\d+$') { $manualIp } else { "${manualIp}:${port}" }
    Write-Host "[2/5] Probando conexion directa con $candidate..." -ForegroundColor Cyan
    $info = Probe-TvDevice -AdbPath $adb -Serial $candidate -PkgId $appId
    if ($info) {
        if ($seenSerials.Add($info.Serial)) { $discoveredDevices.Add($info) }
    } else {
        Write-Host "[AVISO] No respondio $candidate. Escaneando toda la red Wi-Fi automaticamente..." -ForegroundColor Yellow
    }
}

while ($discoveredDevices.Count -eq 0) {
    $scan = Find-AllTvsOnWifi -AdbPath $adb -TargetPort $port
    if ($scan.Candidates.Count -gt 0) {
        Write-Host ("[2/5] Probando " + $scan.Candidates.Count + " dispositivo(s) encontrado(s)...") -ForegroundColor Cyan
        foreach ($cand in $scan.Candidates) {
            $info = Probe-TvDevice -AdbPath $adb -Serial $cand -PkgId $appId
            if ($info -and $seenSerials.Add($info.Serial)) {
                $discoveredDevices.Add($info)
            }
        }
    }

    if ($discoveredDevices.Count -eq 0) {
        Write-Host ''
        Write-Host "[AVISO] No se detecto ningun Android TV con ADB activo en el puerto $port." -ForegroundColor Yellow
        if ($scan.Subnets.Count -gt 0) {
            Write-Host ("  Subredes escaneadas: " + (($scan.Subnets | ForEach-Object { "$_.0/24" }) -join ', ')) -ForegroundColor DarkGray
        }
        if ($scan.ArpIps.Count -gt 0) {
            $hintIps = ($scan.ArpIps | Select-Object -First 10) -join ', '
            Write-Host "  Otros equipos detectados en tu red (ARP): $hintIps" -ForegroundColor DarkGray
        }
        Write-Host '  Verifica en cada TV: Ajustes -> Opciones de desarrollador -> Depuracion USB / Wi-Fi ACTIVA.' -ForegroundColor Yellow
        Write-Host ''
        $ans = Read-Host 'Escribe la IP del TV, [R] para re-escanear Wi-Fi, o Enter para salir'
        if (-not $ans) {
            Write-Host 'Cancelado.' -ForegroundColor Red
            exit 1
        }
        $ans = $ans.Trim()
        if ($ans.ToUpper() -eq 'R') {
            continue
        }
        $manualCand = if ($ans -match ':\d+$') { $ans } else { "${ans}:${port}" }
        $info = Probe-TvDevice -AdbPath $adb -Serial $manualCand -PkgId $appId
        if ($info -and $seenSerials.Add($info.Serial)) {
            $discoveredDevices.Add($info)
        } else {
            Write-Host "[ERROR] No se pudo conectar a $manualCand." -ForegroundColor Red
        }
    }
}

# Mostrar tabla de TODOS los dispositivos detectados
Write-Host ''
Write-Host ("=== " + $discoveredDevices.Count + " dispositivo(s) Android TV detectado(s) en tu red ===") -ForegroundColor Green
for ($i = 0; $i -lt $discoveredDevices.Count; $i++) {
    $d = $discoveredDevices[$i]
    if ($d.TvCode -le 0) {
        $verTxt = "No instalado -> INSTALAR v$appVersion"
    } elseif ($d.TvCode -lt $remoteCode) {
        $verTxt = "Actual: v$($d.TvName) (code $($d.TvCode)) -> ACTUALIZAR a v$appVersion"
    } else {
        $verTxt = "Actual: v$($d.TvName) (code $($d.TvCode)) -> AL DIA"
    }
    Write-Host ("  [{0}] {1} | {2} (Android {3}) | {4}" -f ($i + 1), $d.Serial, $d.Model, $d.AndroidRel, $verTxt) -ForegroundColor White
}
Write-Host ''

# Seleccion multi-dispositivo (1 = automatico, 2+ = Enter o T selecciona TODOS)
$selectedDevices = [System.Collections.Generic.List[object]]::new()
if ($discoveredDevices.Count -eq 1) {
    $selectedDevices.Add($discoveredDevices[0])
    Write-Host ("[OK] Seleccionado automaticamente: " + $discoveredDevices[0].Model + " (" + $discoveredDevices[0].Serial + ")") -ForegroundColor Green
} elseif ($allDevices) {
    foreach ($d in $discoveredDevices) { $selectedDevices.Add($d) }
    Write-Host ("[OK] Modo multi-TV automatico: procesando TODOS los " + $selectedDevices.Count + " dispositivos.") -ForegroundColor Green
} else {
    $sel = Read-Host 'Instalar/actualizar en [T]odos (Enter = TODOS), o numeros separados por coma (ej. 1,2)'
    $sel = if ($sel) { $sel.Trim().ToUpper() } else { 'T' }
    if ($sel -in @('', 'T', 'ALL', 'TODOS', '*')) {
        foreach ($d in $discoveredDevices) { $selectedDevices.Add($d) }
    } else {
        foreach ($part in ($sel -split '[,\s]+')) {
            $idx = 0
            if ([int]::TryParse($part, [ref]$idx)) {
                $pos = $idx - 1
                if ($pos -ge 0 -and $pos -lt $discoveredDevices.Count) {
                    $candDev = $discoveredDevices[$pos]
                    if (-not ($selectedDevices | Where-Object { $_.Serial -eq $candDev.Serial })) {
                        $selectedDevices.Add($candDev)
                    }
                }
            }
        }
        if ($selectedDevices.Count -eq 0) {
            foreach ($d in $discoveredDevices) { $selectedDevices.Add($d) }
        }
    }
}

# 4) Descargar y verificar SHA-256 del APK UNA sola vez (si algun TV lo necesita)
$apkFile = Join-Path $env:TEMP "Neralu-TV-Launcher-v$appVersion-release.apk"
$anyNeedsApk = $false
if ($doInstall -and -not $doRestore) {
    foreach ($d in $selectedDevices) {
        if ($forceInstall -or $d.TvCode -lt $remoteCode) { $anyNeedsApk = $true; break }
    }
}

if ($anyNeedsApk) {
    Write-Host ''
    Write-Host "[3/5] Descargando APK oficial v$appVersion (1 sola descarga para todos tus TVs)..." -ForegroundColor Cyan
    $downloadUri = if ($apkUrl -match '\?') { "${apkUrl}&v=$appVersion" } else { "${apkUrl}?v=$appVersion" }
    Invoke-WebRequest -UseBasicParsing -Uri $downloadUri -OutFile $apkFile
    if (-not (Test-Path $apkFile)) {
        Write-Host 'ERROR CRITICO: No se pudo descargar el APK.' -ForegroundColor Red
        exit 1
    }
    $size = (Get-Item $apkFile).Length
    if ($size -lt 10000000) {
        Write-Host "ERROR CRITICO: APK descargado invalido ($size bytes). Verifica tu conexion a Internet." -ForegroundColor Red
        exit 1
    }
    if ($manifest -and $manifest.sha256 -and -not $env:NERALU_APK_URL) {
        $expectedHash = ([string]$manifest.sha256).Trim().ToLower()
        $actualHash = (Get-FileHash -Path $apkFile -Algorithm SHA256).Hash.ToLower()
        if ($actualHash -ne $expectedHash) {
            Write-Host "ERROR CRITICO: SHA256 no coincide con version.json (esperado: $expectedHash, actual: $actualHash)." -ForegroundColor Red
            exit 1
        }
        Write-Host ("[OK] APK v$appVersion descargado (" + [math]::Round($size / 1MB, 1) + " MB) y SHA-256 verificado.") -ForegroundColor Green
    } else {
        Write-Host ("[OK] APK v$appVersion descargado (" + [math]::Round($size / 1MB, 1) + " MB).") -ForegroundColor Green
    }
}

function Install-NeraluOnDevice {
    param([PSCustomObject]$Device)

    $target = $Device.Serial
    Write-Host ''
    Write-Host "----------------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host ("  Procesando: " + $Device.Model + " (Android " + $Device.AndroidRel + ") en $target") -ForegroundColor Cyan
    Write-Host "----------------------------------------------------------------" -ForegroundColor DarkCyan

    if ($doRestore) {
        Write-Host 'Restaurando launchers originales de fabrica...' -ForegroundColor Yellow
        foreach ($p in $stockPkgs) {
            & $adb -s $target shell pm enable $p 2>$null | Out-Null
            & $adb -s $target shell pm install-existing $p 2>$null | Out-Null
        }
        Write-Host "[OK] Launchers originales restaurados en $target." -ForegroundColor Green
        return [PSCustomObject]@{ Device = $target; Model = $Device.Model; Status = 'RESTAURADO'; Note = 'Launchers stock activos' }
    }

    if ($doInstall) {
        $needsPush = $forceInstall -or ($Device.TvCode -lt $remoteCode)
        if (-not $needsPush) {
            Write-Host "[3/5] Ya esta actualizado en v$($Device.TvName) (code $($Device.TvCode) >= $remoteCode)." -ForegroundColor Green
        } else {
            Write-Host "[3/5] Instalando APK v$appVersion en $target..." -ForegroundColor Cyan
            $installOut = (& $adb -s $target install -r -g $apkFile 2>&1 | Out-String)
            if ($installOut -notmatch 'Success' -and $installOut -notmatch 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
                $installOut = (& $adb -s $target install -r $apkFile 2>&1 | Out-String)
            }

            if ($installOut -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
                Write-Host '[AVISO] Firma anterior incompatible (INSTALL_FAILED_UPDATE_INCOMPATIBLE).' -ForegroundColor Yellow
                Write-Host '[Anti-Brick] Asegurando launchers de fabrica antes de migrar firma (1 sola vez)...' -ForegroundColor Yellow
                foreach ($p in $stockPkgs) {
                    & $adb -s $target shell pm enable $p 2>$null | Out-Null
                }
                Write-Host "[3/5] Desinstalando firma antigua e instalando v$appVersion limpio..." -ForegroundColor Yellow
                & $adb -s $target uninstall $appId 2>&1 | Out-Null
                $installOut = (& $adb -s $target install -g $apkFile 2>&1 | Out-String)
                if ($installOut -notmatch 'Success') {
                    $installOut = (& $adb -s $target install $apkFile 2>&1 | Out-String)
                }
            }

            if ($installOut -notmatch 'Success') {
                Write-Host "ERROR CRITICO en $target : adb install fallo." -ForegroundColor Red
                Write-Host $installOut.Trim() -ForegroundColor Red
                return [PSCustomObject]@{ Device = $target; Model = $Device.Model; Status = 'ERROR'; Note = 'adb install fallo' }
            }

            $verifyDump = (& $adb -s $target shell dumpsys package $appId 2>$null | Out-String)
            $finalCode = 0
            $finalName = ''
            if ($verifyDump -match 'versionCode=(\d+)') { $finalCode = [int]$Matches[1] }
            if ($verifyDump -match 'versionName=([^\s]+)') { $finalName = $Matches[1].Trim() }
            if ($finalCode -lt $remoteCode) {
                Write-Host "ERROR CRITICO: $target sigue en v$finalName (code $finalCode) en vez de v$appVersion (code $remoteCode)." -ForegroundColor Red
                return [PSCustomObject]@{ Device = $target; Model = $Device.Model; Status = 'ERROR'; Note = "Version quedo en v$finalName" }
            }
            Write-Host "[OK] Verificado en TV: versionName=$finalName (versionCode=$finalCode)" -ForegroundColor Green
        }
    }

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
        # Coexistencia segura: conserva servicios ya activos (ej. Couch TV) y anexa Neralu TV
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

    # Diagnostico final en vivo del televisor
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
    Write-Host "  READ_TV_LISTINGS: $tvListOk | USAGE: $usageOk | WRITE: $writeOk | OVERLAY: $overOk | A11Y: $a11yOk" -ForegroundColor Green
    if ($detectedApps.Count -gt 0) {
        Write-Host ("  Apps detectadas: " + ($detectedApps -join ', ')) -ForegroundColor Cyan
    }

    return [PSCustomObject]@{ Device = $target; Model = $Device.Model; Status = 'OK'; Note = "v$appVersion verificada" }
}

# 5) Ejecutar instalacion/configuracion en TODOS los dispositivos seleccionados
$results = [System.Collections.Generic.List[object]]::new()
foreach ($dev in $selectedDevices) {
    $res = Install-NeraluOnDevice -Device $dev
    $results.Add($res)
}

Write-Host ''
Write-Host '================================================================' -ForegroundColor Cyan
Write-Host "  RESUMEN MULTI-TV (Neralu TV Launcher v$appVersion)" -ForegroundColor Cyan
Write-Host '================================================================' -ForegroundColor Cyan
$okCount = 0
foreach ($r in $results) {
    $color = if ($r.Status -eq 'ERROR') { 'Red' } else { 'Green' }
    if ($r.Status -ne 'ERROR') { $okCount++ }
    Write-Host ("  [{0}] {1} ({2}) - {3}" -f $r.Status, $r.Model, $r.Device, $r.Note) -ForegroundColor $color
}
Write-Host ''
if ($okCount -eq $results.Count) {
    Write-Host "LISTO! $okCount/$($results.Count) TV(s) configurado(s) con Neralu TV Launcher v$appVersion." -ForegroundColor Green
} else {
    Write-Host "COMPLETADO CON AVISOS: $okCount/$($results.Count) TV(s) OK." -ForegroundColor Yellow
}
Write-Host 'Consejo: en cada TV, pulsa "Sincronizar videos TV" y acepta el aviso ADB una sola vez.' -ForegroundColor Cyan
Write-Host ''
