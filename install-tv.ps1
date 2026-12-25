# Neralu TV Launcher v2.2.8 - Instalador Automatico Multi-TV Wi-Fi (PowerShell 5.1 / 7+)
# Ejecucion recomendada: doble clic en Instalar-Neralu-TV.bat
# Ejecucion en 1 linea:
#   irm 'https://naro-equals.github.io/neralu-tv-web/install-tv.ps1?v=2.2.8' | iex

$ErrorActionPreference = 'Continue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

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

function Invoke-Adb {
    param(
        [string]$AdbPath,
        [string[]]$ArgList,
        [int]$TimeoutMs = 10000
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $AdbPath
    $escaped = foreach ($a in $ArgList) {
        if ($a -match '[\s"]') { '"' + ($a -replace '"', '\"') + '"' } else { $a }
    }
    $psi.Arguments = ($escaped -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $finished = $proc.WaitForExit($TimeoutMs)
        if (-not $finished) {
            try { $proc.Kill() } catch {}
            return [PSCustomObject]@{ TimedOut = $true; ExitCode = -1; Output = 'TIMEOUT' }
        }
        $outStr = ''
        $errStr = ''
        try { $outStr = $outTask.GetAwaiter().GetResult() } catch {}
        try { $errStr = $errTask.GetAwaiter().GetResult() } catch {}
        $combined = ($outStr + "`n" + $errStr).Trim()
        return [PSCustomObject]@{ TimedOut = $false; ExitCode = $proc.ExitCode; Output = $combined }
    } catch {
        return [PSCustomObject]@{ TimedOut = $false; ExitCode = -1; Output = $_.Exception.Message }
    } finally {
        try { $proc.Dispose() } catch {}
    }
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

function Get-AdbDeviceState {
    param([string]$AdbPath, [string]$Serial)
    $res = Invoke-Adb -AdbPath $AdbPath -ArgList @('devices') -TimeoutMs 6000
    if ($res.TimedOut) { return 'offline' }
    $esc = [regex]::Escape($Serial)
    foreach ($line in ($res.Output -split "`r?`n")) {
        if ($line -match "^$esc\s+device(\s|$)") { return 'device' }
        if ($line -match "^$esc\s+unauthorized(\s|$)") { return 'unauthorized' }
        if ($line -match "^$esc\s+offline(\s|$)") { return 'offline' }
    }
    return 'none'
}

function Get-PhysicalLanInfo {
    $subnets = New-Object System.Collections.ArrayList
    $localIps = New-Object System.Collections.ArrayList
    $virtualPattern = 'Hyper-V|WSL|vEthernet|VirtualBox|VMware|Loopback|TAP|Tailscale|ZeroTier|Docker|Bluetooth|Npcap|VPN|WireGuard|Radmin|Hamachi'

    try {
        $upIfaces = Get-NetAdapter -ErrorAction Stop | Where-Object {
            $_.Status -eq 'Up' -and ($_.InterfaceDescription -notmatch $virtualPattern) -and ($_.Name -notmatch $virtualPattern)
        }
        foreach ($iface in $upIfaces) {
            $ips = Get-NetIPAddress -InterfaceIndex $iface.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            foreach ($ipObj in $ips) {
                $ip = [string]$ipObj.IPAddress
                if (Test-PrivateLanIp -Ip $ip) {
                    if (-not $localIps.Contains($ip)) { [void]$localIps.Add($ip) }
                    $sub = (($ip -split '\.')[0..2] -join '.')
                    if (-not $subnets.Contains($sub)) { [void]$subnets.Add($sub) }
                }
            }
        }
    } catch {}

    if ($subnets.Count -eq 0) {
        try {
            $allIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
                $_.InterfaceAlias -notmatch $virtualPattern
            }
            foreach ($ipObj in $allIps) {
                $ip = [string]$ipObj.IPAddress
                if (Test-PrivateLanIp -Ip $ip) {
                    if (-not $localIps.Contains($ip)) { [void]$localIps.Add($ip) }
                    $sub = (($ip -split '\.')[0..2] -join '.')
                    if (-not $subnets.Contains($sub)) { [void]$subnets.Add($sub) }
                }
            }
        } catch {}
    }

    if ($subnets.Count -eq 0) {
        try {
            $cfg = ipconfig 2>$null
            foreach ($line in $cfg) {
                if ($line -match 'IPv4.*?:\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})') {
                    $ip = $Matches[1]
                    if (Test-PrivateLanIp -Ip $ip) {
                        if (-not $localIps.Contains($ip)) { [void]$localIps.Add($ip) }
                        $sub = (($ip -split '\.')[0..2] -join '.')
                        if (-not $subnets.Contains($sub)) { [void]$subnets.Add($sub) }
                    }
                }
            }
        } catch {}
    }

    return [PSCustomObject]@{
        Subnets  = @($subnets)
        LocalIps = @($localIps)
    }
}

function Get-LanNeighborIps {
    $ips = New-Object System.Collections.ArrayList
    $seen = @{}

    # Fuente preferida: Get-NetNeighbor (independiente del idioma de Windows)
    try {
        $neighbors = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
            $_.State -in @('Reachable', 'Stale', 'Delay', 'Probe') -and $_.LinkLayerAddress -and $_.LinkLayerAddress -ne '00-00-00-00-00-00' -and $_.LinkLayerAddress -ne 'FF-FF-FF-FF-FF-FF'
        }
        foreach ($n in $neighbors) {
            $ip = [string]$n.IPAddress
            if ((Test-PrivateLanIp -Ip $ip) -and -not $seen.ContainsKey($ip)) {
                $seen[$ip] = $true
                [void]$ips.Add($ip)
            }
        }
    } catch {}

    # Fallback: arp -a
    try {
        $arpLines = arp -a 2>$null
        foreach ($line in $arpLines) {
            if ($line -match '^\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s+([0-9a-fA-F]{2}-){5}[0-9a-fA-F]{2}\s+') {
                $ip = $Matches[1]
                if ((Test-PrivateLanIp -Ip $ip) -and -not $seen.ContainsKey($ip)) {
                    $seen[$ip] = $true
                    [void]$ips.Add($ip)
                }
            }
        }
    } catch {}

    return @($ips)
}

