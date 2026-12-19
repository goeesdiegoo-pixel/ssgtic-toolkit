#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $Script:Root   = Split-Path -Parent $PSScriptRoot
    $Script:SrcDir = Join-Path $Script:Root 'src'
    $Script:Dist   = Join-Path $Script:Root 'dist\ssgtic.ps1'

    # Carrega todos os módulos, exceto o menu (ele inicia o programa ao ser carregado)
    foreach ($f in (Get-ChildItem $Script:SrcDir -Filter '*.ps1' | Where-Object { $_.Name -ne '99-Menu.ps1' } | Sort-Object Name)) {
        # Lê como UTF-8 explicitamente (o PS 5.1 assume ANSI em arquivos sem BOM)
        . ([scriptblock]::Create((Get-Content $f.FullName -Raw -Encoding UTF8)))
    }
}

Describe 'Estrutura do projeto' {
    It 'todos os arquivos de src/ têm sintaxe PowerShell válida' {
        foreach ($f in (Get-ChildItem $Script:SrcDir -Filter '*.ps1')) {
            $errors = $null
            $text = Get-Content $f.FullName -Raw -Encoding UTF8
            [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
            $errors | Should -BeNullOrEmpty -Because "$($f.Name) deve compilar sem erros"
        }
    }

    It 'todo comando chamado pelo menu existe (evita casos como Pause indefinido)' {
        $menu = Join-Path $Script:SrcDir '99-Menu.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-Content $menu -Raw -Encoding UTF8), [ref]$null, [ref]$null)
        $names = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
            ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique
        $missing = $names | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) -and $_ -ne 'Start-SsgticMenu' }
        $missing | Should -BeNullOrEmpty
    }
}

Describe 'Build / dist' {
    It 'dist/ssgtic.ps1 contém exatamente o conteúdo atual de cada módulo de src/' {
        $dist = (Get-Content $Script:Dist -Raw -Encoding UTF8) -replace "`r`n", "`n"
        foreach ($f in (Get-ChildItem $Script:SrcDir -Filter '*.ps1' | Sort-Object Name)) {
            $content = (Get-Content $f.FullName -Raw -Encoding UTF8) -replace "`r`n", "`n"
            $block = "# --- BEGIN: src/$($f.Name) ---`n$content`n# --- END: src/$($f.Name) ---`n"
            $dist.Contains($block) | Should -BeTrue -Because "dist está desatualizado em $($f.Name); rode .\Build.ps1"
        }
    }

    It 'o .sha256 confere com o dist' {
        $expected = ((Get-Content "$Script:Dist.sha256" -Raw).Trim() -split '\s+')[0].ToLower()
        (Get-FileHash $Script:Dist -Algorithm SHA256).Hash.ToLower() | Should -Be $expected
    }

    It 'a versão do Header aparece no cabeçalho do dist e no README' {
        $hdr = Get-Content (Join-Path $Script:SrcDir '00-Header.ps1') -Raw -Encoding UTF8
        $ver = [regex]::Match($hdr, 'SsgticVersion = "([^"]+)"').Groups[1].Value
        $ver | Should -Not -BeNullOrEmpty
        (Get-Content $Script:Dist -TotalCount 3 -Encoding UTF8) -join "`n" | Should -Match "v$([regex]::Escape($ver))"
        (Get-Content (Join-Path $Script:Root 'README.md') -TotalCount 1 -Encoding UTF8) | Should -Match "v$([regex]::Escape($ver))"
    }
}

Describe 'Get-SsgticEvents' {
    It 'trata "nenhum evento" como sucesso com lista vazia' {
        Mock Get-WinEvent { throw 'No events were found that match the specified selection criteria.' }
        $r = Get-SsgticEvents @{ LogName = 'System'; Id = 41 }
        $r.Ok | Should -BeTrue
        $r.Events.Count | Should -Be 0
    }

    It 'trata falha real (ex.: acesso negado) como Ok = $false' {
        Mock Get-WinEvent { throw 'Acesso negado' }
        (Get-SsgticEvents @{ LogName = 'Security'; Id = 4624 }).Ok | Should -BeFalse
    }

    It 'devolve os eventos quando a consulta funciona' {
        Mock Get-WinEvent { @([pscustomobject]@{ Id = 41 }, [pscustomobject]@{ Id = 41 }) }
        $r = Get-SsgticEvents @{ LogName = 'System'; Id = 41 }
        $r.Ok | Should -BeTrue
        $r.Events.Count | Should -Be 2
    }
}

Describe 'Confirm-SsgticAction' {
    It 'aceita S, s, Y e y' {
        foreach ($a in 'S', 's', 'Y', 'y', 'sim') {
            Mock Read-Host -MockWith ({ $a }.GetNewClosure())
            Confirm-SsgticAction 'ok?' | Should -BeTrue -Because "'$a' deve confirmar"
        }
    }

    It 'recusa N, vazio e outras respostas' {
        foreach ($a in 'N', 'n', '', 'x') {
            Mock Read-Host -MockWith ({ $a }.GetNewClosure())
            Confirm-SsgticAction 'ok?' | Should -BeFalse -Because "'$a' não deve confirmar"
        }
    }
}

