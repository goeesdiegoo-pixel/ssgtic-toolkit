# ============================================================================
# SSGTIC Toolkit - Compilado em 2026-12-19 17:28:58
# Uso: irm <SUA_URL>/ssgtic.ps1 | iex
# ============================================================================

# --- BEGIN: src/00-Header.ps1 ---
<#
.SYNOPSIS
    SSGTIC Toolkit - Diagnóstico, Limpeza e Correção de Erros para Suporte TI.
.DESCRIPTION
    Script compilado para execução direta via: irm <URL>/ssgtic.ps1 | iex
#>

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Script:SsgticVersion = "1.0.0"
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

# --- END: src/00-Header.ps1 ---

# --- BEGIN: src/01-Diagnostico.ps1 ---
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

# --- END: src/01-Diagnostico.ps1 ---

# --- BEGIN: src/02-Limpeza.ps1 ---
function Invoke-SsgticCleanup {
    Write-Host "`n=== LIMPEZA SEGURA DO SISTEMA ===" -ForegroundColor Cyan
    Write-SsgticLog "Iniciando limpeza do sistema"

    $targets = @(
        @{ Name = "Temp do Usuário ($env:TEMP)"; Path = "$env:TEMP\*" },
        @{ Name = "Temp do Windows (C:\Windows\Temp)"; Path = "C:\Windows\Temp\*" }
    )

    foreach ($t in $targets) {
        Write-Host "Limpando $($t.Name)..." -ForegroundColor Yellow
        try {
            Remove-Item -Path $t.Path -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host "  -> Concluído." -ForegroundColor Green
        } catch {
            Write-Host "  -> Alguns arquivos em uso foram mantidos." -ForegroundColor DarkYellow
        }
    }

    if (Test-IsAdmin) {
        Write-Host "Limpando cache do Windows Update..." -ForegroundColor Yellow
        try {
            Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "C:\Windows\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
            Start-Service -Name wuauserv -ErrorAction SilentlyContinue
            Write-Host "  -> Cache do Windows Update limpo." -ForegroundColor Green
        } catch {
            Write-Host "  -> Erro ao limpar cache do Windows Update: $_" -ForegroundColor Red
        }
    } else {
        Write-Host "Pulando cache do Windows Update (requer Administrador)." -ForegroundColor DarkYellow
    }

    Write-Host "Esvaziando Lixeira..." -ForegroundColor Yellow
    try {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-Host "  -> Lixeira limpa." -ForegroundColor Green
    } catch {}

    Write-SsgticLog "Limpeza concluída"
    Write-Host "Limpeza finalizada!" -ForegroundColor Cyan
}

# --- END: src/02-Limpeza.ps1 ---

# --- BEGIN: src/03-Correcoes.ps1 ---
function Invoke-SsgticFixes {
    if (-not (Test-IsAdmin)) {
        Write-Host "`n[ERRO] As correções de sistema exigem PowerShell como Administrador." -ForegroundColor Red
        return
    }

    Write-Host "`n=== CORREÇÕES AUTOMÁTICAS - SSGTIC ===" -ForegroundColor Cyan
    Write-Host "1. Reparar Imagem e Arquivos do Windows (DISM + SFC /scannow)"
    Write-Host "2. Resetar Rede (FlushDNS + Winsock + IP)"
    Write-Host "3. Resetar Spooler de Impressão"
    Write-Host "4. Sincronizar Hora (w32tm /resync) + GPUpdate"
    Write-Host "0. Voltar"
    $op = Read-Host "`nEscolha uma opção"

    switch ($op) {
        "1" {
            Write-SsgticLog "Executando DISM RestoreHealth e SFC /scannow"
            Write-Host "Executando DISM /Online /Cleanup-Image /RestoreHealth..." -ForegroundColor Yellow
            DISM.exe /Online /Cleanup-Image /RestoreHealth
            Write-Host "`nExecutando sfc /scannow..." -ForegroundColor Yellow
            sfc.exe /scannow
        }
        "2" {
            Write-SsgticLog "Executando reset de rede"
            ipconfig /flushdns
            netsh winsock reset
            netsh int ip reset
            Write-Host "Reset de rede concluído. Recomenda-se reiniciar o computador." -ForegroundColor Green
        }
        "3" {
            Write-SsgticLog "Resetando spooler de impressão"
            Stop-Service -Name Spooler -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "C:\Windows\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
            Start-Service -Name Spooler -ErrorAction SilentlyContinue
            Write-Host "Spooler de impressão reiniciado e fila limpa." -ForegroundColor Green
        }
        "4" {
            Write-SsgticLog "Sincronizando hora e aplicando GPO"
            Start-Service -Name w32time -ErrorAction SilentlyContinue
            w32tm /resync /force
            gpupdate /force
        }
        "0" { return }
        default { Write-Host "Opção inválida." -ForegroundColor Red }
    }
}

# --- END: src/03-Correcoes.ps1 ---

# --- BEGIN: src/99-Menu.ps1 ---
function Start-SsgticMenu {
    # Ao abrir, já roda o Raio-X automaticamente para o técnico ver os erros na hora
    Invoke-SsgticDiagnostic | Out-Null

    while ($true) {
        Write-Host "`n--- MENU SSGTIC TOOLKIT (v$Script:SsgticVersion) ---" -ForegroundColor Cyan
        Write-Host "1. Rodar Raio-X / Diagnóstico novamente"
        Write-Host "2. Ver detalhes dos erros encontrados (Logs / Drivers / Apps)"
        Write-Host "3. Gerar Relatório Detalhado de Bateria (HTML)"
        Write-Host "4. Executar Limpeza Segura (Temp, Lixeira, Cache Update)"
        Write-Host "5. Correções de Sistema (SFC, DISM, Rede, Spooler, Hora)"
        Write-Host "6. Exportar Diagnóstico em JSON ($Script:LogDir)"
        Write-Host "0. Sair"

        $choice = Read-Host "`nDigite a opção"
        switch ($choice) {
            "1" { Invoke-SsgticDiagnostic | Out-Null }
            "2" { Show-DiagnosticDetails }
            "3" {
                $batPath = Join-Path $Script:LogDir "battery_report_$($env:COMPUTERNAME).html"
                powercfg /batteryreport /output "$batPath"
                if (Test-Path $batPath) {
                    Write-Host "Relatório gerado em: $batPath" -ForegroundColor Green
                    Start-Process $batPath
                }
            }
            "4" { Invoke-SsgticCleanup; Pause }
            "5" { Invoke-SsgticFixes; Pause }
            "6" { Export-SsgticReport; Pause }
            "0" { Write-Host "Encerrando SSGTIC Toolkit." -ForegroundColor Cyan; return }
            default { Write-Host "Opção inválida." -ForegroundColor Red }
        }
    }
}

# Ponto de entrada automático quando executado via: irm ... | iex
Start-SsgticMenu

# --- END: src/99-Menu.ps1 ---

