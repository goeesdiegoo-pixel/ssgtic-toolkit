<#
.SYNOPSIS
    Compila todos os módulos de src/ em um único arquivo dist/ssgtic.ps1
    para ser hospedado e executado via: irm <URL>/ssgtic.ps1 | iex
#>

$root = $PSScriptRoot
$srcDir = Join-Path $root "src"
$distDir = Join-Path $root "dist"
$outFile = Join-Path $distDir "ssgtic.ps1"

if (-not (Test-Path $distDir)) {
    New-Item -Path $distDir -ItemType Directory -Force | Out-Null
}

$files = Get-ChildItem -Path $srcDir -Filter "*.ps1" | Sort-Object Name

$sb = [System.Text.StringBuilder]::new()
[void]$sb.AppendLine("# ============================================================================")
[void]$sb.AppendLine("# SSGTIC Toolkit - Arquivo compilado automaticamente em $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$sb.AppendLine("# Uso: irm <SUA_URL>/ssgtic.ps1 | iex")
[void]$sb.AppendLine("# ============================================================================")
[void]$sb.AppendLine("")

foreach ($file in $files) {
    [void]$sb.AppendLine("# --- BEGIN: $($file.Name) ---")
    [void]$sb.AppendLine((Get-Content -Path $file.FullName -Raw -Encoding UTF8))
    [void]$sb.AppendLine("# --- END: $($file.Name) ---")
    [void]$sb.AppendLine("")
}

$sb.ToString() | Out-File -FilePath $outFile -Encoding UTF8 -Force
Write-Host "Build concluído com sucesso: $outFile" -ForegroundColor Green