function Invoke-BatchedPortScan {
    param(
        [string[]]$IpList,
        [int]$TargetPort,
        [int]$BatchSize = 32,
        [int]$TimeoutMs = 700
    )
    $openIps = New-Object System.Collections.ArrayList
    if (-not $IpList -or $IpList.Count -eq 0) { return @() }

    for ($offset = 0; $offset -lt $IpList.Count; $offset += $BatchSize) {
        $end = [Math]::Min($offset + $BatchSize - 1, $IpList.Count - 1)
        $tasks = New-Object System.Collections.ArrayList
        for ($i = $offset; $i -le $end; $i++) {
            $cand = $IpList[$i]
            try {
                $client = New-Object System.Net.Sockets.TcpClient
                $ar = $client.BeginConnect($cand, $TargetPort, $null, $null)
                [void]$tasks.Add([PSCustomObject]@{ Ip = $cand; Client = $client; Ar = $ar })
            } catch {}
        }

        $elapsed = 0
        while ($elapsed -lt $TimeoutMs) {
            $pending = $false
            foreach ($t in $tasks) {
                if (-not $t.Ar.IsCompleted) { $pending = $true; break }
            }
            if (-not $pending) { break }
            Start-Sleep -Milliseconds 60
            $elapsed += 60
        }

        foreach ($t in $tasks) {
            try {
                if ($t.Ar.IsCompleted -and $t.Client.Connected) {
                    try { $t.Client.EndConnect($t.Ar) } catch {}
                    [void]$openIps.Add($t.Ip)
                }
            } catch {}
            try { $t.Client.Close() } catch {}
            try { $t.Client.Dispose() } catch {}
        }
    }

    return @($openIps)
}

function Get-CastTvFriendlyName {
    param([string]$Ip)
    try {
        $req = [System.Net.WebRequest]::Create("http://${Ip}:8008/setup/eureka_info?options=detail")
        $req.Timeout = 1300
        $resp = $req.GetResponse()
        $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
        $jsonText = $sr.ReadToEnd()
        $sr.Close()
        $resp.Close()
        if ($jsonText) {
            $obj = $jsonText | ConvertFrom-Json
            if ($obj.name) { return [string]$obj.name }
        }
    } catch {}
    return 'Android TV / Google Cast'
}

function Probe-AdbCandidate {
    param(
        [string]$AdbPath,
        [string]$Serial,
        [string]$PkgId,
        [string]$CastHint = ''
    )
    $isTcp = ($Serial -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}:\d+$')
    $connectReason = ''

    if ($isTcp) {
        # Si quedo colgado en estado offline, desconectar primero para evitar falso "already connected"
        $preState = Get-AdbDeviceState -AdbPath $AdbPath -Serial $Serial
        if ($preState -eq 'offline') {
            [void](Invoke-Adb -AdbPath $AdbPath -ArgList @('disconnect', $Serial) -TimeoutMs 4000)
            Start-Sleep -Milliseconds 300
        }

        $conn = Invoke-Adb -AdbPath $AdbPath -ArgList @('connect', $Serial) -TimeoutMs 6000
        if ($conn.TimedOut -or $conn.Output -match 'unable|cannot|refused|failed|10061|10060') {
            # Un reintento limpio por si el Wi-Fi del TV estaba despertando
            [void](Invoke-Adb -AdbPath $AdbPath -ArgList @('disconnect', $Serial) -TimeoutMs 3000)
            Start-Sleep -Milliseconds 400
            $conn = Invoke-Adb -AdbPath $AdbPath -ArgList @('connect', $Serial) -TimeoutMs 6000
        }
        $connectReason = ($conn.Output -replace "`r?`n", ' ').Trim()
    }

    $state = Get-AdbDeviceState -AdbPath $AdbPath -Serial $Serial
    if ($state -eq 'unauthorized') {
        $label = if ($CastHint) { "$Serial ($CastHint)" } else { $Serial }
        Write-Host ">> [$label] Acepta 'Permitir depuracion USB' en la pantalla del TV (esperando hasta 24s)..." -ForegroundColor Yellow
        for ($w = 0; $w -lt 12; $w++) {
            Start-Sleep -Seconds 2
            $state = Get-AdbDeviceState -AdbPath $AdbPath -Serial $Serial
            if ($state -eq 'device') { break }
        }
    }

    if ($state -ne 'device') {
        $reason = if ($state -eq 'unauthorized') {
            'SIN AUTORIZAR (acepta el aviso en la pantalla del TV y pulsa [R])'
        } elseif ($state -eq 'offline') {
            'OFFLINE (el TV no respondio al saludo ADB; reinicia Depuracion Wi-Fi)'
        } elseif ($connectReason -match '10061|refused') {
            'PUERTO CERRADO (activa Depuracion ADB/Wi-Fi en el TV)'
        } elseif ($connectReason -match 'TIMEOUT|10060') {
            'TIEMPO AGOTADO (TV suspendido o bloqueado por router)'
        } elseif ($connectReason) {
            $connectReason
        } else {
            'NO RESPONDIO POR ADB'
        }
        return [PSCustomObject]@{
            Ready      = $false
            Serial     = $Serial
            Model      = if ($CastHint) { $CastHint } else { 'Dispositivo ADB' }
            AndroidRel = '?'
            TvCode     = 0
            TvName     = ''
            StatusText = $reason
        }
    }

    $mRes = Invoke-Adb -AdbPath $AdbPath -ArgList @('-s', $Serial, 'shell', 'getprop', 'ro.product.model') -TimeoutMs 6000
    $model = if (-not $mRes.TimedOut -and $mRes.Output) { ($mRes.Output -split "`r?`n")[0].Trim() } else { '' }
    if (-not $model) { $model = if ($CastHint) { $CastHint } else { 'Android TV' } }

    $aRes = Invoke-Adb -AdbPath $AdbPath -ArgList @('-s', $Serial, 'shell', 'getprop', 'ro.build.version.release') -TimeoutMs 6000
    $androidRel = if (-not $aRes.TimedOut -and $aRes.Output) { ($aRes.Output -split "`r?`n")[0].Trim() } else { '?' }

    $dRes = Invoke-Adb -AdbPath $AdbPath -ArgList @('-s', $Serial, 'shell', 'dumpsys', 'package', $PkgId) -TimeoutMs 10000
    $dump = if (-not $dRes.TimedOut) { $dRes.Output } else { '' }
    $tvCode = 0
    $tvName = ''
    if ($dump -match 'versionCode=(\d+)') { $tvCode = [int]$Matches[1] }
    if ($dump -match 'versionName=([^\s]+)') { $tvName = $Matches[1].Trim() }

    return [PSCustomObject]@{
        Ready      = $true
        Serial     = $Serial
        Model      = $model
        AndroidRel = $androidRel
        TvCode     = $tvCode
        TvName     = $tvName
        StatusText = 'ADB LISTO'
    }
}

