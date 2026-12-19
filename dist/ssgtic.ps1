# ============================================================================
# SSGTIC Toolkit v1.3.0 - Compilado em 2026-12-19 19:29:06
# Uso: irm lobbytech.com.br/win | iex
# ============================================================================

# --- BEGIN: src/00-Header.ps1 ---
<#
.SYNOPSIS
    SSGTIC Toolkit - Diagnóstico, Limpeza e Correção de Erros para Suporte TI.
.DESCRIPTION
    Script compilado para execução direta via: irm <URL>/ssgtic.ps1 | iex
#>

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$Script:SsgticVersion = "1.3.0"
$Script:LogDir = "C:\SSGTIC\Logs"

if (-not (Test-Path $Script:LogDir)) {
    try {
        New-Item -Path $Script:LogDir -ItemType Directory -Force | Out-Null
    } catch {
        $Script:LogDir = $env:TEMP
    }
}

$Script:LogFile = Join-Path $Script:LogDir "ssgtic_$(Get-Date -Format 'yyyyMMdd').log"

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-SsgticLog {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$timestamp] [$Level] $Message"
    try {
        Add-Content -Path $Script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

function Write-StatusLine {
    param(
        [ValidateSet("OK", "ATENCAO", "CRITICO", "INFO")]
        [string]$Status,
        [string]$Label,
        [string]$Detail
    )

    $tag = switch ($Status) {
        "OK"      { "[OK]     " }
        "ATENCAO" { "[ATENÇÃO]" }
        "CRITICO" { "[CRÍTICO]" }
        "INFO"    { "[INFO]   " }
    }

    $color = switch ($Status) {
        "OK"      { "Green" }
        "ATENCAO" { "Yellow" }
        "CRITICO" { "Red" }
        "INFO"    { "Cyan" }
    }

    Write-Host -NoNewline "$tag " -ForegroundColor $color
    Write-Host -NoNewline ("{0,-24}: " -f $Label) -ForegroundColor White
    Write-Host $Detail -ForegroundColor Gray
}

function Pause {
    [void](Read-Host "`nPressione Enter para continuar")
}

function Confirm-SsgticAction {
    param([string]$Prompt)
    $ans = Read-Host "$Prompt [S/N]"
    return ($ans -match '^\s*(s|sim|y|yes)\s*$')
}

function Get-SsgticEvents {
    # Retorna eventos ou lista vazia; Ok=$false somente em falha real (não em "nenhum evento").
    param([hashtable]$Filter)
    try {
        return [pscustomobject]@{ Ok = $true; Events = @(Get-WinEvent -FilterHashtable $Filter -ErrorAction Stop) }
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*' -or $_.Exception.Message -match 'No events were found|Nenhum evento') {
            return [pscustomobject]@{ Ok = $true; Events = @() }
        }
        return [pscustomobject]@{ Ok = $false; Events = @() }
    }
}

# --- END: src/00-Header.ps1 ---

