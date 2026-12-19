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
        foreach ($a in 'N', 'n', '', 'x', 'sair', 'stop') {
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

Describe 'Invoke-SsgticNetworkDiagnostic' {
    BeforeEach {
        Mock Read-Host { '' }
        Mock Write-Host {}
        Mock Write-StatusLine {}
        Mock Write-SsgticLog {}
        Mock Get-NetIPConfiguration {
            [pscustomobject]@{
                InterfaceAlias = 'Ethernet'
                NetAdapter = [pscustomobject]@{ Status = 'Up' }
                IPv4Address = [pscustomobject]@{ IPAddress = '192.0.2.10' }
                IPv4DefaultGateway = [pscustomobject]@{ NextHop = '192.0.2.1' }
                DNSServer = [pscustomobject]@{ AddressFamily = 2; ServerAddresses = @('192.0.2.53') }
            }
        }
        Mock Resolve-DnsName { [pscustomobject]@{ IPAddress = '192.0.2.20' } }
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200 } }
    }

    It 'informa que o gateway não respondeu quando DNS e HTTPS funcionam' {
        Mock Test-Connection { $false }
        $result = Invoke-SsgticNetworkDiagnostic -TargetHost 'example.test'
        $result.HttpsOk | Should -BeTrue
        $result.Diagnostico | Should -Match 'DNS e HTTPS funcionaram'
        $result.Diagnostico | Should -Match '192\.0\.2\.1 não respondeu ao ping'
    }

    It 'confirma que todas as etapas passaram quando o gateway responde' {
        Mock Test-Connection { $true }
        (Invoke-SsgticNetworkDiagnostic -TargetHost 'example.test').Diagnostico | Should -Match 'IP, Gateway, DNS e HTTPS OK'
    }
}

Describe 'Invoke-SsgticCleanup - cache do Windows Update' {
    BeforeEach {
        Mock Read-Host { 'N' }
        Mock Read-Host { 'S' } -ParameterFilter { $Prompt -like 'Limpar cache do Windows Update*' }
        Mock Write-Host {}
        Mock Write-StatusLine {}
        Mock Write-SsgticLog {}
        Mock Test-IsAdmin { $true }
        Mock Get-FolderSizeBytes { 0 }
        Mock Clear-FolderWithReport { [pscustomobject]@{ Recovered = 0; Failed = 0 } }
        Mock Stop-Service {}
        Mock Start-Service {}
        Mock Get-Service { [pscustomobject]@{ Status = 'Running' } }
    }

    It 'confirma que o serviço está em execução após a limpeza' {
        Invoke-SsgticCleanup
        Should -Invoke Get-Service -Times 1 -Exactly -Scope It -ParameterFilter { $Name -eq 'wuauserv' }
        Should -Invoke Write-StatusLine -Times 1 -Exactly -Scope It -ParameterFilter {
            $Label -eq 'Windows Update' -and $Status -eq 'OK'
        }
    }

    It 'contabiliza a falha ao iniciar o serviço' {
        Mock Start-Service { throw 'Acesso negado' }
        Invoke-SsgticCleanup
        Should -Invoke Write-StatusLine -Times 1 -Exactly -Scope It -ParameterFilter {
            $Status -eq 'CRITICO' -and $Detail -match 'wuauserv: Acesso negado'
        }
        Should -Invoke Write-SsgticLog -Scope It -ParameterFilter { $Message -match '1 falhas$' }
    }

    It 'contabiliza a falha se o serviço continua parado após iniciar' {
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Invoke-SsgticCleanup
        Should -Invoke Write-StatusLine -Times 1 -Exactly -Scope It -ParameterFilter {
            $Status -eq 'CRITICO' -and $Detail -match 'Stopped'
        }
        Should -Invoke Write-SsgticLog -Scope It -ParameterFilter { $Message -match '1 falhas$' }
    }

    It 'tenta restaurar o serviço mesmo se a limpeza do cache falhar' {
        Mock Clear-FolderWithReport { throw 'Cache em uso' }
        Invoke-SsgticCleanup
        Should -Invoke Start-Service -Times 1 -Exactly -Scope It -ParameterFilter { $Name -eq 'wuauserv' }
        Should -Invoke Write-StatusLine -Times 1 -Exactly -Scope It -ParameterFilter {
            $Status -eq 'CRITICO' -and $Detail -match 'limpar o cache: Cache em uso'
        }
    }
}

