# SSGTIC Toolkit (v1.3.0)

Utilitário modular em PowerShell para diagnóstico rápido (Raio-X), diagnóstico de rede por etapas, limpeza com prévia real e correção de erros em estações Windows.

## Execução rápida

Abra o PowerShell. Use **Executar como Administrador** se precisar aplicar correções.

```powershell
irm lobbytech.com.br/win | iex
```

### Conferência e download antes de executar (SHA-256)

Para baixar, conferir o código e validar o hash SHA-256 antes de executar:

```powershell
irm "https://raw.githubusercontent.com/goeesdiegoo-pixel/ssgtic-toolkit/main/dist/ssgtic.ps1" -OutFile "$env:TEMP\ssgtic.ps1"
Get-FileHash "$env:TEMP\ssgtic.ps1" -Algorithm SHA256
# Confira o hash com dist/ssgtic.ps1.sha256 e então execute
# (leitura explícita em UTF-8: o PowerShell 5.1 assume ANSI e quebraria os acentos):
iex (Get-Content "$env:TEMP\ssgtic.ps1" -Raw -Encoding UTF8)
```

## Atendimento guiado na v1.3.0

- **R · Rede** roda os testes de IPv4, gateway, DNS e HTTPS. Quando cabe uma correção, pede confirmação para limpar o cache DNS ou fazer o reset avançado. Retesta o mesmo destino e indica quando é preciso repetir o teste após reiniciar.
- **I · Impressão** verifica o spooler e a impressora selecionada. O técnico pode iniciar ou reiniciar o serviço, ou cancelar somente os trabalhos encontrados na fila escolhida, com confirmação. O reteste verifica o serviço e a fila. Confirme a saída física com uma página de teste.
- Os dois fluxos exibem e copiam o diagnóstico inicial, a ação, o reteste e o próximo passo para colar no chamado. Inicie o diagnóstico com os privilégios disponíveis. As correções guiadas exigem PowerShell como Administrador.

## Correções da v1.2.1

- **Diagnóstico de rede** informa quando o gateway não responde ao ping, mesmo com DNS e HTTPS funcionando.
- **Limpeza do Windows Update** tenta restaurar o serviço `wuauserv` após a limpeza do cache e contabiliza falhas ao iniciar ou confirmar seu estado.
- **Testes** usam UTF-8 com BOM para preservar os acentos no Windows PowerShell 5.1 e cobrem os casos de rede e serviço acima.

## Novidades da v1.2.0

- **Menu 9 – Ferramentas adicionais (`04-Ferramentas.ps1`)**: inventário de hardware/rede, segurança (Defender, Firewall, BitLocker, TPM, hotfixes), top processos, inicialização, impressoras e filas, teste de porta TCP, Wi-Fi, erros críticos recentes e relatório HTML.
- **Novas correções**: reset dos componentes do Windows Update, reinício do Explorer/cache de ícones e chkdsk somente leitura; resets destrutivos agora pedem confirmação.
- **Correções internas**: `Pause` definido (não existe no PowerShell), detecção de "sem eventos" independente de idioma, TLS 1.2 sem sobrescrever outros protocolos, DNS usa apenas registros A, e `Build.ps1` agora gera também o `.sha256`.

## Novidades da v1.1.0

- **Diagnóstico de Rede por etapas (`01-Diagnostico.ps1` / `03-Correcoes.ps1`)**: Testa interface/IP, Gateway, resolução DNS e conexão HTTPS com destino configurável antes de sugerir reset de rede.
- **Resumo pronto para chamado**: Gera texto curto com evidências e próximos passos e copia para a área de transferência, com opção de omitir usuário, máquina e serial.
- **Espaço livre por volume**: Verifica GB e % livres em `C:` e demais volumes locais no Raio-X.
- **Distinção explícita de falhas**: Consultas sem permissão ou que falham passam a reportar *"Não foi possível verificar"* em vez de `[OK]`.
- **Limpeza com prévia e resultado real**: Exibe tamanho estimado antes, permite escolher Temp, Cache do Windows Update e Lixeira separadamente, e mostra o espaço recuperado e eventuais itens em uso.

## Testes

Testes com Pester 5 em `tests/`. Rodam automaticamente no GitHub Actions (PowerShell 5.1 e 7) e também localmente:

```powershell
Install-Module Pester -MinimumVersion 5.0.0 -Force -SkipPublisherCheck
Invoke-Pester -Path .\tests -Output Detailed
```

Se o teste "dist contém o conteúdo atual de src/" falhar, rode `.\Build.ps1` e faça commit do `dist/`.

## Estrutura

- `src/00-Header.ps1` — Logs (`C:\SSGTIC\Logs`), checagem de Administrador e helpers de status.
- `src/01-Diagnostico.ps1` — Raio-X completo, diagnóstico de rede por etapas e resumo de chamado.
- `src/02-Limpeza.ps1` — Limpeza com prévia, seleções separadas e relatório real de recuperação.
- `src/03-Correcoes.ps1` — Diagnóstico de rede, reset de rede, DISM, SFC, spooler e sincronização de hora/GPO.
- `src/05-Atendimento.ps1` — Fluxos guiados de rede e impressão com confirmação, reteste e resumo para chamado.
- `src/99-Menu.ps1` — Menu interativo no terminal (já executa o Raio-X ao abrir).
- `Build.ps1` — Junta todos os módulos de `src/` em `dist/ssgtic.ps1`.
- `dist/ssgtic.ps1` e `dist/ssgtic.ps1.sha256` — Script compilado e hash SHA-256.
