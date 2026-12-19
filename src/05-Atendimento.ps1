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