# --- BEGIN: src/01-Diagnostico.ps1 ---
function Invoke-SsgticDiagnostic {
    param(
        [switch]$Quiet
    )

    Write-SsgticLog "Iniciando diagnóstico completo (Raio-X v$Script:SsgticVersion)"
    $report = [ordered]@{
        Versao           = $Script:SsgticVersion
        Timestamp        = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        Hostname         = $env:COMPUTERNAME
        Usuario          = "$env:USERDOMAIN\$env:USERNAME"
        IsAdmin          = (Test-IsAdmin)
        Sistema          = $null
        Reinicios        = @{}
        Bateria          = @{}
        Volumes          = @()
        Discos           = @()
        DriversComErro   = $null
        HoraNTP          = $null
        ReinicioPendente = $null
        ErrosApps        = $null
        Rede             = $null
    }

    # 1. Info Básica do Sistema
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $uptime = if ($os -and $os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { [TimeSpan]::Zero }

    $report.Sistema = [ordered]@{
        OS     = if ($os) { "$($os.Caption) ($($os.Version))" } else { "Não foi possível verificar" }
        Modelo = if ($cs) { "$($cs.Manufacturer) $($cs.Model)" } else { "Não foi possível verificar" }
        Serial = if ($bios) { $bios.SerialNumber } else { "N/A" }
        RAM_GB = if ($cs) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
        Uptime = "{0}d {1:D2}h {2:D2}m" -f $uptime.Days, $uptime.Hours, $uptime.Minutes
    }

    if (-not $Quiet) {
        Clear-Host
        Write-Host "============= RAIO-X / DIAGNÓSTICO - SSGTIC v$Script:SsgticVersion =============" -ForegroundColor Cyan
        Write-Host "Máquina : $($report.Hostname) | Usuário: $($report.Usuario)" -ForegroundColor White
        Write-Host "Modelo  : $($report.Sistema.Modelo) | S/N: $($report.Sistema.Serial)" -ForegroundColor Gray
        Write-Host "Sistema : $($report.Sistema.OS) | RAM: $($report.Sistema.RAM_GB) GB | Uptime: $($report.Sistema.Uptime)" -ForegroundColor Gray
        if (-not $report.IsAdmin) {
            Write-Host "AVISO   : Rodando SEM privilégios de Administrador (alguns testes podem falhar)." -ForegroundColor Yellow
        }
        Write-Host "-------------------------------------------------------------------" -ForegroundColor DarkGray
    }

    # 2. Reinícios Inesperados (Kernel-Power 41 & 6008) + BSOD (1001) últimos 14 dias
    $since = (Get-Date).AddDays(-14)
    $rKp = Get-SsgticEvents @{LogName='System'; Id=41; StartTime=$since}
    $rEv = Get-SsgticEvents @{LogName='System'; Id=6008; StartTime=$since}
    $rBs = Get-SsgticEvents @{LogName='System'; Id=1001; StartTime=$since}
    $kp41   = $rKp.Events
    $ev6008 = $rEv.Events
    $bsod   = @($rBs.Events | Where-Object { $_.ProviderName -match 'BugCheck|WER' })
    $evCheckOk = ($rKp.Ok -and $rEv.Ok -and $rBs.Ok)

    $minidumpOk = $true
    $minidumps = @()
    if (Test-Path "C:\Windows\Minidump") {
        try {
            $minidumps = @(Get-ChildItem -Path "C:\Windows\Minidump" -Filter "*.dmp" -ErrorAction Stop | Sort-Object LastWriteTime -Descending)
        } catch {
            $minidumpOk = $false
        }
    }

    $report.Reinicios = @{
        ConsultaEventosOk   = $evCheckOk
        ConsultaMinidumpOk  = $minidumpOk
        KernelPower41Count  = $kp41.Count
        KernelPower41Dates  = @($kp41 | Select-Object -First 5 | ForEach-Object { $_.TimeCreated.ToString("dd/MM HH:mm") })
        Unexpected6008Count = $ev6008.Count
        BugCheckCount       = $bsod.Count
        MinidumpCount       = $minidumps.Count
        LatestMinidump      = if ($minidumps.Count -gt 0) { $minidumps[0].LastWriteTime.ToString("dd/MM/yyyy HH:mm") } else { $null }
    }

    if (-not $Quiet) {
        if (-not $evCheckOk) {
            Write-StatusLine "ATENCAO" "Reinícios Inesperados" "Não foi possível verificar o log System (permissão ou serviço de eventos)"
        } elseif ($kp41.Count -gt 0) {
            Write-StatusLine "CRITICO" "Reinícios (ID 41)" "$($kp41.Count) evento(s) Kernel-Power nos últimos 14 dias (último: $($report.Reinicios.KernelPower41Dates[0]))"
        } elseif ($ev6008.Count -gt 0) {
            Write-StatusLine "ATENCAO" "Desligamentos (6008)" "$($ev6008.Count) desligamento(s) inesperado(s) nos últimos 14 dias"
        } else {
            Write-StatusLine "OK" "Reinícios Inesperados" "Nenhum evento Kernel-Power 41 ou 6008 nos últimos 14 dias"
        }

        if (-not $minidumpOk) {
            Write-StatusLine "ATENCAO" "Tela Azul (BSOD)" "Não foi possível ler C:\Windows\Minidump (requer Administrador)"
        } elseif ($minidumps.Count -gt 0 -or $bsod.Count -gt 0) {
            $detailDump = if ($minidumps.Count -gt 0) { "$($minidumps.Count) arquivo(s) .dmp (último: $($report.Reinicios.LatestMinidump))" } else { "$($bsod.Count) evento(s) BugCheck" }
            Write-StatusLine "CRITICO" "Tela Azul (BSOD)" $detailDump
        } else {
            Write-StatusLine "OK" "Tela Azul (BSOD)" "Nenhum Minidump ou BugCheck recente"
        }
    }

    # 3. Bateria (Saúde real via WMI)
    try {
        $batteries = @(Get-CimInstance Win32_Battery -ErrorAction Stop)
        if ($batteries.Count -eq 0) {
            $report.Bateria = @{ ConsultaOk = $true; Presente = $false }
            if (-not $Quiet) {
                Write-StatusLine "INFO" "Bateria" "Nenhuma bateria detectada (Desktop ou driver ausente)"
            }
        } else {
            $static = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue | Select-Object -First 1
            $full   = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue | Select-Object -First 1
            $bat    = $batteries[0]

            $healthPct = $null
            if ($static -and $full -and $static.DesignedCapacity -gt 0) {
                $healthPct = [math]::Round(($full.FullChargedCapacity / $static.DesignedCapacity) * 100, 1)
            }

            $report.Bateria = @{
                ConsultaOk       = $true
                Presente         = $true
                CargaAtualPct    = $bat.EstimatedChargeRemaining
                Status           = $bat.BatteryStatus
                DesignedCapacity = if ($static) { $static.DesignedCapacity } else { $null }
                FullCapacity     = if ($full) { $full.FullChargedCapacity } else { $null }
                SaudePct         = $healthPct
            }

            if (-not $Quiet) {
                if ($null -ne $healthPct) {
                    $batStatus = if ($healthPct -lt 50) { "CRITICO" } elseif ($healthPct -lt 75) { "ATENCAO" } else { "OK" }
                    Write-StatusLine $batStatus "Saúde da Bateria" "Saúde: $healthPct% (Atual: $($bat.EstimatedChargeRemaining)% | Design: $($static.DesignedCapacity) mWh / Full: $($full.FullChargedCapacity) mWh)"
                } else {
                    Write-StatusLine "ATENCAO" "Saúde da Bateria" "Carga: $($bat.EstimatedChargeRemaining)% (Não foi possível ler capacidade WMI)"
                }
            }
        }
    } catch {
        $report.Bateria = @{ ConsultaOk = $false; Erro = $_.Exception.Message }
        if (-not $Quiet) {
            Write-StatusLine "ATENCAO" "Bateria" "Não foi possível verificar ($($_.Exception.Message))"
        }
    }

    # 4. Espaço Livre por Volume (C:, D:, etc.)
    try {
        $vols = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop)
        if ($vols.Count -eq 0) {
            if (-not $Quiet) { Write-StatusLine "ATENCAO" "Volumes / Espaço" "Não foi possível verificar volumes locais" }
        } else {
            foreach ($v in $vols) {
                $totalGB = [math]::Round($v.Size / 1GB, 1)
                $freeGB  = [math]::Round($v.FreeSpace / 1GB, 1)
                $freePct = if ($v.Size -gt 0) { [math]::Round(($v.FreeSpace / $v.Size) * 100, 1) } else { 0 }
                $vInfo = [ordered]@{
                    Unidade = $v.DeviceID
                    TotalGB = $totalGB
                    LivreGB = $freeGB
                    LivrePct = $freePct
                }
                $report.Volumes += $vInfo

                if (-not $Quiet) {
                    $vStatus = if ($freeGB -lt 10 -or $freePct -lt 10) { "CRITICO" } elseif ($freeGB -lt 20 -or $freePct -lt 15) { "ATENCAO" } else { "OK" }
                    Write-StatusLine $vStatus "Espaço ($($v.DeviceID))" "$freeGB GB livres de $totalGB GB ($freePct% livre)"
                }
            }
        }
    } catch {
        if (-not $Quiet) {
            Write-StatusLine "ATENCAO" "Volumes / Espaço" "Não foi possível verificar ($($_.Exception.Message))"
        }
    }

    # 5. Discos Físicos (SMART / Saúde / Temperatura / Erros)
    try {
        $disks = @(Get-PhysicalDisk -ErrorAction Stop)
        if ($disks.Count -eq 0) {
            if (-not $Quiet) { Write-StatusLine "ATENCAO" "Discos Físicos" "Nenhum disco retornado pela consulta" }
        } else {
            foreach ($d in $disks) {
                $rel = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
                $diskInfo = [ordered]@{
                    Nome       = $d.FriendlyName
                    MediaType  = $d.MediaType
                    Health     = $d.HealthStatus
                    SizeGB     = [math]::Round($d.Size / 1GB, 0)
                    TempC      = if ($rel) { $rel.Temperature } else { $null }
                    ReadErrors = if ($rel) { $rel.ReadErrorsTotal } else { $null }
                    WearPct    = if ($rel) { $rel.Wear } else { $null }
                }
                $report.Discos += $diskInfo

                if (-not $Quiet) {
                    $dStatus = if ($d.HealthStatus -ne "Healthy" -or ($rel -and $rel.ReadErrorsTotal -gt 0)) { "CRITICO" } elseif ($rel -and $rel.Temperature -ge 60) { "ATENCAO" } else { "OK" }
                    $extra = @()
                    if ($diskInfo.TempC) { $extra += "Temp: $($diskInfo.TempC)°C" }
                    if ($null -ne $diskInfo.ReadErrors) { $extra += "Erros Leitura: $($diskInfo.ReadErrors)" }
                    if ($null -ne $diskInfo.WearPct) { $extra += "Desgaste: $($diskInfo.WearPct)%" }
                    $extraStr = if ($extra.Count -gt 0) { " | " + ($extra -join " | ") } else { "" }
                    Write-StatusLine $dStatus "Disco ($($diskInfo.SizeGB)GB)" "$($d.FriendlyName) [$($d.HealthStatus)]$extraStr"
                }
            }
        }
    } catch {
        if (-not $Quiet) {
            Write-StatusLine "ATENCAO" "Discos Físicos" "Não foi possível verificar SMART ($($_.Exception.Message))"
        }
    }

    # 6. Drivers / Dispositivos PnP com erro
    try {
        $badDevices = @(Get-PnpDevice -ErrorAction Stop | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' })
        $report.DriversComErro = @($badDevices | Select-Object Name, FriendlyName, Status, InstanceId)
        if (-not $Quiet) {
            if ($badDevices.Count -gt 0) {
                $names = ($badDevices | Select-Object -First 2 -ExpandProperty FriendlyName) -join "; "
                Write-StatusLine "ATENCAO" "Drivers / Dispositivos" "$($badDevices.Count) dispositivo(s) com erro ($names)"
            } else {
                Write-StatusLine "OK" "Drivers / Dispositivos" "Todos os dispositivos operando normalmente"
            }
        }
    } catch {
        $report.DriversComErro = $null
        if (-not $Quiet) {
            Write-StatusLine "ATENCAO" "Drivers / Dispositivos" "Não foi possível verificar dispositivos PnP"
        }
    }

    # 7. Data/Hora & NTP
    try {
        $w32tmOut = (w32tm /query /status 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) {
            $report.HoraNTP = @{ ConsultaOk = $false; HoraLocal = (Get-Date -Format "dd/MM/yyyy HH:mm:ss"); Sincronizado = $false }
            if (-not $Quiet) { Write-StatusLine "ATENCAO" "Data / Hora (NTP)" "Não foi possível consultar w32tm (serviço w32time parado?)" }
        } else {
            $ntpOk = ($w32tmOut -notmatch "Local CMOS Clock|Free-running")
            $report.HoraNTP = @{ ConsultaOk = $true; HoraLocal = (Get-Date -Format "dd/MM/yyyy HH:mm:ss"); Sincronizado = $ntpOk }
            if (-not $Quiet) {
                $ntpStatus = if ($ntpOk) { "OK" } else { "ATENCAO" }
                $ntpMsg = if ($ntpOk) { "Hora: $($report.HoraNTP.HoraLocal) (NTP ativo)" } else { "Hora: $($report.HoraNTP.HoraLocal) (Usando relógio local/CMOS)" }
                Write-StatusLine $ntpStatus "Data / Hora (NTP)" $ntpMsg
            }
        }
    } catch {
        if (-not $Quiet) { Write-StatusLine "ATENCAO" "Data / Hora (NTP)" "Não foi possível verificar" }
    }

    # 8. Reinício Pendente
    try {
        $pending = $false
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired") { $pending = $true }
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending") { $pending = $true }
        $report.ReinicioPendente = $pending
        if (-not $Quiet) {
            if ($pending) {
                Write-StatusLine "ATENCAO" "Reinício Pendente" "Há atualizações/instalações aguardando reinicialização"
            } else {
                Write-StatusLine "OK" "Reinício Pendente" "Nenhum reinício pendente detectado"
            }
        }
    } catch {
        $report.ReinicioPendente = $null
        if (-not $Quiet) { Write-StatusLine "ATENCAO" "Reinício Pendente" "Não foi possível verificar Registro" }
    }

    # 9. Falhas recentes de Aplicativos (últimos 7 dias)
    $appSince = (Get-Date).AddDays(-7)
    $rApp = Get-SsgticEvents @{LogName='Application'; Id=1000,1002; StartTime=$appSince}
    if ($rApp.Ok) {
        $appErrs = $rApp.Events
        $report.ErrosApps = @($appErrs | Select-Object -First 10 | ForEach-Object {
            @{ Hora = $_.TimeCreated.ToString("dd/MM HH:mm"); Id = $_.Id; Msg = ($_.Message -split "`n")[0] }
        })
        if (-not $Quiet) {
            if ($appErrs.Count -gt 10) {
                Write-StatusLine "ATENCAO" "Falhas de Apps (7d)" "$($appErrs.Count) travamentos/erros de aplicativos registrados"
            } elseif ($appErrs.Count -gt 0) {
                Write-StatusLine "INFO" "Falhas de Apps (7d)" "$($appErrs.Count) evento(s) registrado(s)"
            } else {
                Write-StatusLine "OK" "Falhas de Apps (7d)" "Nenhuma falha crítica de aplicativo"
            }
        }
    } else {
        $report.ErrosApps = $null
        if (-not $Quiet) { Write-StatusLine "ATENCAO" "Falhas de Apps (7d)" "Não foi possível verificar o log Application" }
    }

    if (-not $Quiet) {
        Write-Host "===================================================================" -ForegroundColor Cyan
    }

    $Script:LastDiagnosticReport = $report
    return $report
}

function Invoke-SsgticNetworkDiagnostic {
    param(
        [string]$TargetHost = "lobbytech.com.br",
        [switch]$SkipTargetPrompt
    )

    Write-Host "`n=== DIAGNÓSTICO DE REDE POR ETAPAS ===" -ForegroundColor Cyan
    if (-not $SkipTargetPrompt) {
        $custom = Read-Host "Destino HTTPS de teste [Enter para usar: $TargetHost]"
        if (-not [string]::IsNullOrWhiteSpace($custom)) {
            $TargetHost = $custom.Trim() -replace '^https?://', '' -replace '/.*$', ''
        }
    }

    Write-SsgticLog "Iniciando diagnóstico de rede para destino: $TargetHost"

    $netResult = [ordered]@{
        DestinoTeste   = $TargetHost
        Adaptador      = $null
        IPv4           = $null
        Gateway        = $null
        GatewayPingOk  = $false
        DNSServers     = @()
        DNSResolveOk   = $false
        HttpsOk        = $false
        Diagnostico    = ""
    }

    # Etapa 1: Adaptador, IP, Gateway e DNS
    try {
        $ipCfg = Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
        if (-not $ipCfg) {
            $ipCfg = Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4Address -ne $null } | Select-Object -First 1
        }
    } catch {
        $ipCfg = $null
    }

    if (-not $ipCfg) {
        $netResult.Diagnostico = "Nenhum adaptador com IPv4 ativo encontrado. Verifique cabo, Wi-Fi ou driver de rede."
        Write-StatusLine "CRITICO" "1. Interface/IP" $netResult.Diagnostico
        if ($Script:LastDiagnosticReport) { $Script:LastDiagnosticReport.Rede = $netResult }
        return $netResult
    }

    $netResult.Adaptador  = $ipCfg.InterfaceAlias
    $netResult.IPv4       = ($ipCfg.IPv4Address | Select-Object -First 1).IPAddress
    $netResult.Gateway    = ($ipCfg.IPv4DefaultGateway | Select-Object -First 1).NextHop
    $netResult.DNSServers = @($ipCfg.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | Select-Object -ExpandProperty ServerAddresses)

    Write-StatusLine "OK" "1. Adaptador / IP" "$($netResult.Adaptador) | IP: $($netResult.IPv4)"

    # Etapa 2: Gateway
    if (-not $netResult.Gateway) {
        $netResult.Diagnostico = "IP configurado ($($netResult.IPv4)), mas sem Gateway padrão. Confira DHCP ou configuração manual de rede."
        Write-StatusLine "CRITICO" "2. Gateway" $netResult.Diagnostico
        if ($Script:LastDiagnosticReport) { $Script:LastDiagnosticReport.Rede = $netResult }
        return $netResult
    }

    try {
        $netResult.GatewayPingOk = Test-Connection -ComputerName $netResult.Gateway -Count 1 -Quiet -ErrorAction Stop
    } catch {
        $netResult.GatewayPingOk = $false
    }

    if ($netResult.GatewayPingOk) {
        Write-StatusLine "OK" "2. Gateway" "Gateway $($netResult.Gateway) respondeu ao ping"
    } else {
        Write-StatusLine "ATENCAO" "2. Gateway" "Gateway $($netResult.Gateway) não respondeu ao ping (pode bloquear ICMP ou estar fora)"
    }

    # Etapa 3: Resolução DNS
    $dnsStr = if ($netResult.DNSServers.Count -gt 0) { $netResult.DNSServers -join ", " } else { "Nenhum" }
    try {
        $resolved = Resolve-DnsName -Name $TargetHost -Type A -ErrorAction Stop | Where-Object { $_.IPAddress } | Select-Object -First 1
        if ($resolved) {
            $netResult.DNSResolveOk = $true
            Write-StatusLine "OK" "3. Resolução DNS" "$TargetHost resolvido para $($resolved.IPAddress) (DNS: $dnsStr)"
        } else {
            Write-StatusLine "CRITICO" "3. Resolução DNS" "Nenhum registro A retornado para $TargetHost (DNS: $dnsStr)"
        }
    } catch {
        $netResult.DNSResolveOk = $false
        Write-StatusLine "CRITICO" "3. Resolução DNS" "Falha ao resolver $TargetHost usando DNS ($dnsStr)"
    }

    # Etapa 4: Conexão HTTPS
    if ($netResult.DNSResolveOk) {
        try {
            $resp = Invoke-WebRequest -Uri "https://$TargetHost" -Method Head -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
            $netResult.HttpsOk = $true
            Write-StatusLine "OK" "4. Conexão HTTPS" "https://$TargetHost acessível (HTTP $($resp.StatusCode))"
        } catch {
            if ($_.Exception.Response) {
                $code = [int]$_.Exception.Response.StatusCode
                $netResult.HttpsOk = $true
                Write-StatusLine "OK" "4. Conexão HTTPS" "https://$TargetHost respondeu (HTTP $code)"
            } else {
                $netResult.HttpsOk = $false
                Write-StatusLine "CRITICO" "4. Conexão HTTPS" "Falha na conexão HTTPS com $TargetHost ($($_.Exception.Message))"
            }
        }
    } else {
        Write-StatusLine "INFO" "4. Conexão HTTPS" "Teste HTTPS pulado porque o DNS não resolveu o destino"
    }

    # Conclusão diagnóstica acionável
    if ($netResult.GatewayPingOk -and -not $netResult.DNSResolveOk) {
        $netResult.Diagnostico = "Gateway responde, mas o DNS configurado ($dnsStr) não resolveu o endereço de teste ($TargetHost). Confira o DNS do adaptador antes de resetar a rede."
    } elseif (-not $netResult.GatewayPingOk -and -not $netResult.DNSResolveOk) {
        $netResult.Diagnostico = "Sem resposta do gateway ($($netResult.Gateway)) e falha no DNS. Verifique conexão física/Wi-Fi, VLAN ou considere resetar a rede."
    } elseif ($netResult.DNSResolveOk -and -not $netResult.HttpsOk) {
        $netResult.Diagnostico = "DNS resolveu $TargetHost, mas a conexão HTTPS falhou. Verifique proxy, firewall, data/hora do sistema ou bloqueio na porta 443."
    } elseif (-not $netResult.GatewayPingOk) {
        $netResult.Diagnostico = "DNS e HTTPS funcionaram para $TargetHost. O gateway $($netResult.Gateway) não respondeu ao ping e pode estar bloqueando ICMP."
    } else {
        $netResult.Diagnostico = "Rede operacional até https://$TargetHost (IP, Gateway, DNS e HTTPS OK)."
    }

    Write-Host "`n[Parecer de Rede]: $($netResult.Diagnostico)" -ForegroundColor Yellow
    if ($Script:LastDiagnosticReport) { $Script:LastDiagnosticReport.Rede = $netResult }
    return $netResult
}