Describe 'Invoke-SsgticNetworkCommand' {
    It 'retorna o código de saída de um processo nativo real' {
        if ($env:OS -eq 'Windows_NT') {
            Invoke-SsgticNetworkCommand -File 'cmd.exe' -Arguments @('/d', '/c', 'exit', '17') | Should -Be 17
        } else {
            Invoke-SsgticNetworkCommand -File '/bin/sh' -Arguments @('-c', '"exit 17"') | Should -Be 17
        }
    }
}

Describe 'Invoke-SsgticNetworkRepair' {
    It 'registra cada saída e recomenda reinício mesmo com reset parcial' {
        Mock Write-StatusLine {}
        Mock Write-SsgticLog {}
        Mock Invoke-SsgticNetworkCommand { 0 }
        Mock Invoke-SsgticNetworkCommand { 5 } -ParameterFilter { $Arguments[0] -eq 'int' }

        $result = Invoke-SsgticNetworkRepair -Mode Reset

        $result.Detalhes -join ' | ' | Should -Match 'DNS: Concluído.*Winsock: Concluído.*TCP/IP: Falhou \(código 5\)'
        $result.ReinicioRecomendado | Should -BeTrue
    }
}

Describe 'Atendimento guiado de rede' {
    BeforeEach {
        Mock Write-Host {}
        Mock Write-StatusLine {}
        Mock Write-SsgticLog {}
        Mock Set-Clipboard {}
        Mock Test-IsAdmin { $true }
        Mock Read-Host { '1' }
        Mock Confirm-SsgticAction { $true }
        Mock Invoke-SsgticNetworkDiagnostic {
            @{ IPv4 = '192.0.2.10'; Gateway = '192.0.2.1'; DNSResolveOk = $false; HttpsOk = $false
               DestinoTeste = 'intranet.example.test'; Diagnostico = 'Falha de DNS no destino informado.' }
        }
        Mock Invoke-SsgticNetworkDiagnostic {
            @{ IPv4 = '192.0.2.10'; Gateway = '192.0.2.1'; DNSResolveOk = $true; HttpsOk = $true
               DestinoTeste = 'intranet.example.test'; Diagnostico = 'DNS e HTTPS OK no destino informado.' }
        } -ParameterFilter { $SkipTargetPrompt }
        Mock Invoke-SsgticNetworkCommand { 0 }
    }

    It 'limpa só o cache confirmado, retesta o mesmo destino e copia o resumo' {
        Invoke-SsgticNetworkSupport

        Should -Invoke Invoke-SsgticNetworkCommand -Scope It -Exactly -Times 1
        Should -Invoke Invoke-SsgticNetworkCommand -Scope It -Exactly -Times 1 -ParameterFilter {
            $File -eq 'ipconfig.exe' -and $Arguments[0] -eq '/flushdns'
        }
        Should -Invoke Invoke-SsgticNetworkDiagnostic -Scope It -Exactly -Times 1 -ParameterFilter {
            $SkipTargetPrompt -and $TargetHost -eq 'intranet.example.test'
        }
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match 'Diagnóstico inicial: Falha de DNS' -and $Value -match 'Limpeza do cache DNS: Concluído' -and
            $Value -match 'Reteste: DNS e HTTPS OK' -and $Value -match 'Próximo passo:'
        }
    }

    It 'encerra com resumo e sem alterar a rede quando o técnico recusa o reset' {
        Mock Read-Host { '2' }
        Mock Confirm-SsgticAction { $false }
        Invoke-SsgticNetworkSupport

        Should -Invoke Invoke-SsgticNetworkCommand -Scope It -Exactly -Times 0
        Should -Invoke Invoke-SsgticNetworkDiagnostic -Scope It -Exactly -Times 1
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter { $Value -match 'Correção de rede não confirmada' }
    }

    It 'mostra falha da correção e identifica que o reteste do reset foi antes de reiniciar' {
        Mock Read-Host { '2' }
        Mock Invoke-SsgticNetworkCommand { 1 } -ParameterFilter { $Arguments[0] -eq 'int' }
        Invoke-SsgticNetworkSupport

        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match 'Reset TCP/IP: Falhou' -and $Value -match 'Reteste: Antes do reinício' -and
            $Value -match 'Agendar o reinício'
        }
    }

    It 'mantém o diagnóstico quando a sessão não tem privilégios para corrigir' {
        Mock Test-IsAdmin { $false }
        Invoke-SsgticNetworkSupport

        Should -Invoke Invoke-SsgticNetworkCommand -Scope It -Exactly -Times 0
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter { $Value -match 'exigem PowerShell como Administrador' }
    }
}

