<#
.SYNOPSIS
    Compila todos os módulos de src/ em dist/ssgtic.ps1 e gera dist/ssgtic.ps1.sha256.
    Uso do arquivo compilado: irm <URL>/ssgtic.ps1 | iex
#>

$root    = $PSScriptRoot
$srcDir  = Join-Path $root "src"
$distDir = Join-Path $root "dist"
$outFile = Join-Path $distDir "ssgtic.ps1"
$utf8    = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $distDir)) { New-Item -Path $distDir -ItemType Directory -Force | Out-Null }

$version = ([regex]::Match((Get-Content (Join-Path $srcDir "00-Header.ps1") -Raw -Encoding UTF8), 'SsgticVersion = "([^"]+)"')).Groups[1].Value
$files = Get-ChildItem -Path $srcDir -Filter "*.ps1" | Sort-Object Name

$sb = New-Object System.Text.StringBuilder
[void]$sb.Append("# ============================================================================`n")
[void]$sb.Append("# SSGTIC Toolkit v$version - Compilado em $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n")
[void]$sb.Append("# Uso: irm lobbytech.com.br/win | iex`n")
[void]$sb.Append("# ============================================================================`n`n")

foreach ($file in $files) {
    $content = (Get-Content -Path $file.FullName -Raw -Encoding UTF8) -replace "`r`n", "`n"
    [void]$sb.Append("# --- BEGIN: src/$($file.Name) ---`n$content`n# --- END: src/$($file.Name) ---`n`n")
}

# UTF-8 sem BOM, finais de linha LF (mesmo formato do dist publicado)
[System.IO.File]::WriteAllText($outFile, $sb.ToString(), $utf8)

$hash = (Get-FileHash -Path $outFile -Algorithm SHA256).Hash.ToLower()
[System.IO.File]::WriteAllText("$outFile.sha256", "$hash  dist/ssgtic.ps1`n", $utf8)

Write-Host "Build v$version concluído: $outFile" -ForegroundColor Green
Write-Host "SHA-256: $hash" -ForegroundColor Gray