function New-SsgticTicketSummary {
    if (-not $Script:LastDiagnosticReport) {
        Invoke-SsgticDiagnostic -Quiet | Out-Null
    }
    $r = $Script:LastDiagnosticReport

    $anonAnswer = Read-Host "`nOmitir usuário, nome da máquina e serial no resumo? [S/N]"
    $anon = ($anonAnswer -match '^[SsYy]')

    $evidencias = @()
    $proximosPassos = @()

    # Espaço em disco
    foreach ($v in $r.Volumes) {
        if ($v.LivreGB -lt 10 -or $v.LivrePct -lt 10) {
            $evidencias += "$($v.Unidade) com $($v.LivreGB) GB livres ($($v.LivrePct)%)."
            $proximosPassos += "liberar espaço em $($v.Unidade)"
        }
    }

    # Reinícios & BSOD
    if (-not $r.Reinicios.ConsultaEventosOk) {
        $evidencias += "Não foi possível consultar eventos de reinício."
    } elseif ($r.Reinicios.KernelPower41Count -gt 0) {
        $evidencias += "$($r.Reinicios.KernelPower41Count) evento(s) Kernel-Power 41 em 14 dias."
        $proximosPassos += "confirmar quando os reinícios começaram e checar energia/bateria/drivers"
    } elseif ($r.Reinicios.Unexpected6008Count -gt 0) {
        $evidencias += "$($r.Reinicios.Unexpected6008Count) desligamento(s) inesperado(s) em 14 dias."
    }

    if ($r.Reinicios.MinidumpCount -gt 0) {
        $evidencias += "$($r.Reinicios.MinidumpCount) Minidump(s) de Tela Azul encontrado(s)."
        $proximosPassos += "analisar Minidumps e atualizar drivers críticos"
    }

    # Bateria
    if ($r.Bateria.Presente -and $null -ne $r.Bateria.SaudePct -and $r.Bateria.SaudePct -lt 60) {
        $evidencias += "Bateria com $($r.Bateria.SaudePct)% da capacidade original."
        $proximosPassos += "avaliar substituição da bateria"
    }

    # Discos físicos
    foreach ($d in $r.Discos) {
        if ($d.Health -ne "Healthy" -or ($null -ne $d.ReadErrors -and $d.ReadErrors -gt 0)) {
            $evidencias += "Disco $($d.Nome) com alerta SMART ($($d.Health))."
            $proximosPassos += "fazer backup imediato e testar/substituir disco"
        }
    }

    # Drivers
    if ($null -ne $r.DriversComErro -and $r.DriversComErro.Count -gt 0) {
        $evidencias += "$($r.DriversComErro.Count) dispositivo(s) com erro no Gerenciador."
        $proximosPassos += "reinstalar driver dos dispositivos com falha"
    }

    # Reinício pendente
    if ($r.ReinicioPendente -eq $true) {
        $evidencias += "Reinício pendente detectado."
        $proximosPassos += "reiniciar o equipamento antes de novos testes"
    } elseif ($r.ReinicioPendente -eq $false) {
        $evidencias += "Sem reinício pendente detectado."
    }

    # Rede (se já executada)
    if ($r.Rede -and $r.Rede.Diagnostico) {
        $evidencias += "Rede: $($r.Rede.Diagnostico)"
    }

    if ($evidencias.Count -eq 0) {
        $evidencias += "Nenhuma anomalia crítica detectada no Raio-X."
    }
    if ($proximosPassos.Count -eq 0) {
        $proximosPassos += "validar sintomas diretamente com o usuário"
    }

    $header = if ($anon) {
        "[SSGTIC Raio-X v$($r.Versao) | $($r.Timestamp)]"
    } else {
        "[SSGTIC Raio-X v$($r.Versao) | Máquina: $($r.Hostname) | Usuário: $($r.Usuario) | S/N: $($r.Sistema.Serial)]"
    }

    $summary = "$header`n" +
               "Evidências: " + ($evidencias -join " ") + "`n" +
               "Próximo passo: " + (($proximosPassos | Select-Object -Unique) -join "; ") + "."

    Write-SsgticTicketSummary -Summary $summary
    Write-SsgticLog "Resumo de chamado gerado (anonimizado=$anon)"
}