Describe 'Atendimento guiado de impressão' {
    BeforeEach {
        $Script:SupportJobs = @(41, 42)
        $Script:SupportSpooler = 'Running'
        Mock Write-Host {}
        Mock Write-StatusLine {}
        Mock Write-SsgticLog {}
        Mock Set-Clipboard {}
        Mock Test-IsAdmin { $true }
        Mock Read-Host { '2' }
        Mock Read-Host { '1' } -ParameterFilter { $Prompt -like 'Número da impressora*' }
        Mock Confirm-SsgticAction { $true }
        Mock Get-Service { [pscustomobject]@{ Status = $Script:SupportSpooler } }
        Mock Start-Service { $Script:SupportSpooler = 'Running' }
        Mock Restart-Service {}
        Mock Get-Printer {
            [pscustomobject]@{ Name = 'Almoxarifado [A]'; PrinterStatus = 'Normal' }
            [pscustomobject]@{ Name = 'Recepção'; PrinterStatus = 'Normal' }
        }
        Mock Get-PrintJob {
            foreach ($id in $Script:SupportJobs) { [pscustomobject]@{ ID = $id } }
        }
        Mock Remove-PrintJob {
            $Script:SupportJobs = @($Script:SupportJobs | Where-Object { $_ -ne $ID })
        }
    }

    It 'cancela só os trabalhos apresentados da fila escolhida e retesta a mesma fila' {
        Invoke-SsgticPrintSupport

        Should -Invoke Confirm-SsgticAction -Scope It -ParameterFilter { $Prompt -match '2 trabalho' }
        Should -Invoke Remove-PrintJob -Scope It -Exactly -Times 2
        Should -Invoke Remove-PrintJob -Scope It -Exactly -Times 2 -ParameterFilter {
            $PrinterName -eq 'Almoxarifado [A]' -and $ID -in @(41, 42)
        }
        Should -Invoke Get-PrintJob -Scope It -Exactly -Times 2 -ParameterFilter { $PrinterName -eq 'Almoxarifado [A]' }
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match 'Diagnóstico inicial:.*2 trabalho' -and $Value -match '2 de 2 trabalho' -and
            $Value -match 'Reteste:.*0 trabalho' -and $Value -match 'confirmar a saída física'
        }
    }

    It 'preserva a fila quando o cancelamento não é confirmado' {
        Mock Confirm-SsgticAction { $false }
        Invoke-SsgticPrintSupport

        Should -Invoke Remove-PrintJob -Scope It -Exactly -Times 0
        Should -Invoke Restart-Service -Scope It -Exactly -Times 0
        Should -Invoke Get-PrintJob -Scope It -Exactly -Times 1
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter { $Value -match 'Correção de impressão não confirmada' }
    }

    It 'inicia um spooler parado e verifica a fila escolhida após iniciar' {
        $Script:SupportSpooler = 'Stopped'
        Invoke-SsgticPrintSupport

        Should -Invoke Start-Service -Scope It -Exactly -Times 1 -ParameterFilter { $Name -eq 'Spooler' }
        Should -Invoke Remove-PrintJob -Scope It -Exactly -Times 0
        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match 'Diagnóstico inicial: Spooler: Stopped' -and $Value -match 'Reteste: Spooler em execução.*2 trabalho'
        }
    }

    It 'mostra o spooler ainda parado quando o reinício falha' {
        Mock Read-Host { '1' }
        Mock Restart-Service { $Script:SupportSpooler = 'Stopped'; throw 'Falha de serviço' }
        Invoke-SsgticPrintSupport

        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match 'Reiniciar spooler: falha' -and $Value -match 'Reteste: Spooler: Stopped'
        }
    }

    It 'registra remoção parcial com a quantidade que restou no reteste' {
        Mock Remove-PrintJob { throw 'Acesso negado' } -ParameterFilter { $ID -eq 42 }
        Invoke-SsgticPrintSupport

        Should -Invoke Set-Clipboard -Scope It -ParameterFilter {
            $Value -match '1 de 2 trabalho' -and $Value -match 'Falhas: 1' -and $Value -match 'Reteste:.*1 trabalho'
        }
    }
}