function Find-AllNetworkDevices {
    param(
        [string]$AdbPath,
        [int]$TargetPort,
        [string]$PkgId
    )

    # Arrancar demonio ADB y dar un respiro a mDNS
    [void](Invoke-Adb -AdbPath $AdbPath -ArgList @('start-server') -TimeoutMs 10000)
    Start-Sleep -Milliseconds 800

    $lan = Get-PhysicalLanInfo
    $subnets = $lan.Subnets
    $localIpSet = @{}
    foreach ($lip in $lan.LocalIps) { $localIpSet[$lip] = $true }

    if ($subnets.Count -gt 0) {
        $subText = ($subnets | ForEach-Object { "${_}.0/24" }) -join ', '
        Write-Host ("[1/5] Tu PC: " + ($lan.LocalIps -join ', ') + " | Escaneando red Wi-Fi: $subText ...") -ForegroundColor Yellow
    } else {
        Write-Host '[1/5] Escaneando red Wi-Fi...' -ForegroundColor Yellow
    }

    $adbCandidates = New-Object System.Collections.ArrayList
    $adbSeen = @{}
    $castTvByIp = @{}

    # Fuente 1: dispositivos ya conocidos en ADB (USB o TCP, incluye unauthorized y offline)
    $devRes = Invoke-Adb -AdbPath $AdbPath -ArgList @('devices') -TimeoutMs 6000
    foreach ($line in ($devRes.Output -split "`r?`n")) {
        if ($line -match '^(\S+)\s+(device|unauthorized|offline)(\s|$)') {
            $ser = $Matches[1].Trim()
            if ($ser -and -not $adbSeen.ContainsKey($ser)) {
                $adbSeen[$ser] = $true
                [void]$adbCandidates.Add($ser)
            }
        }
    }

    # Fuente 2: mDNS nativo de ADB (detecta puertos dinamicos de Android TV 11-16)
    $mdnsRes = Invoke-Adb -AdbPath $AdbPath -ArgList @('mdns', 'services') -TimeoutMs 6000
    foreach ($line in ($mdnsRes.Output -split "`r?`n")) {
        if ($line -match '(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}:\d+)') {
            $ser = $Matches[1].Trim()
            if (-not $adbSeen.ContainsKey($ser)) {
                $adbSeen[$ser] = $true
                [void]$adbCandidates.Add($ser)
            }
        }
    }

    # Construir lista completa de IPs de las subredes fisicas (omitiendo la propia PC)
    $scanIps = New-Object System.Collections.ArrayList
    $scanSeen = @{}
    foreach ($sub in $subnets) {
        for ($i = 1; $i -le 254; $i++) {
            $candIp = "$sub.$i"
            if (-not $localIpSet.ContainsKey($candIp) -and -not $scanSeen.ContainsKey($candIp)) {
                $scanSeen[$candIp] = $true
                [void]$scanIps.Add($candIp)
            }
        }
    }

    # Agregar tambien vecinos ARP que estuvieran en otra subred
    $arpIps = Get-LanNeighborIps
    foreach ($aip in $arpIps) {
        if (-not $localIpSet.ContainsKey($aip) -and -not $scanSeen.ContainsKey($aip)) {
            $scanSeen[$aip] = $true
            [void]$scanIps.Add($aip)
        }
    }

    # Fuente 3: Escaneo por lotes de 32 en puerto ADB (5555) - sin saturar Wi-Fi/router
    Write-Host "  -> Buscando puertos ADB ($TargetPort) en lotes seguros de 32 IPs..." -ForegroundColor DarkCyan
    $openAdbIps = Invoke-BatchedPortScan -IpList @($scanIps) -TargetPort $TargetPort -BatchSize 32 -TimeoutMs 700
    foreach ($hit in $openAdbIps) {
        $ser = "${hit}:${TargetPort}"
        if (-not $adbSeen.ContainsKey($ser)) {
            $adbSeen[$ser] = $true
            [void]$adbCandidates.Add($ser)
        }
    }

    # Fuente 4: Escaneo por lotes de 32 en puerto 8008 (Google Cast / Android TV / MiTV)
    # Detecta TODOS los TVs de la red aunque tengan el puerto ADB 5555 cerrado!
    Write-Host '  -> Buscando todos los Android TV / Google TV de la red (puerto Cast 8008)...' -ForegroundColor DarkCyan
    $openCastIps = Invoke-BatchedPortScan -IpList @($scanIps) -TargetPort 8008 -BatchSize 32 -TimeoutMs 550
    foreach ($cip in $openCastIps) {
        $tvFriendly = Get-CastTvFriendlyName -Ip $cip
        $castTvByIp[$cip] = $tvFriendly
    }

    # Probar puerto 5556 alterno en TVs Cast que no abrieron $TargetPort
    $castNoAdb = @($openCastIps | Where-Object { -not $adbSeen.ContainsKey("${_}:${TargetPort}") })
    if ($castNoAdb.Count -gt 0 -and $TargetPort -ne 5556) {
        $openAlt = Invoke-BatchedPortScan -IpList $castNoAdb -TargetPort 5556 -BatchSize 16 -TimeoutMs 650
        foreach ($hit in $openAlt) {
            $ser = "${hit}:5556"
            if (-not $adbSeen.ContainsKey($ser)) {
                $adbSeen[$ser] = $true
                [void]$adbCandidates.Add($ser)
            }
        }
    }

    # Probar cada candidato ADB y clasificar TODOS los dispositivos (listos vs con fallo)
    $readyList = New-Object System.Collections.ArrayList
    $issueList = New-Object System.Collections.ArrayList
    $coveredIps = @{}

    if ($adbCandidates.Count -gt 0) {
        Write-Host ("[2/5] Verificando " + $adbCandidates.Count + " dispositivo(s) con ADB detectado...") -ForegroundColor Cyan
        foreach ($cand in $adbCandidates) {
            $ipOnly = if ($cand -match '^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):') { $Matches[1] } else { '' }
            $hint = if ($ipOnly -and $castTvByIp.ContainsKey($ipOnly)) { $castTvByIp[$ipOnly] } else { '' }
            $probe = Probe-AdbCandidate -AdbPath $AdbPath -Serial $cand -PkgId $PkgId -CastHint $hint
            if ($ipOnly) { $coveredIps[$ipOnly] = $true }
            if ($probe.Ready) {
                [void]$readyList.Add($probe)
            } else {
                [void]$issueList.Add($probe)
            }
        }
    }

    # Agregar TVs detectados en Wi-Fi por Cast (8008) que tienen ADB cerrado
    foreach ($cip in $openCastIps) {
        if (-not $coveredIps.ContainsKey($cip)) {
            $coveredIps[$cip] = $true
            [void]$issueList.Add([PSCustomObject]@{
                Ready      = $false
                Serial     = $cip
                Model      = $castTvByIp[$cip]
                AndroidRel = '?'
                TvCode     = 0
                TvName     = ''
                StatusText = "TV EN RED SIN ADB (puerto $TargetPort cerrado; activa Depuracion Wi-Fi o usa [P] Emparejar)"
            })
        }
    }

    # Refrescar ARP despues del escaneo para listar TODOS los demas equipos activos de la red
    $freshArp = Get-LanNeighborIps
    $otherLanIps = @($freshArp | Where-Object { -not $localIpSet.ContainsKey($_) -and -not $coveredIps.ContainsKey($_) })

    return [PSCustomObject]@{
        ReadyDevices = @($readyList)
        IssueDevices = @($issueList)
        OtherLanIps  = @($otherLanIps)
        Subnets      = @($subnets)
    }
}

