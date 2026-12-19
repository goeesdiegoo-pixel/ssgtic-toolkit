function Invoke-SsgticDiagnostic {
    param(
        [switch]$Quiet
    )

    Write-SsgticLog "Iniciando diagnóstico completo (Raio-X)"
    $report = [ordered]@{
        Timestamp       = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        Hostname        = $env:COMPUTERNAME
        Usuario         = "$env:USERDOMAIN\$env:USERNAME"
        IsAdmin         = (Test-IsAdmin)
        Sistema         = $null
        Reinicios       = @{}
        Bateria         = @{}
        Discos          = @()
        DriversComErro  = @()
        HoraNTP         = $null
        ReinicioPendente = $false
        ErrosApps       = @()
    }

    # 1. Info Básica do Sistema
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $uptime = if ($os) { (Get-Date) - $os.LastBootUpTime } else { [TimeSpan]::Zero }

    $report.Sistema = [ordered]@{
        OS         = if ($os) { "$($os.Caption) ($($os.Version))" } else { "Desconhecido" }
        Modelo     = if ($cs) { "$($cs.Manufacturer) $($cs.Model)" } else { "Desconhecido" }
        Serial     = if ($bios) { $bios.SerialNumber } else { "N/A" }
        RAM_GB     = if ($cs) { [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) } else { 0 }
        Uptime     = "{0}d {1:D2}h {2:D2}m" -f $uptime.Days, $uptime.Hours, $uptime.Minutes
    }

    if (-not $Quiet) {
        Clear-Host
        Write-Host "================ RAIO-X / DIAGNÓSTICO - SSGTIC ================" -ForegroundColor Cyan
        Write-Host "Máquina : $($report.Hostname) | Usuário: $($report.Usuario)" -ForegroundColor White
        Write-Host "Modelo  : $($report.Sistema.Modelo) | S/N: $($report.Sistema.Serial)" -ForegroundColor Gray
        Write-Host "Sistema : $($report.Sistema.OS) | RAM: $($report.Sistema.RAM_GB) GB | Uptime: $($report.Sistema.Uptime)" -ForegroundColor Gray
        if (-not $report.IsAdmin) {
            Write-Host "AVISO   : Rodando SEM privilégios de Administrador (alguns testes podem ser limitados)." -ForegroundColor Yellow
        }
        Write-Host "---------------------------------------------------------------" -ForegroundColor DarkGray
    }

    # 2. Reinícios Inesperados (Kernel-Power 41 & 6008) + BSOD (1001) últimos 14 dias
    $since = (Get-Date).AddDays(-14)
    $kp41 = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=41; StartTime=$since} -ErrorAction SilentlyContinue)
    $ev6008 = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=6008; StartTime=$since} -ErrorAction SilentlyContinue)
    $bsod = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=1001; StartTime=$since} -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'BugCheck|WER' })
    $minidumps = @(Get-ChildItem -Path "C:\Windows\Minidump" -Filter "*.dmp" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)

    $report.Reinicios = @{
        KernelPower41Count = $kp41.Count
        KernelPower41Dates = @($kp41 | Select-Object -First 5 | ForEach-Object { $_.TimeCreated.ToString("dd/MM HH:mm") })
        Unexpected6008Count = $ev6008.Count
        BugCheckCount      = $bsod.Count
        MinidumpCount      = $minidumps.Count
        LatestMinidump     = if ($minidumps.Count -gt 0) { $minidumps[0].LastWriteTime.ToString("dd/MM/yyyy HH:mm") } else { $null }
    }

    if (-not $Quiet) {
        if ($kp41.Count -gt 0) {
            Write-StatusLine "CRITICO" "Reinícios (ID 41)" "$($kp41.Count) evento(s) Kernel-Power nos últimos 14 dias (último: $($report.Reinicios.KernelPower41Dates[0]))"
        } elseif ($ev6008.Count -gt 0) {
            Write-StatusLine "ATENCAO" "Desligamentos (6008)" "$($ev6008.Count) desligamento(s) inesperado(s) nos últimos 14 dias"
        } else {
            Write-StatusLine "OK" "Reinícios Inesperados" "Nenhum evento Kernel-Power 41 ou 6008 nos últimos 14 dias"
        }

        if ($minidumps.Count -gt 0 -or $bsod.Count -gt 0) {
            $detailDump = if ($minidumps.Count -gt 0) { "$($minidumps.Count) arquivo(s) .dmp (último: $($report.Reinicios.LatestMinidump))" } else { "$($bsod.Count) evento(s) BugCheck" }
            Write-StatusLine "CRITICO" "Tela Azul (BSOD)" $detailDump
        } else {
            Write-StatusLine "OK" "Tela Azul (BSOD)" "Nenhum Minidump ou BugCheck recente"
        }
    }

    # 3. Bateria (Saúde real via WMI)
    $batteries = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
    if ($batteries.Count -eq 0) {
        $report.Bateria = @{ Presente = $false }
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

    # 4. Discos (SMART / Saúde / Temperatura / Erros)
    $disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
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

    # 5. Drivers / Dispositivos PnP com erro
    $badDevices = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' })
    $report.DriversComErro = @($badDevices | Select-Object Name, Status, InstanceId)
    if (-not $Quiet) {
        if ($badDevices.Count -gt 0) {
            $names = ($badDevices | Select-Object -First 2 -ExpandProperty FriendlyName) -join "; "
            Write-StatusLine "ATENCAO" "Drivers / Dispositivos" "$($badDevices.Count) dispositivo(s) com erro ($names)"
        } else {
            Write-StatusLine "OK" "Drivers / Dispositivos" "Todos os dispositivos operando normalmente"
        }
    }

    # 6. Data/Hora & NTP
    $w32tmOut = (w32tm /query /status 2>&1) -join "`n"
    $ntpOk = ($LASTEXITCODE -eq 0 -and $w32tmOut -notmatch "Local CMOS Clock|Free-running")
    $report.HoraNTP = @{
        HoraLocal = (Get-Date -Format "dd/MM/yyyy HH:mm:ss")
        Sincronizado = $ntpOk
    }
    if (-not $Quiet) {
        $ntpStatus = if ($ntpOk) { "OK" } else { "ATENCAO" }
        $ntpMsg = if ($ntpOk) { "Hora: $($report.HoraNTP.HoraLocal) (NTP ativo)" } else { "Hora: $($report.HoraNTP.HoraLocal) (Usando relógio local/CMOS ou serviço w32time parado)" }
        Write-StatusLine $ntpStatus "Data / Hora (NTP)" $ntpMsg
    }

    # 7. Reinício Pendente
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

    # 8. Falhas recentes de Aplicativos (últimos 7 dias)
    $appSince = (Get-Date).AddDays(-7)
    $appErrs = @(Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000,1002; StartTime=$appSince} -ErrorAction SilentlyContinue)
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
        Write-Host "===============================================================" -ForegroundColor Cyan
    }

    $Script:LastDiagnosticReport = $report
    return $report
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

    if ($r.DriversComErro.Count -gt 0) {
        Write-Host "`n[Dispositivos com erro no Gerenciador]:" -ForegroundColor Yellow
        $r.DriversComErro | Format-Table -AutoSize
    }

    if ($r.ErrosApps.Count -gt 0) {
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
