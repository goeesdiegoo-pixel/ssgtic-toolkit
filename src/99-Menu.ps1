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