function Write-SsgticTicketSummary {
    param([string]$Summary)

    Write-Host "`n--- RESUMO PARA CHAMADO ---" -ForegroundColor Cyan
    Write-Host $Summary -ForegroundColor White
    Write-Host "---------------------------" -ForegroundColor Cyan

    try {
        Set-Clipboard -Value $Summary -ErrorAction Stop
        Write-Host "Resumo copiado para a área de transferência (Ctrl+V no chamado)!" -ForegroundColor Green
    } catch {
        Write-Host "Não foi possível copiar automaticamente; selecione e copie o texto acima." -ForegroundColor Yellow
    }
}

function Show-DiagnosticDetails {
    if (-not $Script:LastDiagnosticReport) {
        Invoke-SsgticDiagnostic -Quiet | Out-Null
    }
    $r = $Script:LastDiagnosticReport
    Write-Host "`n--- DETALHES DO DIAGNÓSTICO ---" -ForegroundColor Cyan

    if ($r.Reinicios.KernelPower41Count -gt 0) {
        Write-Host "`n[Kernel-Power 41 - Últimas ocorrências]:" -ForegroundColor Yellow
        $r.Reinicios.KernelPower41Dates | ForEach-Object { Write-Host "  - $_" }
    }

    if ($r.DriversComErro -and $r.DriversComErro.Count -gt 0) {
        Write-Host "`n[Dispositivos com erro no Gerenciador]:" -ForegroundColor Yellow
        $r.DriversComErro | Format-Table -AutoSize
    }

    if ($r.ErrosApps -and $r.ErrosApps.Count -gt 0) {
        Write-Host "`n[Últimas falhas de aplicativos]:" -ForegroundColor Yellow
        $r.ErrosApps | Select-Object -First 5 | ForEach-Object {
            Write-Host "  [$($_.Hora)] (ID $($_.Id)) $($_.Msg)"
        }
    }
    Pause
}

function Export-SsgticReport {
    if (-not $Script:LastDiagnosticReport) {
        Invoke-SsgticDiagnostic -Quiet | Out-Null
    }
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $jsonPath = Join-Path $Script:LogDir "diagnostico_$($env:COMPUTERNAME)_$stamp.json"
    $Script:LastDiagnosticReport | ConvertTo-Json -Depth 5 | Out-File -FilePath $jsonPath -Encoding UTF8
    Write-SsgticLog "Relatório exportado para $jsonPath"
    Write-Host "`nRelatório JSON salvo em: $jsonPath" -ForegroundColor Green
}

# --- END: src/01-Diagnostico.ps1 ---

# --- BEGIN: src/02-Limpeza.ps1 ---
function Get-FolderSizeBytes {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return 0 }
    try {
        $sum = (Get-ChildItem -Path $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0 }
        return [int64]$sum
    } catch {
        return 0
    }
}

function Clear-FolderWithReport {
    param(
        [string]$Label,
        [string]$Path
    )

    if (-not (Test-Path $Path)) {
        Write-StatusLine "INFO" $Label "Pasta não encontrada ($Path)"
        return [pscustomobject]@{ Before = 0; Recovered = 0; Failed = 0 }
    }

    $beforeBytes = Get-FolderSizeBytes -Path $Path
    $failedCount = 0

    $items = Get-ChildItem -Path $Path -Force -ErrorAction SilentlyContinue
    foreach ($item in $items) {
        try {
            Remove-Item -Path $item.FullName -Recurse -Force -ErrorAction Stop
        } catch {
            $failedCount++
        }
    }

    $afterBytes = Get-FolderSizeBytes -Path $Path
    $recoveredBytes = [math]::Max(0, $beforeBytes - $afterBytes)
    $beforeMB = [math]::Round($beforeBytes / 1MB, 1)
    $recMB    = [math]::Round($recoveredBytes / 1MB, 1)

    if ($failedCount -gt 0) {
        Write-StatusLine "ATENCAO" $Label "Estimado: $beforeMB MB | Recuperado: $recMB MB | $failedCount item(ns) em uso/bloqueado(s)"
    } else {
        Write-StatusLine "OK" $Label "Estimado: $beforeMB MB | Recuperado: $recMB MB | Sem falhas"
    }

    return [pscustomobject]@{ Before = $beforeBytes; Recovered = $recoveredBytes; Failed = $failedCount }
}

function Invoke-SsgticCleanup {
    Write-Host "`n=== LIMPEZA COM PRÉVIA E RESULTADO REAL ===" -ForegroundColor Cyan
    Write-SsgticLog "Calculando prévia de limpeza"

    $userTempEst = [math]::Round((Get-FolderSizeBytes -Path $env:TEMP) / 1MB, 1)
    $winTempEst  = [math]::Round((Get-FolderSizeBytes -Path "C:\Windows\Temp") / 1MB, 1)
    $wuPath      = "C:\Windows\SoftwareDistribution\Download"
    $wuEst       = [math]::Round((Get-FolderSizeBytes -Path $wuPath) / 1MB, 1)

    Write-Host "Prévia estimada:" -ForegroundColor White
    Write-Host "  - Temp do Usuário ($env:TEMP) : $userTempEst MB" -ForegroundColor Gray
    Write-Host "  - Temp do Windows (C:\Windows\Temp) : $winTempEst MB" -ForegroundColor Gray
    Write-Host "  - Cache Windows Update : $wuEst MB" -ForegroundColor Gray

    $confirmTemp = Read-Host "`nLimpar pastas Temp (Usuário + Windows)? [S/N]"
    $confirmWU   = Read-Host "Limpar cache do Windows Update (requer Admin)? [S/N]"
    $confirmBin  = Read-Host "Esvaziar Lixeira? [S/N]"

    $totalRecovered = [int64]0
    $totalFailed    = 0

    if ($confirmTemp -match '^[SsYy]') {
        $r1 = Clear-FolderWithReport -Label "Temp Usuário" -Path $env:TEMP
        $r2 = Clear-FolderWithReport -Label "Temp Windows" -Path "C:\Windows\Temp"
        $totalRecovered += ($r1.Recovered + $r2.Recovered)
        $totalFailed    += ($r1.Failed + $r2.Failed)
    }

    if ($confirmWU -match '^[SsYy]') {
        if (-not (Test-IsAdmin)) {
            Write-StatusLine "ATENCAO" "Windows Update" "Não executado: requer privilégios de Administrador"
            $totalFailed++
        } else {
            $serviceStopped = $false
            try {
                Stop-Service -Name wuauserv -Force -ErrorAction Stop
                $serviceStopped = $true
                $r3 = Clear-FolderWithReport -Label "Cache WinUpdate" -Path $wuPath
                $totalRecovered += $r3.Recovered
                $totalFailed    += $r3.Failed
            } catch {
                $stage = if ($serviceStopped) { "limpar o cache" } else { "parar o serviço wuauserv" }
                Write-StatusLine "CRITICO" "Windows Update" "Falha ao ${stage}: $($_.Exception.Message)"
                $totalFailed++
            } finally {
                if ($serviceStopped) {
                    try {
                        Start-Service -Name wuauserv -ErrorAction Stop
                        $service = Get-Service -Name wuauserv -ErrorAction Stop
                        if ($service.Status -ne 'Running') {
                            throw "Estado após a tentativa de iniciar: $($service.Status)."
                        }
                        Write-StatusLine "OK" "Windows Update" "Serviço wuauserv em execução"
                    } catch {
                        Write-StatusLine "CRITICO" "Windows Update" "Falha ao iniciar ou confirmar o serviço wuauserv: $($_.Exception.Message)"
                        $totalFailed++
                    }
                }
            }
        }
    }

    if ($confirmBin -match '^[SsYy]') {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            Write-StatusLine "OK" "Lixeira" "Lixeira esvaziada com sucesso"
        } catch {
            Write-StatusLine "ATENCAO" "Lixeira" "Falha ou cancelamento ao esvaziar Lixeira: $($_.Exception.Message)"
            $totalFailed++
        }
    }

    $totalMB = [math]::Round($totalRecovered / 1MB, 1)
    Write-Host "`nResumo da Limpeza: $totalMB MB recuperados (pastas medidas) | Ocorrências/falhas: $totalFailed" -ForegroundColor Cyan
    Write-SsgticLog "Limpeza concluída: $totalMB MB recuperados, $totalFailed falhas"
}

