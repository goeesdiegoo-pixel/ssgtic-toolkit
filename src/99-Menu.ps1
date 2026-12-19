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