function Invoke-NeraluInstaller {
    $appVersion   = '2.2.8'
    $remoteCode   = 12
    $appId        = 'com.MundoN.NeraluTVLauncher'
    $mainAct      = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.MainActivity'
    $a11y         = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluRemoteAccessibilityService'
    $media        = 'com.MundoN.NeraluTVLauncher/com.MundoN.NeraluTVLauncher.system.NeraluMediaSessionListenerService'

    $manualIp     = if ($env:NERALU_TV_IP)   { $env:NERALU_TV_IP.Trim() } else { 'AUTO' }
    $port         = if ($env:NERALU_TV_PORT) { [int]$env:NERALU_TV_PORT } else { 5555 }
    $apkUrl       = if ($env:NERALU_APK_URL) { $env:NERALU_APK_URL.Trim() } else { "https://naro-equals.github.io/neralu-tv-web/downloads/Neralu-TV-Launcher-v$appVersion-release.apk" }
    $forceInstall = Get-NeraluBoolFlag -Names @('NERALU_FORCE_INSTALL') -Default $false
    $allDevices   = Get-NeraluBoolFlag -Names @('NERALU_ALL_DEVICES') -Default $false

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
    Write-Host '================================================================' -ForegroundColor Cyan
    Write-Host "  Neralu TV Launcher v$appVersion ($appId)" -ForegroundColor Cyan
    Write-Host '  Instalador Automatico Multi-TV Wi-Fi (MundoN)' -ForegroundColor Cyan
    Write-Host '================================================================' -ForegroundColor Cyan
    Write-Host ''

    # 1) Localizar o descargar ADB oficial de Google
    $adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
    if (-not $adb) {
        $localAdb = Join-Path $env:TEMP 'neralu-adb\platform-tools\adb.exe'
        if (-not (Test-Path $localAdb)) {
            Write-Host '[1/5] Descargando ADB oficial de Google (solo la primera vez)...' -ForegroundColor Yellow
            $zip = Join-Path $env:TEMP 'platform-tools.zip'
            try {
                Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip
                Expand-Archive -Path $zip -DestinationPath (Join-Path $env:TEMP 'neralu-adb') -Force
            } catch {
                Write-Host ("[ERROR] No se pudo descargar ADB oficial: " + $_.Exception.Message) -ForegroundColor Red
                return
            }
        }
        $adb = $localAdb
    }
    if (-not (Test-Path $adb)) {
        Write-Host "[ERROR] No se encontro adb.exe en $adb" -ForegroundColor Red
        return
    }

    # 2) Leer version.json UNA sola vez
    $manifest = $null
    try {
        $ts = [int64]((Get-Date).ToUniversalTime() - (Get-Date '1970-01-01')).TotalSeconds
        $manifestUrl = "https://naro-equals.github.io/neralu-tv-web/version.json?ts=$ts"
        $manifest = Invoke-RestMethod -UseBasicParsing -Uri $manifestUrl -TimeoutSec 10
        if ($manifest.versionCode) { $remoteCode = [int]$manifest.versionCode }
        if ($manifest.versionName) { $appVersion = [string]$manifest.versionName }
        if (-not $env:NERALU_APK_URL -and $manifest.apkUrl) { $apkUrl = [string]$manifest.apkUrl }
    } catch {
        Write-Host "[AVISO] No se pudo leer version.json en linea; usando v$appVersion (code $remoteCode)." -ForegroundColor Yellow
    }

    # 3) Escaneo completo de red Wi-Fi + menu interactivo multi-TV
    $readyDevices = New-Object System.Collections.ArrayList
    $issueDevices = New-Object System.Collections.ArrayList
    $otherLanIps  = @()
    $scannedSubnets = @()
    $needScan = $true

    if ($manualIp -and $manualIp.ToUpper() -ne 'AUTO') {
        $candidate = if ($manualIp -match ':\d+$') { $manualIp } else { "${manualIp}:${port}" }
        Write-Host "[2/5] Probando conexion directa con $candidate..." -ForegroundColor Cyan
        $p = Probe-AdbCandidate -AdbPath $adb -Serial $candidate -PkgId $appId
        if ($p.Ready) {
            [void]$readyDevices.Add($p)
            $needScan = $false
        } else {
            Write-Host ("[AVISO] $candidate fallo: " + $p.StatusText + '. Escaneando toda la red Wi-Fi...') -ForegroundColor Yellow
        }
    }

    $selectedDevices = New-Object System.Collections.ArrayList

    while ($selectedDevices.Count -eq 0) {
        if ($needScan) {
            $readyDevices.Clear()
            $issueDevices.Clear()
            $scan = Find-AllNetworkDevices -AdbPath $adb -TargetPort $port -PkgId $appId
            foreach ($d in $scan.ReadyDevices) { [void]$readyDevices.Add($d) }
            foreach ($d in $scan.IssueDevices) { [void]$issueDevices.Add($d) }
            $otherLanIps = $scan.OtherLanIps
            $scannedSubnets = $scan.Subnets
            $needScan = $false
        }

        Write-Host ''
        Write-Host '================================================================' -ForegroundColor Green
        Write-Host ("  DISPOSITIVOS DETECTADOS EN TU RED WI-FI") -ForegroundColor Green
        Write-Host '================================================================' -ForegroundColor Green

        if ($readyDevices.Count -gt 0) {
            Write-Host "  [A] TVs LISTOS POR ADB ($($readyDevices.Count)):" -ForegroundColor Cyan
            for ($i = 0; $i -lt $readyDevices.Count; $i++) {
                $d = $readyDevices[$i]
                if ($d.TvCode -le 0) {
                    $verTxt = "No instalado -> INSTALAR v$appVersion"
                } elseif ($d.TvCode -lt $remoteCode) {
                    $verTxt = "Actual: v$($d.TvName) (code $($d.TvCode)) -> ACTUALIZAR a v$appVersion"
                } else {
                    $verTxt = "Actual: v$($d.TvName) (code $($d.TvCode)) -> AL DIA"
                }
                Write-Host ("    [{0}] {1} | {2} (Android {3}) | {4}" -f ($i + 1), $d.Serial, $d.Model, $d.AndroidRel, $verTxt) -ForegroundColor White
            }
        } else {
            Write-Host '  [A] TVs LISTOS POR ADB: Ninguno todavia.' -ForegroundColor Yellow
        }

        if ($issueDevices.Count -gt 0) {
            Write-Host ''
            Write-Host "  [B] TVs DETECTADOS EN TU WI-FI CON ADB PENDIENTE/CERRADO ($($issueDevices.Count)):" -ForegroundColor Yellow
            foreach ($u in $issueDevices) {
                Write-Host ("    [!] {0} | {1} -> {2}" -f $u.Serial, $u.Model, $u.StatusText) -ForegroundColor DarkYellow
            }
        }

        if ($otherLanIps.Count -gt 0) {
            Write-Host ''
            $shown = ($otherLanIps | Select-Object -First 16) -join ', '
            $more = if ($otherLanIps.Count -gt 16) { " (+$($otherLanIps.Count - 16) mas)" } else { '' }
            Write-Host "  [C] Otros equipos activos en tu Wi-Fi (ARP): $shown$more" -ForegroundColor DarkGray
        }

        Write-Host ''
        if ($readyDevices.Count -eq 1 -and $issueDevices.Count -eq 0 -and $allDevices) {
            [void]$selectedDevices.Add($readyDevices[0])
            Write-Host ("[OK] Seleccionado automaticamente: " + $readyDevices[0].Model + " (" + $readyDevices[0].Serial + ")") -ForegroundColor Green
            break
        }
        if ($readyDevices.Count -gt 0 -and $allDevices -and $issueDevices.Count -eq 0) {
            foreach ($d in $readyDevices) { [void]$selectedDevices.Add($d) }
            Write-Host ("[OK] Modo multi-TV automatico: procesando TODOS los " + $selectedDevices.Count + " TVs listos.") -ForegroundColor Green
            break
        }

        Write-Host '  Opciones:' -ForegroundColor Cyan
        if ($readyDevices.Count -gt 0) {
            Write-Host '    [Enter / T] Instalar o actualizar en TODOS los TVs listos' -ForegroundColor Green
            Write-Host '    [1,2...]    Elegir numeros especificos (ej. 1 o 1,2)' -ForegroundColor White
        }
        Write-Host '    [P]         Emparejar TV Android 11-16 por codigo Wi-Fi (adb pair)' -ForegroundColor White
        Write-Host '    [M]         Conectar una IP:puerto manualmente (ej. 192.168.100.6:5555)' -ForegroundColor White
        Write-Host '    [R]         Re-escanear toda la red Wi-Fi' -ForegroundColor White
        Write-Host '    [S]         Salir' -ForegroundColor DarkGray
        Write-Host ''

        $promptTxt = if ($readyDevices.Count -gt 0) { 'Elige opcion (Enter = instalar en TODOS los listos)' } else { 'Elige opcion (P = emparejar, M = IP manual, R = re-escanear, S = salir)' }
        $choice = Read-Host $promptTxt
        $choice = if ($choice) { $choice.Trim() } else { '' }
        $up = $choice.ToUpper()

        if ($up -eq 'S' -or $up -eq 'Q' -or $up -eq 'SALIR') {
            Write-Host 'Saliendo del instalador.' -ForegroundColor Yellow
            return
        }
        if ($up -eq 'R') {
            $needScan = $true
            continue
        }
        if ($up -eq 'P') {
            Write-Host ''
            Write-Host '--- Emparejar Android TV 11-16 (Depuracion inalambrica) ---' -ForegroundColor Cyan
            Write-Host 'En tu TV ve a: Ajustes -> Opciones de desarrollador -> Depuracion inalambrica -> Vincular con codigo.' -ForegroundColor Yellow
            $pairAddr = (Read-Host 'IP:puerto de vinculacion (ej. 192.168.100.6:37123)').Trim()
            $pairCode = (Read-Host 'Codigo de 6 digitos').Trim()
            if ($pairAddr -and $pairCode) {
                $pr = Invoke-Adb -AdbPath $adb -ArgList @('pair', $pairAddr, $pairCode) -TimeoutMs 15000
                Write-Host $pr.Output -ForegroundColor Cyan
                $connAddr = (Read-Host 'Ahora escribe IP:puerto principal de Depuracion inalambrica (ej. 192.168.100.6:41289)').Trim()
                if ($connAddr) {
                    $p = Probe-AdbCandidate -AdbPath $adb -Serial $connAddr -PkgId $appId
                    if ($p.Ready) {
                        [void]$readyDevices.Add($p)
                        Write-Host ("[OK] TV emparejado y listo: " + $p.Model + " (" + $p.Serial + ")") -ForegroundColor Green
                    } else {
                        Write-Host ("[ERROR] " + $p.StatusText) -ForegroundColor Red
                    }
                }
            }
            continue
        }
        if ($up -eq 'M') {
            $typed = (Read-Host "Escribe IP o IP:puerto (ej. 192.168.100.6 o 192.168.100.6:$port)").Trim()
            if ($typed) {
                $cand = if ($typed -match ':\d+$') { $typed } else { "${typed}:${port}" }
                Write-Host "Probando $cand..." -ForegroundColor Cyan
                $p = Probe-AdbCandidate -AdbPath $adb -Serial $cand -PkgId $appId
                if ($p.Ready) {
                    $exists = $false
                    foreach ($x in $readyDevices) { if ($x.Serial -eq $p.Serial) { $exists = $true } }
                    if (-not $exists) { [void]$readyDevices.Add($p) }
                    Write-Host ("[OK] Conectado: " + $p.Model + " (Android " + $p.AndroidRel + ") en " + $p.Serial) -ForegroundColor Green
                } else {
                    Write-Host ("[ERROR] No se pudo conectar a $cand -> " + $p.StatusText) -ForegroundColor Red
                }
            }
            continue
        }

        if ($readyDevices.Count -eq 0) {
            Write-Host 'No hay TVs listos por ADB aun. Usa [P], [M] o [R].' -ForegroundColor Yellow
            continue
        }

        if ($up -in @('', 'T', 'ALL', 'TODOS', '*')) {
            foreach ($d in $readyDevices) { [void]$selectedDevices.Add($d) }
        } else {
            foreach ($part in ($choice -split '[,\s]+')) {
                $idx = 0
                if ([int]::TryParse($part, [ref]$idx)) {
                    $pos = $idx - 1
                    if ($pos -ge 0 -and $pos -lt $readyDevices.Count) {
                        $candDev = $readyDevices[$pos]
                        $dup = $false
                        foreach ($s in $selectedDevices) { if ($s.Serial -eq $candDev.Serial) { $dup = $true } }
                        if (-not $dup) { [void]$selectedDevices.Add($candDev) }
                    }
                }
            }
            if ($selectedDevices.Count -eq 0) {
                Write-Host 'Seleccion invalida. Escribe un numero de la lista, T para todos, P, M, R o S.' -ForegroundColor Yellow
            }
        }
    }

    # 4) Descargar y verificar SHA-256 del APK UNA sola vez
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
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $downloadUri -OutFile $apkFile
        } catch {
            Write-Host ("[ERROR CRITICO] Fallo la descarga del APK: " + $_.Exception.Message) -ForegroundColor Red
            return
        }
        if (-not (Test-Path $apkFile)) {
            Write-Host 'ERROR CRITICO: No se encontro el archivo APK descargado.' -ForegroundColor Red
            return
        }
        $size = (Get-Item $apkFile).Length
        if ($size -lt 10000000) {
            Write-Host "ERROR CRITICO: APK descargado invalido ($size bytes). Verifica tu conexion a Internet." -ForegroundColor Red
            return
        }
        if ($manifest -and $manifest.sha256 -and -not $env:NERALU_APK_URL) {
            $expectedHash = ([string]$manifest.sha256).Trim().ToLower()
            $actualHash = (Get-FileHash -Path $apkFile -Algorithm SHA256).Hash.ToLower()
            if ($actualHash -ne $expectedHash) {
                Write-Host "ERROR CRITICO: SHA256 no coincide con version.json (esperado: $expectedHash, actual: $actualHash)." -ForegroundColor Red
                return
            }
            Write-Host ("[OK] APK v$appVersion descargado (" + [math]::Round($size / 1MB, 1) + ' MB) y SHA-256 verificado.') -ForegroundColor Green
        } else {
            Write-Host ("[OK] APK v$appVersion descargado (" + [math]::Round($size / 1MB, 1) + ' MB).') -ForegroundColor Green
        }
    }

    # Helper para instalar APK con 3 niveles de respaldo (streamed -r -g -> streamed -r -> push + pm install)
    function Push-ApkReliable {
        param([string]$Target, [string]$LocalApk, [bool]$AllowReplace)
        $flags1 = if ($AllowReplace) { @('-s', $Target, 'install', '-r', '-g', $LocalApk) } else { @('-s', $Target, 'install', '-g', $LocalApk) }
        $r = Invoke-Adb -AdbPath $adb -ArgList $flags1 -TimeoutMs 120000
        if ($r.Output -match 'Success' -or $r.Output -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') { return $r.Output }

        $flags2 = if ($AllowReplace) { @('-s', $Target, 'install', '-r', $LocalApk) } else { @('-s', $Target, 'install', $LocalApk) }
        $r = Invoke-Adb -AdbPath $adb -ArgList $flags2 -TimeoutMs 120000
        if ($r.Output -match 'Success' -or $r.Output -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') { return $r.Output }

        # Respaldo 3: push a /data/local/tmp + pm install (resuelve fallos de streaming Wi-Fi en Android 9-11)
        Write-Host '  -> Reintentando por metodo seguro (push + pm install)...' -ForegroundColor Yellow
        $remoteTmp = '/data/local/tmp/neralu-update.apk'
        $pushRes = Invoke-Adb -AdbPath $adb -ArgList @('-s', $Target, 'push', $LocalApk, $remoteTmp) -TimeoutMs 120000
        if ($pushRes.ExitCode -ne 0) { return ("push fallo: " + $pushRes.Output) }
        $pmArgs = if ($AllowReplace) { @('-s', $Target, 'shell', 'pm', 'install', '-r', $remoteTmp) } else { @('-s', $Target, 'shell', 'pm', 'install', $remoteTmp) }
        $pmRes = Invoke-Adb -AdbPath $adb -ArgList $pmArgs -TimeoutMs 120000
        [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $Target, 'shell', 'rm', '-f', $remoteTmp) -TimeoutMs 8000)
        return $pmRes.Output
    }

    # 5) Procesar CADA TV seleccionado
    $results = New-Object System.Collections.ArrayList
    foreach ($dev in $selectedDevices) {
        $target = $dev.Serial
        Write-Host ''
        Write-Host '----------------------------------------------------------------' -ForegroundColor DarkCyan
        Write-Host ("  Procesando: " + $dev.Model + " (Android " + $dev.AndroidRel + ") en $target") -ForegroundColor Cyan
        Write-Host '----------------------------------------------------------------' -ForegroundColor DarkCyan

        if ($doRestore) {
            Write-Host 'Restaurando launchers originales de fabrica...' -ForegroundColor Yellow
            foreach ($p in $stockPkgs) {
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'enable', $p) -TimeoutMs 8000)
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'install-existing', $p) -TimeoutMs 8000)
            }
            Write-Host "[OK] Launchers originales restaurados en $target." -ForegroundColor Green
            [void]$results.Add([PSCustomObject]@{ Device = $target; Model = $dev.Model; Status = 'RESTAURADO'; Note = 'Launchers stock activos' })
            continue
        }

        if ($doInstall) {
            $needsPush = $forceInstall -or ($dev.TvCode -lt $remoteCode)
            if (-not $needsPush) {
                Write-Host "[3/5] Ya esta actualizado en v$($dev.TvName) (code $($dev.TvCode) >= $remoteCode)." -ForegroundColor Green
            } else {
                Write-Host "[3/5] Instalando APK v$appVersion en $target..." -ForegroundColor Cyan
                $installOut = Push-ApkReliable -Target $target -LocalApk $apkFile -AllowReplace $true

                if ($installOut -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE') {
                    Write-Host '[AVISO] Firma anterior incompatible (INSTALL_FAILED_UPDATE_INCOMPATIBLE).' -ForegroundColor Yellow
                    Write-Host '[Anti-Brick] Asegurando launchers de fabrica antes de migrar firma (1 sola vez)...' -ForegroundColor Yellow
                    foreach ($p in $stockPkgs) {
                        [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'enable', $p) -TimeoutMs 8000)
                    }
                    Write-Host "[3/5] Desinstalando firma antigua e instalando v$appVersion limpio..." -ForegroundColor Yellow
                    [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'uninstall', $appId) -TimeoutMs 25000)
                    $installOut = Push-ApkReliable -Target $target -LocalApk $apkFile -AllowReplace $false
                }

                if ($installOut -notmatch 'Success') {
                    Write-Host "ERROR CRITICO en $target : adb install fallo." -ForegroundColor Red
                    Write-Host $installOut.Trim() -ForegroundColor Red
                    [void]$results.Add([PSCustomObject]@{ Device = $target; Model = $dev.Model; Status = 'ERROR'; Note = 'adb install fallo' })
                    continue
                }

                $vRes = Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'package', $appId) -TimeoutMs 10000
                $finalCode = 0
                $finalName = ''
                if ($vRes.Output -match 'versionCode=(\d+)') { $finalCode = [int]$Matches[1] }
                if ($vRes.Output -match 'versionName=([^\s]+)') { $finalName = $Matches[1].Trim() }
                if ($finalCode -lt $remoteCode) {
                    Write-Host "ERROR CRITICO: $target sigue en v$finalName (code $finalCode) en vez de v$appVersion (code $remoteCode)." -ForegroundColor Red
                    [void]$results.Add([PSCustomObject]@{ Device = $target; Model = $dev.Model; Status = 'ERROR'; Note = "Version quedo en v$finalName" })
                    continue
                }
                Write-Host "[OK] Verificado en TV: versionName=$finalName (versionCode=$finalCode)" -ForegroundColor Green
            }
        }

        if ($doPerms) {
            Write-Host '[4/5] Aplicando permisos TV completos (Seguir viendo, EPG, anti-cierre OEM)...' -ForegroundColor Cyan
            $permCmds = @(
                @('appops', 'set', $appId, 'GET_USAGE_STATS', 'allow'),
                @('appops', 'set', $appId, 'WRITE_SETTINGS', 'allow'),
                @('appops', 'set', $appId, 'SYSTEM_ALERT_WINDOW', 'allow'),
                @('appops', 'set', $appId, 'ACCESS_RESTRICTED_SETTINGS', 'allow'),
                @('appops', 'set', $appId, 'AUTO_START', 'allow'),
                @('appops', 'set', $appId, 'RUN_IN_BACKGROUND', 'allow'),
                @('appops', 'set', $appId, 'RUN_ANY_IN_BACKGROUND', 'allow'),
                @('dumpsys', 'deviceidle', 'whitelist', "+$appId"),
                @('pm', 'grant', $appId, 'android.permission.WRITE_SECURE_SETTINGS'),
                @('pm', 'grant', $appId, 'android.permission.POST_NOTIFICATIONS'),
                @('pm', 'grant', $appId, 'android.permission.READ_TV_LISTINGS'),
                @('pm', 'grant', $appId, 'com.android.providers.tv.permission.READ_EPG_DATA'),
                @('pm', 'grant', $appId, 'com.android.providers.tv.permission.WRITE_EPG_DATA')
            )
            foreach ($cmd in $permCmds) {
                [void](Invoke-Adb -AdbPath $adb -ArgList (@('-s', $target, 'shell') + $cmd) -TimeoutMs 8000)
            }
        }

        $disabledOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'list', 'packages', '-d') -TimeoutMs 10000).Output
        $disabledSet = @{}
        foreach ($dLine in ($disabledOut -split "`r?`n")) {
            if ($dLine -match 'package:([^\s]+)') {
                $disabledSet[$Matches[1].Trim().ToLowerInvariant()] = $true
            }
        }

        # Auto-reparacion OEM: rehabilitar solo recursos criticos del mando si fueron deshabilitados antes
        $criticalRemotePkgs = @('com.xiaomi.mitv.res', 'com.google.android.tv.remote.service')
        foreach ($cPkg in $criticalRemotePkgs) {
            if ($disabledSet.ContainsKey($cPkg)) {
                Write-Host "[Auto-Check] Rehabilitando recurso critico del control remoto ($cPkg)..." -ForegroundColor Yellow
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'enable', $cPkg) -TimeoutMs 8000)
                $disabledSet.Remove($cPkg)
            }
        }

        if ($doServices) {
            # Modo Video 0% Conflicto: desacoplar Neralu A11y y purgar servicios fantasma de apps deshabilitadas
            $aRes = Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'settings', 'get', 'secure', 'enabled_accessibility_services') -TimeoutMs 8000
            $curA11y = $aRes.Output.Trim()
            $otherA11y = @()
            if ($curA11y -and $curA11y -ne 'null') {
                $otherA11y = @($curA11y -split ':' | Where-Object {
                    $entry = $_.Trim()
                    if ($entry -eq '' -or $entry -match [regex]::Escape('NeraluRemoteAccessibilityService')) { return $false }
                    $entryPkg = ($entry -split '/')[0].Trim().ToLowerInvariant()
                    if ($entryPkg -and $disabledSet.ContainsKey($entryPkg)) { return $false }
                    return $true
                })
            }
            if ($otherA11y.Count -eq 0) {
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'settings', 'delete', 'secure', 'enabled_accessibility_services') -TimeoutMs 8000)
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'settings', 'put', 'secure', 'accessibility_enabled', '0') -TimeoutMs 8000)
            } else {
                $mergedA11y = ($otherA11y -join ':')
                [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'settings', 'put', 'secure', 'enabled_accessibility_services', $mergedA11y) -TimeoutMs 8000)
            }
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'cmd', 'notification', 'allow_listener', $media) -TimeoutMs 8000)
        }

        if ($doHome) {
            Write-Host '[5/5] Fijando Neralu TV Launcher como Inicio...' -ForegroundColor Cyan
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'cmd', 'role', 'add-role-holder', 'android.app.role.HOME', $appId) -TimeoutMs 8000)
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'set-home-activity', $mainAct) -TimeoutMs 8000)
        }

        if ($doLock) {
            $chk = Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'path', $appId) -TimeoutMs 8000
            if ($chk.Output -match 'package:') {
                Write-Host '[Anti-Brick OK] Desactivando launcher stock de forma reversible (Couch TV y Claro TV intactos)...' -ForegroundColor Yellow
                foreach ($p in $stockPkgs) {
                    [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'disable-user', '--user', '0', $p) -TimeoutMs 8000)
                }
            }
        }

        if ($doHome) {
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'am', 'start', '-W', '-a', 'android.intent.action.MAIN', '-c', 'android.intent.category.HOME', '-n', $mainAct) -TimeoutMs 10000)
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'input', 'keyevent', '3') -TimeoutMs 6000)
            Start-Sleep -Milliseconds 900
        }

        # Verificacion automatica post-actualizacion: foco D-Pad, control remoto y Bluetooth
        Write-Host '[Auto-Check] Comprobando foco de pantalla, control remoto y Bluetooth...' -ForegroundColor Cyan
        $winOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'window', 'windows') -TimeoutMs 10000).Output
        $focusLine = ($winOut -split "`r?`n" | Where-Object { $_ -match 'mCurrentFocus=' } | Select-Object -First 1)
        if ($doHome -and ($focusLine -notmatch [regex]::Escape($appId))) {
            Write-Host '[Auto-Check] Otra ventana retenia el foco; trayendo Neralu TV al frente...' -ForegroundColor Yellow
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'input', 'keyevent', '3') -TimeoutMs 6000)
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'am', 'start', '-W', '-n', $mainAct) -TimeoutMs 10000)
            Start-Sleep -Milliseconds 800
            $winOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'window', 'windows') -TimeoutMs 10000).Output
            $focusLine = ($winOut -split "`r?`n" | Where-Object { $_ -match 'mCurrentFocus=' } | Select-Object -First 1)
        }
        $focusOk = if ($focusLine -match [regex]::Escape($appId)) { 'OK (Neralu TV)' } else { 'Revisar' }

        # Activar foco D-Pad limpio dentro de Neralu TV
        if ($doHome) {
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'input', 'keyevent', '20') -TimeoutMs 6000)
        }

        $btOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'bluetooth_manager') -TimeoutMs 10000).Output
        $inOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'input') -TimeoutMs 10000).Output
        $btOn = ($btOut -match 'enabled:\s*true' -or $btOut -match 'state:\s*ON')
        $hasBondedRemote = ($btOut -match 'Xiaomi RC|Mi Remote|TV Remote|Remote|RC\b')
        $remoteDeviceLine = ($inOut -split "`r?`n" | Where-Object { $_ -match 'Device \d+:\s*.*(Xiaomi RC|Mi Remote|Remote|cec_input|keypad)' } | Select-Object -First 1)
        $hasBtRemoteInInput = ($inOut -match 'Xiaomi RC|Mi Remote|TV Remote|Bluetooth.*Remote')

        # NUNCA llamar 'svc bluetooth disable' cuando Bluetooth ya esta encendido:
        # los mandos BLE (como Xiaomi RC) entran en reposo al no pulsar teclas y desaparecen
        # temporalmente de 'dumpsys input'. Apagar BT desconectaria la bocina A2DP y el mando.
        if (-not $btOn) {
            Write-Host '[Auto-Check] Bluetooth estaba apagado en el TV; encendiendolo...' -ForegroundColor Yellow
            [void](Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'svc', 'bluetooth', 'enable') -TimeoutMs 8000)
            Start-Sleep -Seconds 2
            $btOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'bluetooth_manager') -TimeoutMs 10000).Output
            $inOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'input') -TimeoutMs 10000).Output
            $btOn = ($btOut -match 'enabled:\s*true' -or $btOut -match 'state:\s*ON')
            $hasBtRemoteInInput = ($inOut -match 'Xiaomi RC|Mi Remote|TV Remote|Bluetooth.*Remote')
            $remoteDeviceLine = ($inOut -split "`r?`n" | Where-Object { $_ -match 'Device \d+:\s*.*(Xiaomi RC|Mi Remote|Remote|cec_input|keypad)' } | Select-Object -First 1)
        }

        $btStatusTxt = if ($btOn) { 'ON (intacto)' } else { 'OFF' }
        $remoteTxt = if ($hasBtRemoteInInput) {
            'OK (Bluetooth activo)'
        } elseif ($hasBondedRemote -and $btOn) {
            'OK (BLE emparejado en reposo — pulsa una tecla del mando)'
        } elseif ($remoteDeviceLine) {
            'OK (CEC/IR activo)'
        } else {
            'Revisar pilas/BT'
        }
        $hasA2dpSpeaker = ($btOut -match 'A2dpOffloadEnabled:\s*false' -and $btOut -match 'ConnectionState:\s*STATE_CONNECTED')

        # Diagnostico final en vivo
        $opsOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'appops', 'get', $appId) -TimeoutMs 8000).Output
        $usageOk = if ($opsOut -match 'GET_USAGE_STATS:\s*allow') { 'OK' } else { 'Revisar' }
        $writeOk = if ($opsOut -match 'WRITE_SETTINGS:\s*allow') { 'OK' } else { 'Revisar' }
        $overOk  = if ($opsOut -match 'SYSTEM_ALERT_WINDOW:\s*allow') { 'OK' } else { 'Revisar' }
        $a11yEnabledVal = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'settings', 'get', 'secure', 'accessibility_enabled') -TimeoutMs 8000).Output.Trim()
        $a11yOk  = if ($a11yEnabledVal -eq '0' -or $a11yEnabledVal -eq 'null' -or $a11yEnabledVal -eq '') { 'Bajo demanda (0% conflicto video)' } else { 'Activa externa' }
        $pkgDumpFinal = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'dumpsys', 'package', $appId) -TimeoutMs 10000).Output
        $tvListOk = if ($pkgDumpFinal -match 'android\.permission\.READ_TV_LISTINGS:\s*granted=true') { 'OK' } else { 'Revisar' }
        $pkgsOut = (Invoke-Adb -AdbPath $adb -ArgList @('-s', $target, 'shell', 'pm', 'list', 'packages') -TimeoutMs 10000).Output
        $detectedApps = @()
        if ($pkgsOut -match 'youtube|smarttube') { $detectedApps += 'YouTube' }
        if ($pkgsOut -match 'movio') { $detectedApps += 'Movio' }
        if ($pkgsOut -match 'claro|com\.dla\.android') { $detectedApps += 'Claro TV/Video' }
        if ($pkgsOut -match 'couchtv') { $detectedApps += 'Couch TV (coexistencia segura OK)' }
        Write-Host "  READ_TV_LISTINGS: $tvListOk | USAGE: $usageOk | WRITE: $writeOk | OVERLAY: $overOk | A11Y: $a11yOk" -ForegroundColor Green
        Write-Host "  CONTROL REMOTO: $remoteTxt | FOCO: $focusOk | BLUETOOTH: $btStatusTxt" -ForegroundColor Green
        if ($hasA2dpSpeaker) {
            Write-Host '  [Aviso BT] Bocina/audio Bluetooth conectado (A2DP software): si notas tirones en video o en el mando, prueba desconectar la bocina BT.' -ForegroundColor Yellow
        }
        if ($detectedApps.Count -gt 0) {
            Write-Host ('  Apps detectadas: ' + ($detectedApps -join ', ')) -ForegroundColor Cyan
        }
        [void]$results.Add([PSCustomObject]@{ Device = $target; Model = $dev.Model; Status = 'OK'; Note = "v$appVersion verificada ($remoteTxt)" })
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
}

try {
    Invoke-NeraluInstaller
} catch {
    Write-Host ''
    Write-Host '[ERROR INESPERADO] El instalador detecto un fallo:' -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
        Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkYellow
    }
} finally {
    if ($env:NERALU_FROM_BAT -ne 'true') {
        Write-Host ''
        try { [void](Read-Host 'Presiona Enter para cerrar') } catch {}
    }
}