# --- END: src/02-Limpeza.ps1 ---

# --- BEGIN: src/03-Correcoes.ps1 ---
function Invoke-SsgticFixes {
    Write-Host "`n=== CORREÇÕES AUTOMÁTICAS - SSGTIC ===" -ForegroundColor Cyan
    Write-Host "1. Diagnóstico de Rede por etapas (recomendado antes de resetar)"
    Write-Host "2. Resetar Rede (FlushDNS + Winsock + IP) [Requer Admin]"
    Write-Host "3. Reparar Imagem e Arquivos do Windows (DISM + SFC /scannow) [Requer Admin]"
    Write-Host "4. Resetar Spooler de Impressão [Requer Admin]"
    Write-Host "5. Sincronizar Hora (w32tm /resync) + GPUpdate [Requer Admin]"
    Write-Host "6. Resetar componentes do Windows Update [Requer Admin]"
    Write-Host "7. Reiniciar Explorer e reconstruir cache de ícones"
    Write-Host "8. Verificar disco C: (chkdsk somente leitura) [Requer Admin]"
    Write-Host "0. Voltar"
    $op = Read-Host "`nEscolha uma opção"

    if ($op -in @("2", "3", "4", "5", "6", "8") -and -not (Test-IsAdmin)) {
        Write-Host "`n[ERRO] Esta correção exige PowerShell como Administrador." -ForegroundColor Red
        return
    }

    switch ($op) {
        "1" { Invoke-SsgticNetworkDiagnostic | Out-Null }
        "2" {
            if (-not (Confirm-SsgticAction "Isso reseta Winsock/IP e exige reinício. Continuar?")) { return }
            $result = Invoke-SsgticNetworkRepair -Mode Reset
            if ($result.ReinicioRecomendado) {
                Write-Host "Reinicie o computador e repita o diagnóstico para confirmar o resultado." -ForegroundColor Yellow
            }
        }
        "3" {
            Write-SsgticLog "Executando DISM RestoreHealth e SFC /scannow"
            Write-Host "Executando DISM /Online /Cleanup-Image /RestoreHealth..." -ForegroundColor Yellow
            DISM.exe /Online /Cleanup-Image /RestoreHealth
            Write-Host "`nExecutando sfc /scannow..." -ForegroundColor Yellow
            sfc.exe /scannow
        }
        "4" {
            if (-not (Confirm-SsgticAction "Isso apaga todos os trabalhos na fila de impressão. Continuar?")) { return }
            Write-SsgticLog "Resetando spooler de impressão"
            Stop-Service -Name Spooler -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "C:\Windows\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
            Start-Service -Name Spooler -ErrorAction SilentlyContinue
            $svc = Get-Service -Name Spooler -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq 'Running') {
                Write-Host "Spooler de impressão reiniciado e fila limpa." -ForegroundColor Green
            } else {
                Write-Host "[ATENÇÃO] Spooler não está em execução após o reset." -ForegroundColor Yellow
            }
        }
        "5" {
            Write-SsgticLog "Sincronizando hora e aplicando GPO"
            Start-Service -Name w32time -ErrorAction SilentlyContinue
            w32tm /resync /force
            gpupdate /force
        }
        "6" {
            if (-not (Confirm-SsgticAction "Isso para serviços de atualização e renomeia SoftwareDistribution/catroot2. Continuar?")) { return }
            Write-SsgticLog "Resetando componentes do Windows Update"
            $svcs = "wuauserv", "bits", "cryptsvc", "msiserver"
            foreach ($s in $svcs) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
            $stamp = Get-Date -Format "yyyyMMddHHmmss"
            foreach ($p in @("C:\Windows\SoftwareDistribution", "C:\Windows\System32\catroot2")) {
                if (Test-Path $p) {
                    try {
                        Rename-Item -Path $p -NewName "$(Split-Path $p -Leaf).bak_$stamp" -ErrorAction Stop
                        Write-StatusLine "OK" "Renomeado" $p
                    } catch {
                        Write-StatusLine "ATENCAO" "Falha ao renomear" "$p ($($_.Exception.Message))"
                    }
                }
            }
            foreach ($s in $svcs) { Start-Service -Name $s -ErrorAction SilentlyContinue }
            Write-Host "Componentes do Windows Update redefinidos. Procure atualizações novamente." -ForegroundColor Green
        }
        "7" {
            Write-SsgticLog "Reiniciando Explorer e cache de ícones"
            Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:LOCALAPPDATA\IconCache.db" -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "$env:LOCALAPPDATA\Microsoft\Windows\Explorer\iconcache*" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
            if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
            Write-Host "Explorer reiniciado e cache de ícones removido." -ForegroundColor Green
        }
        "8" {
            Write-SsgticLog "Executando chkdsk C: (somente leitura)"
            chkdsk C:
            Write-Host "`nSe houver erros, agende o reparo manualmente: chkdsk C: /f /r (exige reinício)." -ForegroundColor Yellow
        }
        "0" { return }
        default { Write-Host "Opção inválida." -ForegroundColor Red }
    }
}

function Invoke-SsgticNetworkCommand {
    param([string]$File, [string[]]$Arguments)

    $command = Get-Command -Name $File -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $process = Start-Process -FilePath $command.Source -ArgumentList $Arguments -NoNewWindow -Wait -PassThru -ErrorAction Stop
    return $process.ExitCode
}

function Invoke-SsgticNetworkRepair {
    param([ValidateSet('Dns', 'Reset')][string]$Mode)

    $steps = @(@{ Label = 'Limpeza do cache DNS'; File = 'ipconfig.exe'; Arguments = @('/flushdns') })
    if ($Mode -eq 'Reset') {
        $steps += @{ Label = 'Reset Winsock'; File = 'netsh.exe'; Arguments = @('winsock', 'reset'); Restart = $true }
        $steps += @{ Label = 'Reset TCP/IP'; File = 'netsh.exe'; Arguments = @('int', 'ip', 'reset'); Restart = $true }
    }

    $details = foreach ($step in $steps) {
        $restart = $false
        try {
            $code = Invoke-SsgticNetworkCommand -File $step.File -Arguments $step.Arguments
            if ($null -eq $code) { throw 'O processo não retornou código de saída.' }
            $restart = [bool]$step.Restart
            $ok = ($code -eq 0)
            $message = if ($ok) { "Concluído (código $code)" } else { "Falhou (código $code)" }
        } catch {
            $ok = $false
            $message = "Falhou ($($_.Exception.Message))"
        }
        $status = if ($ok) { 'OK' } else { 'ATENCAO' }
        Write-StatusLine $status $step.Label $message
        Write-SsgticLog "$($step.Label): $message"
        [pscustomobject]@{ Mensagem = "$($step.Label): $message"; ReinicioRecomendado = $restart }
    }
    [pscustomobject]@{
        Detalhes = @($details | ForEach-Object { $_.Mensagem })
        ReinicioRecomendado = [bool]($details | Where-Object { $_.ReinicioRecomendado })
    }
}

# --- END: src/03-Correcoes.ps1 ---

