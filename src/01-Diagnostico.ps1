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
    $evCheckOk = $true
    $kp41 = @(); $ev6008 = @(); $bsod = @()
    try {
        $kp41 = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=41; StartTime=$since} -ErrorAction Stop)
    } catch {
        if ($_.Exception.Message -notmatch "No events were found|Nenhum evento encontrado") { $evCheckOk = $false }
    }
    try {
        $ev6008 = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=6008; StartTime=$since} -ErrorAction Stop)
    } catch {
        if ($_.Exception.Message -notmatch "No events were found|Nenhum evento encontrado") { $evCheckOk = $false }
    }
    try {
        $bsod = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=1001; StartTime=$since} -ErrorAction Stop | Where-Object { $_.ProviderName -match 'BugCheck|WER' })
    } catch {
        if ($_.Exception.Message -notmatch "No events were found|Nenhum evento encontrado") { $evCheckOk = $false }
    }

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
    try {
        $appErrs = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000,1002; StartTime=$appSince} -ErrorAction Stop)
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
    } catch {
        if ($_.Exception.Message -match "No events were found|Nenhum evento encontrado") {
            $report.ErrosApps = @()
            if (-not $Quiet) { Write-StatusLine "OK" "Falhas de Apps (7d)" "Nenhuma falha crítica de aplicativo" }
        } else {
            $report.ErrosApps = $null
            if (-not $Quiet) { Write-StatusLine "ATENCAO" "Falhas de Apps (7d)" "Não foi possível verificar o log Application" }
        }
    }

    if (-not $Quiet) {
        Write-Host "===================================================================" -ForegroundColor Cyan
    }

    $Script:LastDiagnosticReport = $report
    return $report
}

function Invoke-SsgticNetworkDiagnostic {
    param(
        [string]$TargetHost = "lobbytech.com.br"
    )

    Write-Host "`n=== DIAGNÓSTICO DE REDE POR ETAPAS ===" -ForegroundColor Cyan
    $custom = Read-Host "Destino HTTPS de teste [Enter para usar: $TargetHost]"
    if (-not [string]::IsNullOrWhiteSpace($custom)) {
        $TargetHost = $custom.Trim() -replace '^https?://', '' -replace '/.*$', ''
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
        $resolved = Resolve-DnsName -Name $TargetHost -Type A -ErrorAction Stop | Select-Object -First 1
        if ($resolved) {
            $netResult.DNSResolveOk = $true
            Write-StatusLine "OK" "3. Resolução DNS" "$TargetHost resolvido para $($resolved.IPAddress) (DNS: $dnsStr)"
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

    Write-Host "`n--- RESUMO PARA CHAMADO ---" -ForegroundColor Cyan
    Write-Host $summary -ForegroundColor White
    Write-Host "---------------------------" -ForegroundColor Cyan

    try {
        Set-Clipboard -Value $summary -ErrorAction Stop
        Write-Host "Resumo copiado para a área de transferência (Ctrl+V no chamado)!" -ForegroundColor Green
    } catch {
        Write-Host "Não foi possível copiar automaticamente; selecione e copie o texto acima." -ForegroundColor Yellow
    }
    Write-SsgticLog "Resumo de chamado gerado (anonimizado=$anon)"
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
