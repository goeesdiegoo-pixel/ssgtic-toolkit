<#
.SYNOPSIS
    SSGTIC Toolkit - Diagnóstico, Limpeza e Correção de Erros para Suporte TI.
.DESCRIPTION
    Script compilado para execução direta via: irm <URL>/ssgtic.ps1 | iex
#>

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Script:SsgticVersion = "1.1.0"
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