# --- BEGIN: src/04-Ferramentas.ps1 ---
function Show-SsgticInventory {
    Write-Host "`n=== INVENTÁRIO DE HARDWARE E REDE ===" -ForegroundColor Cyan
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        Write-StatusLine "INFO" "CPU" "$($cpu.Name.Trim()) ($($cpu.NumberOfCores) núcleos / $($cpu.NumberOfLogicalProcessors) threads)"
    } catch { Write-StatusLine "ATENCAO" "CPU" "Não foi possível verificar" }

    try {
        $mods = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        $desc = ($mods | ForEach-Object { "$([math]::Round($_.Capacity / 1GB))GB@$($_.Speed)MHz" }) -join " + "
        Write-StatusLine "INFO" "Memória RAM" "$($mods.Count) módulo(s): $desc"
    } catch { Write-StatusLine "ATENCAO" "Memória RAM" "Não foi possível verificar" }

    try {
        $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
        foreach ($g in $gpus) { Write-StatusLine "INFO" "Vídeo" "$($g.Name) (driver $($g.DriverVersion))" }
    } catch { Write-StatusLine "ATENCAO" "Vídeo" "Não foi possível verificar" }

    try {
        $bios = Get-CimInstance Win32_BIOS -ErrorAction Stop
        Write-StatusLine "INFO" "BIOS" "$($bios.Manufacturer) $($bios.SMBIOSBIOSVersion)"
    } catch { Write-StatusLine "ATENCAO" "BIOS" "Não foi possível verificar" }

    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $dom = if ($cs.PartOfDomain) { "Domínio: $($cs.Domain)" } else { "Workgroup: $($cs.Domain)" }
        Write-StatusLine "INFO" "Ingresso" $dom
    } catch { Write-StatusLine "ATENCAO" "Ingresso" "Não foi possível verificar" }

    try {
        $nics = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
        foreach ($n in $nics) {
            $ip = (Get-NetIPAddress -InterfaceIndex $n.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1).IPAddress
            Write-StatusLine "INFO" "Rede ($($n.Name))" "IP: $ip | MAC: $($n.MacAddress) | $($n.LinkSpeed)"
        }
        if ($nics.Count -eq 0) { Write-StatusLine "ATENCAO" "Rede" "Nenhum adaptador físico ativo" }
    } catch { Write-StatusLine "ATENCAO" "Rede" "Não foi possível verificar adaptadores" }
    Write-SsgticLog "Inventário exibido"
}

function Show-SsgticSecurity {
    Write-Host "`n=== SEGURANÇA E ATUALIZAÇÕES ===" -ForegroundColor Cyan

    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $st = if ($mp.RealTimeProtectionEnabled) { "OK" } else { "CRITICO" }
        Write-StatusLine $st "Defender (tempo real)" "Ativo: $($mp.RealTimeProtectionEnabled) | Assinaturas: $($mp.AntivirusSignatureLastUpdated)"
        if ($mp.AntivirusSignatureAge -gt 7) {
            Write-StatusLine "ATENCAO" "Assinaturas" "Desatualizadas há $($mp.AntivirusSignatureAge) dia(s)"
        }
    } catch {
        Write-StatusLine "ATENCAO" "Defender" "Não foi possível verificar (outro antivírus ou sem permissão)"
    }

    try {
        $av = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)
        if ($av.Count -gt 0) { Write-StatusLine "INFO" "Antivírus registrados" (($av | ForEach-Object { $_.displayName }) -join "; ") }
    } catch {}

    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction Stop)
        foreach ($p in $fw) {
            $st = if ($p.Enabled) { "OK" } else { "ATENCAO" }
            Write-StatusLine $st "Firewall ($($p.Name))" $(if ($p.Enabled) { "Ativo" } else { "DESATIVADO" })
        }
    } catch { Write-StatusLine "ATENCAO" "Firewall" "Não foi possível verificar" }

    try {
        $bl = @(Get-BitLockerVolume -ErrorAction Stop)
        foreach ($v in $bl) {
            $st = if ($v.ProtectionStatus -eq 'On') { "OK" } else { "ATENCAO" }
            Write-StatusLine $st "BitLocker ($($v.MountPoint))" "Proteção: $($v.ProtectionStatus) | $($v.VolumeStatus)"
        }
    } catch { Write-StatusLine "INFO" "BitLocker" "Não foi possível verificar (requer Admin ou edição sem suporte)" }

    try {
        $tpm = Get-Tpm -ErrorAction Stop
        $st = if ($tpm.TpmPresent -and $tpm.TpmReady) { "OK" } else { "ATENCAO" }
        Write-StatusLine $st "TPM" "Presente: $($tpm.TpmPresent) | Pronto: $($tpm.TpmReady)"
    } catch { Write-StatusLine "INFO" "TPM" "Não foi possível verificar" }

    try {
        $hf = @(Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending)
        if ($hf.Count -gt 0) {
            $days = [int]((Get-Date) - $hf[0].InstalledOn).TotalDays
            $st = if ($days -gt 60) { "ATENCAO" } else { "OK" }
            Write-StatusLine $st "Última atualização" "$($hf[0].HotFixID) em $($hf[0].InstalledOn.ToString('dd/MM/yyyy')) ($days dia(s) atrás)"
        } else {
            Write-StatusLine "INFO" "Última atualização" "Nenhum hotfix retornado"
        }
    } catch { Write-StatusLine "ATENCAO" "Atualizações" "Não foi possível verificar hotfixes" }
    Write-SsgticLog "Verificação de segurança exibida"
}

function Show-SsgticTopProcesses {
    Write-Host "`n=== TOP PROCESSOS ===" -ForegroundColor Cyan
    Write-Host "`n[Maior uso de memória]" -ForegroundColor Yellow
    Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 8 |
        Select-Object Name, Id, @{n='RAM_MB'; e={[math]::Round($_.WorkingSet64 / 1MB, 0)}} | Format-Table -AutoSize
    Write-Host "[Maior tempo de CPU acumulado]" -ForegroundColor Yellow
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.CPU } | Sort-Object CPU -Descending | Select-Object -First 8 |
        Select-Object Name, Id, @{n='CPU_s'; e={[math]::Round($_.CPU, 0)}} | Format-Table -AutoSize
}

function Show-SsgticStartup {
    Write-Host "`n=== PROGRAMAS NA INICIALIZAÇÃO ===" -ForegroundColor Cyan
    try {
        Get-CimInstance Win32_StartupCommand -ErrorAction Stop |
            Select-Object Name, Location, Command | Format-Table -AutoSize -Wrap
    } catch { Write-StatusLine "ATENCAO" "Inicialização" "Não foi possível verificar" }
}

function Show-SsgticPrinters {
    Write-Host "`n=== IMPRESSORAS E FILAS ===" -ForegroundColor Cyan
    try {
        $printers = @(Get-Printer -ErrorAction Stop)
        foreach ($p in $printers) {
            $jobs = @(Get-PrintJob -PrinterName $p.Name -ErrorAction SilentlyContinue)
            $st = if ($p.PrinterStatus -eq 'Normal' -and $jobs.Count -eq 0) { "OK" } else { "ATENCAO" }
            Write-StatusLine $st $p.Name "Status: $($p.PrinterStatus) | Porta: $($p.PortName) | Fila: $($jobs.Count) trabalho(s)"
        }
        if ($printers.Count -eq 0) { Write-StatusLine "INFO" "Impressoras" "Nenhuma impressora instalada" }
    } catch { Write-StatusLine "ATENCAO" "Impressoras" "Não foi possível verificar (Spooler parado?)" }
}

function Test-SsgticPort {
    Write-Host "`n=== TESTE DE PORTA TCP ===" -ForegroundColor Cyan
    $target = Read-Host "Host ou IP"
    if ([string]::IsNullOrWhiteSpace($target)) { return }
    $port = Read-Host "Porta (ex.: 443, 3389, 445)"
    if ($port -notmatch '^\d{1,5}$' -or [int]$port -lt 1 -or [int]$port -gt 65535) {
        Write-Host "Porta inválida." -ForegroundColor Red
        return
    }
    $target = $target.Trim()
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($target, [int]$port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(4000, $false) -and $client.Connected) {
            $client.EndConnect($iar)
            Write-StatusLine "OK" "${target}:$port" "Porta aberta (conexão estabelecida)"
        } else {
            Write-StatusLine "CRITICO" "${target}:$port" "Sem resposta em 4s (fechada, filtrada ou host inacessível)"
        }
    } catch {
        Write-StatusLine "CRITICO" "${target}:$port" "Falha: $($_.Exception.Message)"
    } finally {
        $client.Close()
    }
    Write-SsgticLog "Teste de porta ${target}:$port"
}

function Show-SsgticWifi {
    Write-Host "`n=== WI-FI ===" -ForegroundColor Cyan
    $out = netsh wlan show interfaces 2>&1
    if ($LASTEXITCODE -ne 0 -or -not $out) {
        Write-StatusLine "INFO" "Wi-Fi" "Sem adaptador Wi-Fi ou serviço WLAN parado"
        return
    }
    $out | Select-String -Pattern '^\s*(Name|Nome|SSID|State|Estado|Signal|Sinal|Radio type|Tipo de rádio|Channel|Canal|Receive rate|Taxa de recep)' | ForEach-Object { Write-Host $_.Line.TrimEnd() }
}

