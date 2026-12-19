function Invoke-SsgticFixes {
    Write-Host "`n=== CORREÇÕES AUTOMÁTICAS - SSGTIC ===" -ForegroundColor Cyan
    Write-Host "1. Diagnóstico de Rede por etapas (recomendado antes de resetar)"
    Write-Host "2. Resetar Rede (FlushDNS + Winsock + IP) [Requer Admin]"
    Write-Host "3. Reparar Imagem e Arquivos do Windows (DISM + SFC /scannow) [Requer Admin]"
    Write-Host "4. Resetar Spooler de Impressão [Requer Admin]"
    Write-Host "5. Sincronizar Hora (w32tm /resync) + GPUpdate [Requer Admin]"
    Write-Host "0. Voltar"
    $op = Read-Host "`nEscolha uma opção"

    if ($op -in @("2", "3", "4", "5") -and -not (Test-IsAdmin)) {
        Write-Host "`n[ERRO] Esta correção exige PowerShell como Administrador." -ForegroundColor Red
        return
    }

    switch ($op) {
        "1" { Invoke-SsgticNetworkDiagnostic | Out-Null }
        "2" {
            Write-SsgticLog "Executando reset de rede"
            ipconfig /flushdns
            netsh winsock reset
            netsh int ip reset
            Write-Host "Reset de rede concluído. Recomenda-se reiniciar o computador." -ForegroundColor Green
        }
        "3" {
            Write-SsgticLog "Executando DISM RestoreHealth e SFC /scannow"
            Write-Host "Executando DISM /Online /Cleanup-Image /RestoreHealth..." -ForegroundColor Yellow
            DISM.exe /Online /Cleanup-Image /RestoreHealth
            Write-Host "`nExecutando sfc /scannow..." -ForegroundColor Yellow
            sfc.exe /scannow
        }
        "4" {
            Write-SsgticLog "Resetando spooler de impressão"
            Stop-Service -Name Spooler -Force -ErrorAction SilentlyContinue
            Remove-Item -Path "C:\Windows\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
            Start-Service -Name Spooler -ErrorAction SilentlyContinue
            Write-Host "Spooler de impressão reiniciado e fila limpa." -ForegroundColor Green
        }
        "5" {
            Write-SsgticLog "Sincronizando hora e aplicando GPO"
            Start-Service -Name w32time -ErrorAction SilentlyContinue
            w32tm /resync /force
            gpupdate /force
        }
        "0" { return }
        default { Write-Host "Opção inválida." -ForegroundColor Red }
    }
}
