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