function Show-SsgticEventHistory {
    Write-Host "`n=== ERROS CRÍTICOS DO SISTEMA (últimos 3 dias) ===" -ForegroundColor Cyan
    $r = Get-SsgticEvents @{LogName='System'; Level=1,2; StartTime=(Get-Date).AddDays(-3)}
    if (-not $r.Ok) { Write-StatusLine "ATENCAO" "Eventos" "Não foi possível ler o log System"; return }
    if ($r.Events.Count -eq 0) { Write-StatusLine "OK" "Eventos" "Nenhum erro crítico no período"; return }
    $r.Events | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 10 |
        Select-Object Count, @{n='Origem/ID'; e={$_.Name}}, @{n='Último'; e={$_.Group[0].TimeCreated.ToString('dd/MM HH:mm')}} | Format-Table -AutoSize
}

function Export-SsgticHtmlReport {
    if (-not $Script:LastDiagnosticReport) { Invoke-SsgticDiagnostic -Quiet | Out-Null }
    $r = $Script:LastDiagnosticReport
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $rows = New-Object System.Text.StringBuilder
    $add = { param($k, $v) [void]$rows.AppendLine("<tr><th>$(& $enc $k)</th><td>$(& $enc $v)</td></tr>") }
    & $add "Máquina" $r.Hostname
    & $add "Usuário" $r.Usuario
    & $add "Data" $r.Timestamp
    & $add "Sistema" $r.Sistema.OS
    & $add "Modelo / Serial" "$($r.Sistema.Modelo) / $($r.Sistema.Serial)"
    & $add "RAM / Uptime" "$($r.Sistema.RAM_GB) GB / $($r.Sistema.Uptime)"
    foreach ($v in $r.Volumes) { & $add "Volume $($v.Unidade)" "$($v.LivreGB) GB livres de $($v.TotalGB) GB ($($v.LivrePct)%)" }
    foreach ($d in $r.Discos) { & $add "Disco $($d.Nome)" "$($d.Health) | $($d.SizeGB) GB | Temp: $($d.TempC) | Erros: $($d.ReadErrors)" }
    & $add "Kernel-Power 41 (14d)" $r.Reinicios.KernelPower41Count
    & $add "Minidumps" $r.Reinicios.MinidumpCount
    & $add "Bateria (saúde)" $(if ($r.Bateria.Presente) { "$($r.Bateria.SaudePct)%" } else { "N/A" })
    & $add "Reinício pendente" $r.ReinicioPendente
    & $add "Dispositivos com erro" $(if ($null -eq $r.DriversComErro) { "Não verificado" } else { $r.DriversComErro.Count })
    if ($r.Rede) { & $add "Rede" $r.Rede.Diagnostico }

    $html = "<!DOCTYPE html><html lang='pt-BR'><head><meta charset='utf-8'><title>SSGTIC - $(& $enc $r.Hostname)</title>" +
            "<style>body{font-family:Segoe UI,Arial,sans-serif;margin:24px}table{border-collapse:collapse}th,td{border:1px solid #ccc;padding:6px 10px;text-align:left}th{background:#f0f4f8}</style></head><body>" +
            "<h2>SSGTIC Raio-X v$($r.Versao)</h2><table>$($rows.ToString())</table></body></html>"
    $path = Join-Path $Script:LogDir "relatorio_$($env:COMPUTERNAME)_$(Get-Date -Format 'yyyyMMdd_HHmmss').html"
    $html | Out-File -FilePath $path -Encoding UTF8
    Write-SsgticLog "Relatório HTML: $path"
    Write-Host "Relatório HTML salvo em: $path" -ForegroundColor Green
    Start-Process $path
}

function Invoke-SsgticTools {
    while ($true) {
        Write-Host "`n=== FERRAMENTAS ADICIONAIS ===" -ForegroundColor Cyan
        Write-Host "1. Inventário de hardware e rede"
        Write-Host "2. Segurança (Defender, Firewall, BitLocker, TPM, atualizações)"
        Write-Host "3. Top processos (RAM / CPU)"
        Write-Host "4. Programas na inicialização"
        Write-Host "5. Impressoras e filas"
        Write-Host "6. Teste de porta TCP"
        Write-Host "7. Status do Wi-Fi"
        Write-Host "8. Erros críticos recentes do sistema"
        Write-Host "9. Exportar relatório HTML"
        Write-Host "0. Voltar"
        $op = Read-Host "`nEscolha uma opção"
        switch ($op) {
            "1" { Show-SsgticInventory; Pause }
            "2" { Show-SsgticSecurity; Pause }
            "3" { Show-SsgticTopProcesses; Pause }
            "4" { Show-SsgticStartup; Pause }
            "5" { Show-SsgticPrinters; Pause }
            "6" { Test-SsgticPort; Pause }
            "7" { Show-SsgticWifi; Pause }
            "8" { Show-SsgticEventHistory; Pause }
            "9" { Export-SsgticHtmlReport; Pause }
            "0" { return }
            default { Write-Host "Opção inválida." -ForegroundColor Red }
        }
    }
}

# --- END: src/04-Ferramentas.ps1 ---

# --- BEGIN: src/05-Atendimento.ps1 ---
function Write-SsgticSupportSummary {
    param(
        [string]$Case,
        [string]$Before,
        [string]$Action,
        [string]$After,
        [string]$NextStep
    )

    $summary = @(
        "[SSGTIC v$Script:SsgticVersion | $Case | $(Get-Date -Format 'dd/MM/yyyy HH:mm')]"
        "Diagnóstico inicial: $Before"
        "Ação: $Action"
        "Reteste: $After"
        "Próximo passo: $NextStep"
    ) -join "`n"
    Write-SsgticTicketSummary -Summary $summary
    Write-SsgticLog "Resumo de atendimento gerado: $Case"
}

function Invoke-SsgticNetworkSupport {
    Write-Host "`n=== ATENDIMENTO GUIADO DE REDE ===" -ForegroundColor Cyan
    $before = Invoke-SsgticNetworkDiagnostic
    $action = 'Nenhuma correção aplicada.'
    $retest = 'Não executado, pois nenhuma correção foi aplicada.'
    $result = $before
    $restart = $false

    if ($before.IPv4 -and $before.Gateway -and -not ($before.DNSResolveOk -and $before.HttpsOk)) {
        if (-not (Test-IsAdmin)) {
            $action = 'Correções de rede exigem PowerShell como Administrador.'
            Write-StatusLine 'ATENCAO' 'Correção de rede' $action
        } else {
            if (-not $before.DNSResolveOk) { Write-Host '1. Limpar o cache DNS' }
            Write-Host '2. Resetar Winsock e TCP/IP (opção avançada)'
            Write-Host '0. Encerrar com diagnóstico'
            $choice = Read-Host 'Escolha uma opção'
            $mode = $null
            $prompt = $null

            if ($choice -eq '1' -and -not $before.DNSResolveOk) {
                $mode = 'Dns'
                $prompt = 'Limpar o cache do resolvedor DNS desta máquina?'
            } elseif ($choice -eq '2') {
                $mode = 'Reset'
                $prompt = 'O reset pode interromper o acesso remoto, afetar o IP fixo e exigir reinício. Confirma que tem acesso local e pode prosseguir?'
            }

            if ($mode) {
                if (Confirm-SsgticAction $prompt) {
                    $repair = Invoke-SsgticNetworkRepair -Mode $mode
                    $action = $repair.Detalhes -join ' | '
                    $restart = $repair.ReinicioRecomendado
                    Write-Host "`n--- RETESTE DE REDE ---" -ForegroundColor Cyan
                    $result = Invoke-SsgticNetworkDiagnostic -TargetHost $before.DestinoTeste -SkipTargetPrompt
                    $retest = $result.Diagnostico
                    if ($restart) { $retest = "Antes do reinício. $retest" }
                } else {
                    $action = 'Correção de rede não confirmada.'
                }
            }
        }
    }

    $nextStep = if ($restart) {
        'Agendar o reinício e repetir o teste do mesmo destino após reiniciar.'
    } elseif ($result.HttpsOk) {
        'Validar também o site ou aplicativo que apresentou o problema.'
    } elseif (-not $result.IPv4 -or -not $result.Gateway) {
        'Conferir conexão da interface e configuração de IPv4, DHCP e gateway.'
    } elseif (-not $result.DNSResolveOk) {
        'Conferir o servidor DNS configurado e testar o endereço do chamado.'
    } else {
        'Conferir proxy, firewall e data/hora. Repetir no destino do chamado.'
    }
    Write-SsgticSupportSummary -Case 'Rede' -Before $before.Diagnostico -Action $action -After $retest -NextStep $nextStep
}

function Select-SsgticSupportPrinter {
    try {
        $printers = @(Get-Printer -ErrorAction Stop | Sort-Object Name)
    } catch {
        Write-StatusLine 'ATENCAO' 'Impressoras' "Falha ao listar impressoras: $($_.Exception.Message)"
        return
    }
    if ($printers.Count -eq 0) {
        Write-StatusLine 'INFO' 'Impressoras' 'Nenhuma impressora instalada foi encontrada.'
        return
    }
    for ($i = 0; $i -lt $printers.Count; $i++) {
        Write-Host ('{0}. {1}' -f ($i + 1), $printers[$i].Name)
    }
    $answer = Read-Host 'Número da impressora do chamado [Enter para verificar só o spooler]'
    if ([string]::IsNullOrWhiteSpace($answer)) { return }

    $index = 0
    if ([int]::TryParse($answer, [ref]$index) -and $index -ge 1 -and $index -le $printers.Count) {
        return $printers[$index - 1].Name
    }
    Write-StatusLine 'ATENCAO' 'Impressora' 'Seleção inválida. Nenhuma fila foi selecionada.'
}

