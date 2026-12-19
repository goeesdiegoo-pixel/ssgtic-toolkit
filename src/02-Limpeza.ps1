function Get-FolderSizeBytes {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return 0 }
    try {
        $sum = (Get-ChildItem -Path $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0 }
        return [int64]$sum
    } catch {
        return 0
    }
}

function Clear-FolderWithReport {
    param(
        [string]$Label,
        [string]$Path
    )

    if (-not (Test-Path $Path)) {
        Write-StatusLine "INFO" $Label "Pasta não encontrada ($Path)"
        return [pscustomobject]@{ Before = 0; Recovered = 0; Failed = 0 }
    }

    $beforeBytes = Get-FolderSizeBytes -Path $Path
    $failedCount = 0

    $items = Get-ChildItem -Path $Path -Force -ErrorAction SilentlyContinue
    foreach ($item in $items) {
        try {
            Remove-Item -Path $item.FullName -Recurse -Force -ErrorAction Stop
        } catch {
            $failedCount++
        }
    }

    $afterBytes = Get-FolderSizeBytes -Path $Path
    $recoveredBytes = [math]::Max(0, $beforeBytes - $afterBytes)
    $beforeMB = [math]::Round($beforeBytes / 1MB, 1)
    $recMB    = [math]::Round($recoveredBytes / 1MB, 1)

    if ($failedCount -gt 0) {
        Write-StatusLine "ATENCAO" $Label "Estimado: $beforeMB MB | Recuperado: $recMB MB | $failedCount item(ns) em uso/bloqueado(s)"
    } else {
        Write-StatusLine "OK" $Label "Estimado: $beforeMB MB | Recuperado: $recMB MB | Sem falhas"
    }

    return [pscustomobject]@{ Before = $beforeBytes; Recovered = $recoveredBytes; Failed = $failedCount }
}

function Invoke-SsgticCleanup {
    Write-Host "`n=== LIMPEZA COM PRÉVIA E RESULTADO REAL ===" -ForegroundColor Cyan
    Write-SsgticLog "Calculando prévia de limpeza"

    $userTempEst = [math]::Round((Get-FolderSizeBytes -Path $env:TEMP) / 1MB, 1)
    $winTempEst  = [math]::Round((Get-FolderSizeBytes -Path "C:\Windows\Temp") / 1MB, 1)
    $wuPath      = "C:\Windows\SoftwareDistribution\Download"
    $wuEst       = [math]::Round((Get-FolderSizeBytes -Path $wuPath) / 1MB, 1)

    Write-Host "Prévia estimada:" -ForegroundColor White
    Write-Host "  - Temp do Usuário ($env:TEMP) : $userTempEst MB" -ForegroundColor Gray
    Write-Host "  - Temp do Windows (C:\Windows\Temp) : $winTempEst MB" -ForegroundColor Gray
    Write-Host "  - Cache Windows Update : $wuEst MB" -ForegroundColor Gray

    $confirmTemp = Read-Host "`nLimpar pastas Temp (Usuário + Windows)? [S/N]"
    $confirmWU   = Read-Host "Limpar cache do Windows Update (requer Admin)? [S/N]"
    $confirmBin  = Read-Host "Esvaziar Lixeira? [S/N]"

    $totalRecovered = [int64]0
    $totalFailed    = 0

    if ($confirmTemp -match '^[SsYy]') {
        $r1 = Clear-FolderWithReport -Label "Temp Usuário" -Path $env:TEMP
        $r2 = Clear-FolderWithReport -Label "Temp Windows" -Path "C:\Windows\Temp"
        $totalRecovered += ($r1.Recovered + $r2.Recovered)
        $totalFailed    += ($r1.Failed + $r2.Failed)
    }

    if ($confirmWU -match '^[SsYy]') {
        if (-not (Test-IsAdmin)) {
            Write-StatusLine "ATENCAO" "Windows Update" "Não executado: requer privilégios de Administrador"
            $totalFailed++
        } else {
            $serviceStopped = $false
            try {
                Stop-Service -Name wuauserv -Force -ErrorAction Stop
                $serviceStopped = $true
                $r3 = Clear-FolderWithReport -Label "Cache WinUpdate" -Path $wuPath
                $totalRecovered += $r3.Recovered
                $totalFailed    += $r3.Failed
            } catch {
                $stage = if ($serviceStopped) { "limpar o cache" } else { "parar o serviço wuauserv" }
                Write-StatusLine "CRITICO" "Windows Update" "Falha ao ${stage}: $($_.Exception.Message)"
                $totalFailed++
            } finally {
                if ($serviceStopped) {
                    try {
                        Start-Service -Name wuauserv -ErrorAction Stop
                        $service = Get-Service -Name wuauserv -ErrorAction Stop
                        if ($service.Status -ne 'Running') {
                            throw "Estado após a tentativa de iniciar: $($service.Status)."
                        }
                        Write-StatusLine "OK" "Windows Update" "Serviço wuauserv em execução"
                    } catch {
                        Write-StatusLine "CRITICO" "Windows Update" "Falha ao iniciar ou confirmar o serviço wuauserv: $($_.Exception.Message)"
                        $totalFailed++
                    }
                }
            }
        }
    }

    if ($confirmBin -match '^[SsYy]') {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            Write-StatusLine "OK" "Lixeira" "Lixeira esvaziada com sucesso"
        } catch {
            Write-StatusLine "ATENCAO" "Lixeira" "Falha ou cancelamento ao esvaziar Lixeira: $($_.Exception.Message)"
            $totalFailed++
        }
    }

    $totalMB = [math]::Round($totalRecovered / 1MB, 1)
    Write-Host "`nResumo da Limpeza: $totalMB MB recuperados (pastas medidas) | Ocorrências/falhas: $totalFailed" -ForegroundColor Cyan
    Write-SsgticLog "Limpeza concluída: $totalMB MB recuperados, $totalFailed falhas"
}
