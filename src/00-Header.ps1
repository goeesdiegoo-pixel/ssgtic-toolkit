<#
.SYNOPSIS
    SSGTIC Toolkit - Diagnóstico, Limpeza e Correção de Erros para Suporte TI.
.DESCRIPTION
    Script compilado para execução direta via: irm <URL>/ssgtic.ps1 | iex
#>

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$Script:SsgticVersion = "1.3.0"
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

function Pause {
    [void](Read-Host "`nPressione Enter para continuar")
}

function Confirm-SsgticAction {
    param([string]$Prompt)
    $ans = Read-Host "$Prompt [S/N]"
    return ($ans -match '^\s*(s|sim|y|yes)\s*$')
}

function Get-SsgticEvents {
    # Retorna eventos ou lista vazia; Ok=$false somente em falha real (não em "nenhum evento").
    param([hashtable]$Filter)
    try {
        return [pscustomobject]@{ Ok = $true; Events = @(Get-WinEvent -FilterHashtable $Filter -ErrorAction Stop) }
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*' -or $_.Exception.Message -match 'No events were found|Nenhum evento') {
            return [pscustomobject]@{ Ok = $true; Events = @() }
        }
        return [pscustomobject]@{ Ok = $false; Events = @() }
    }
}