function Get-SsgticPrintState {
    param([string]$PrinterName)

    $result = [pscustomobject]@{
        Spooler = $null
        Impressora = $PrinterName
        FilaConsultada = $false
        Trabalhos = @()
        Diagnostico = $null
    }
    try {
        $service = Get-Service -Name Spooler -ErrorAction Stop
        $result.Spooler = [string]$service.Status
    } catch {
        $result.Diagnostico = "Falha ao consultar o spooler: $($_.Exception.Message)"
        return $result
    }

    if ($result.Spooler -ne 'Running') {
        $result.Diagnostico = "Spooler: $($result.Spooler). Fila não consultada."
    } elseif (-not $PrinterName) {
        $result.Diagnostico = 'Spooler em execução. Nenhuma fila selecionada.'
    } else {
        try {
            $printer = Get-Printer -ErrorAction Stop | Where-Object { $_.Name -eq $PrinterName } | Select-Object -First 1
            if (-not $printer) { throw 'Impressora não encontrada.' }
            $result.Trabalhos = @(Get-PrintJob -PrinterName $printer.Name -ErrorAction Stop)
            $result.FilaConsultada = $true
            $result.Diagnostico = "Spooler em execução. $($printer.Name) ($($printer.PrinterStatus)): $($result.Trabalhos.Count) trabalho(s) na fila."
        } catch {
            $result.Diagnostico = "Spooler em execução. Falha ao consultar a fila '$PrinterName': $($_.Exception.Message)"
        }
    }
    return $result
}

function Invoke-SsgticPrintRepair {
    param(
        [ValidateSet('Start', 'Restart', 'CancelJobs')][string]$Mode,
        [pscustomobject]$State
    )

    if ($Mode -eq 'CancelJobs') {
        $removed = 0
        foreach ($job in $State.Trabalhos) {
            try {
                Remove-PrintJob -PrinterName $State.Impressora -ID $job.ID -Confirm:$false -ErrorAction Stop
                $removed++
            } catch {
                Write-StatusLine 'ATENCAO' 'Fila de impressão' "Trabalho $($job.ID): $($_.Exception.Message)"
            }
        }
        $failed = $State.Trabalhos.Count - $removed
        return "Fila '$($State.Impressora)': $removed de $($State.Trabalhos.Count) trabalho(s) cancelado(s). Falhas: $failed."
    }

    $operation = if ($Mode -eq 'Start') { 'Iniciar spooler' } else { 'Reiniciar spooler' }
    try {
        if ($Mode -eq 'Start') {
            Start-Service -Name Spooler -ErrorAction Stop
        } else {
            Restart-Service -Name Spooler -ErrorAction Stop
        }
        return "${operation}: comando concluído."
    } catch {
        return "${operation}: falha ($($_.Exception.Message))."
    }
}

function Invoke-SsgticPrintSupport {
    Write-Host "`n=== ATENDIMENTO GUIADO DE IMPRESSÃO ===" -ForegroundColor Cyan
    $before = Get-SsgticPrintState
    if ($before.Spooler -eq 'Running') {
        $printer = Select-SsgticSupportPrinter
        if ($printer) { $before = Get-SsgticPrintState -PrinterName $printer }
    }
    Write-Host $before.Diagnostico

    $result = $before
    $action = 'Nenhuma correção aplicada.'
    $retest = 'Não executado, pois nenhuma correção foi aplicada.'
    $mode = $null
    $prompt = $null
    if ($before.Spooler -in @('Running', 'Stopped', 'Paused')) {
        if (-not (Test-IsAdmin)) {
            $action = 'Correções de impressão exigem PowerShell como Administrador.'
            Write-StatusLine 'ATENCAO' 'Correção de impressão' $action
        } elseif ($before.Spooler -eq 'Stopped') {
            $mode = 'Start'
            $prompt = 'Iniciar o serviço Spooler desta máquina?'
        } else {
            $canCancelJobs = $before.FilaConsultada -and $before.Trabalhos.Count -gt 0
            Write-Host '1. Reiniciar o spooler'
            if ($canCancelJobs) { Write-Host "2. Cancelar $($before.Trabalhos.Count) trabalho(s) da fila '$($before.Impressora)'" }
            Write-Host '0. Encerrar com diagnóstico'
            $choice = Read-Host 'Escolha uma opção'
            if ($choice -eq '1') {
                $mode = 'Restart'
                $prompt = 'Reiniciar o spooler pode interromper temporariamente todas as impressoras desta máquina. Continuar?'
            } elseif ($choice -eq '2' -and $canCancelJobs) {
                $mode = 'CancelJobs'
                $prompt = "Cancelar os $($before.Trabalhos.Count) trabalho(s) encontrados na fila '$($before.Impressora)'? Eles precisarão ser reenviados."
            }
        }
    }

    if ($mode) {
        if (Confirm-SsgticAction $prompt) {
            $action = Invoke-SsgticPrintRepair -Mode $mode -State $before
            Write-Host $action
            Write-Host "`n--- RETESTE DE IMPRESSÃO ---" -ForegroundColor Cyan
            $result = Get-SsgticPrintState -PrinterName $before.Impressora
            if ($mode -eq 'Start' -and $result.Spooler -eq 'Running') {
                $printer = Select-SsgticSupportPrinter
                if ($printer) { $result = Get-SsgticPrintState -PrinterName $printer }
            }
            $retest = $result.Diagnostico
            Write-Host $retest
        } else {
            $action = 'Correção de impressão não confirmada.'
        }
    }

    $nextStep = if ($result.Spooler -ne 'Running') {
        'Verificar o estado e os eventos do serviço Spooler antes de tentar imprimir.'
    } elseif ($result.Impressora -and -not $result.FilaConsultada) {
        'Conferir acesso à fila e se a impressora continua instalada.'
    } else {
        'Enviar uma página de teste na impressora afetada e confirmar a saída física.'
    }
    Write-SsgticSupportSummary -Case 'Impressão' -Before $before.Diagnostico -Action $action -After $retest -NextStep $nextStep
}

# --- END: src/05-Atendimento.ps1 ---

# --- BEGIN: src/99-Menu.ps1 ---
function Start-SsgticMenu {
    # Ao abrir, já roda o Raio-X automaticamente para o técnico ver os erros na hora
    Invoke-SsgticDiagnostic | Out-Null

    while ($true) {
        Write-Host "`n--- MENU SSGTIC TOOLKIT (v$Script:SsgticVersion) ---" -ForegroundColor Cyan
        Write-Host "R. Atendimento guiado de rede"
        Write-Host "I. Atendimento guiado de impressão"
        Write-Host "1. Rodar Raio-X / Diagnóstico novamente"
        Write-Host "2. Diagnóstico de Rede por etapas (IP, Gateway, DNS, HTTPS)"
        Write-Host "3. Copiar Resumo para Chamado (com opção de omitir identificadores)"
        Write-Host "4. Ver detalhes dos erros encontrados (Logs / Drivers / Apps)"
        Write-Host "5. Gerar Relatório Detalhado de Bateria (HTML)"
        Write-Host "6. Limpeza Segura (prévia, escolhas separadas e resultado real)"
        Write-Host "7. Correções de Sistema (Rede, SFC/DISM, Spooler, Hora)"
        Write-Host "8. Exportar Diagnóstico em JSON ($Script:LogDir)"
        Write-Host "9. Ferramentas adicionais (Inventário, Segurança, Processos, Impressoras, Portas...)"
        Write-Host "0. Sair"

        $choice = Read-Host "`nDigite a opção"
        switch ($choice) {
            "R" { Invoke-SsgticNetworkSupport; Pause }
            "I" { Invoke-SsgticPrintSupport; Pause }
            "1" { Invoke-SsgticDiagnostic | Out-Null }
            "2" { Invoke-SsgticNetworkDiagnostic | Out-Null; Pause }
            "3" { New-SsgticTicketSummary; Pause }
            "4" { Show-DiagnosticDetails }
            "5" {
                $batPath = Join-Path $Script:LogDir "battery_report_$($env:COMPUTERNAME).html"
                powercfg /batteryreport /output "$batPath"
                if (Test-Path $batPath) {
                    Write-Host "Relatório gerado em: $batPath" -ForegroundColor Green
                    Start-Process $batPath
                }
            }
            "6" { Invoke-SsgticCleanup; Pause }
            "7" { Invoke-SsgticFixes; Pause }
            "8" { Export-SsgticReport; Pause }
            "9" { Invoke-SsgticTools }
            "0" { Write-Host "Encerrando SSGTIC Toolkit." -ForegroundColor Cyan; return }
            default { Write-Host "Opção inválida." -ForegroundColor Red }
        }
    }
}

# Ponto de entrada automático quando executado via: irm ... | iex
Start-SsgticMenu

# --- END: src/99-Menu.ps1 ---

