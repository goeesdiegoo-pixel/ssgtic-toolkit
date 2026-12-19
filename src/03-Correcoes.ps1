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
