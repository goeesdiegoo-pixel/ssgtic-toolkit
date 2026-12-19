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