Describe 'Write-StatusLine' {
    It 'rejeita status fora da lista' {
        { Write-StatusLine -Status 'QUALQUER' -Label 'x' -Detail 'y' } | Should -Throw
    }

    It 'aceita os quatro status válidos' {
        Mock Write-Host {}
        foreach ($s in 'OK', 'ATENCAO', 'CRITICO', 'INFO') {
            { Write-StatusLine $s 'Rótulo' 'Detalhe' } | Should -Not -Throw
        }
    }
}

Describe 'New-SsgticTicketSummary' {
    BeforeEach {
        $Script:LastDiagnosticReport = [pscustomobject]@{
            Versao = '9.9.9'; Timestamp = '2026-01-01 10:00:00'
            Hostname = 'PC-TESTE-01'; Usuario = 'EMPRESA\fulano'
            Sistema = [pscustomobject]@{ Serial = 'SN123456' }
            Volumes = @([pscustomobject]@{ Unidade = 'C:'; LivreGB = 4.2; LivrePct = 3.1 })
            Reinicios = [pscustomobject]@{ ConsultaEventosOk = $true; KernelPower41Count = 3; Unexpected6008Count = 0; MinidumpCount = 1 }
            Bateria = [pscustomobject]@{ Presente = $true; SaudePct = 40 }
            Discos = @()
            DriversComErro = @()
            ReinicioPendente = $true
            Rede = [pscustomobject]@{ Diagnostico = 'Rede operacional.' }
        }
        Mock Write-Host {}
        Mock Write-SsgticLog {}
        Mock Set-Clipboard {}
    }

    It 'inclui máquina, usuário e serial quando não anonimizado' {
        Mock Read-Host { 'N' }
        New-SsgticTicketSummary
        Should -Invoke Set-Clipboard -Times 1 -ParameterFilter {
            $Value -match 'PC-TESTE-01' -and $Value -match 'fulano' -and $Value -match 'SN123456'
        }
    }

    It 'omite máquina, usuário e serial quando anonimizado' {
        Mock Read-Host { 'S' }
        New-SsgticTicketSummary
        Should -Invoke Set-Clipboard -Times 1 -ParameterFilter {
            $Value -notmatch 'PC-TESTE-01' -and $Value -notmatch 'fulano' -and $Value -notmatch 'SN123456'
        }
    }

    It 'lista as evidências e próximos passos esperados' {
        Mock Read-Host { 'S' }
        New-SsgticTicketSummary
        Should -Invoke Set-Clipboard -Times 1 -ParameterFilter {
            $Value -match 'Kernel-Power 41' -and $Value -match 'C: com 4.2 GB' -and
            $Value -match 'Bateria com 40%' -and $Value -match 'Reinício pendente' -and $Value -match 'Próximo passo'
        }
    }

    It 'informa ausência de anomalias quando tudo está saudável' {
        $Script:LastDiagnosticReport.Volumes = @()
        $Script:LastDiagnosticReport.Reinicios = [pscustomobject]@{ ConsultaEventosOk = $true; KernelPower41Count = 0; Unexpected6008Count = 0; MinidumpCount = 0 }
        $Script:LastDiagnosticReport.Bateria = [pscustomobject]@{ Presente = $false }
        $Script:LastDiagnosticReport.ReinicioPendente = $null
        $Script:LastDiagnosticReport.Rede = $null
        Mock Read-Host { 'S' }
        New-SsgticTicketSummary
        Should -Invoke Set-Clipboard -Times 1 -ParameterFilter { $Value -match 'Nenhuma anomalia crítica' }
    }
}

Describe 'Get-FolderSizeBytes' {
    It 'devolve 0 para pasta inexistente' {
        Get-FolderSizeBytes -Path (Join-Path $TestDrive 'nao-existe') | Should -Be 0
    }

    It 'soma o tamanho dos arquivos, inclusive em subpastas' {
        $sub = Join-Path $TestDrive 'a\b'
        New-Item -ItemType Directory -Path $sub -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $TestDrive 'a\um.bin'), (New-Object byte[] 100))
        [IO.File]::WriteAllBytes((Join-Path $sub 'dois.bin'), (New-Object byte[] 50))
        Get-FolderSizeBytes -Path (Join-Path $TestDrive 'a') | Should -Be 150
    }
}

Describe 'Clear-FolderWithReport' {
    BeforeEach {
        Mock Write-StatusLine {}
        $Script:Pasta = Join-Path $TestDrive 'temp'
        New-Item -ItemType Directory -Path $Script:Pasta -Force | Out-Null
    }

    It 'remove os arquivos e reporta o espaço recuperado' {
        [IO.File]::WriteAllBytes((Join-Path $Script:Pasta 'x.tmp'), (New-Object byte[] 2048))
        $r = Clear-FolderWithReport -Label 'Teste' -Path $Script:Pasta
        $r.Before | Should -Be 2048
        $r.Recovered | Should -Be 2048
        $r.Failed | Should -Be 0
        (Get-ChildItem $Script:Pasta -Force).Count | Should -Be 0
    }

    It 'não falha quando a pasta não existe' {
        $r = Clear-FolderWithReport -Label 'Teste' -Path (Join-Path $TestDrive 'inexistente')
        $r.Before | Should -Be 0
        $r.Failed | Should -Be 0
    }
}
