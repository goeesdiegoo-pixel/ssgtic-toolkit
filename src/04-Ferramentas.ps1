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
