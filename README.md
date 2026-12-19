# SSGTIC Toolkit

Utilitário modular em PowerShell para diagnóstico rápido (Raio-X), limpeza e correção de erros em estações Windows, projetado para rodar com um único comando:

```powershell
irm https://SEU-DOMINIO-OU-GITHUB/ssgtic.ps1 | iex
```

## Estrutura

- `src/00-Header.ps1` — Logs (`C:\SSGTIC\Logs`), checagem de Administrador e helpers de status.
- `src/01-Diagnostico.ps1` — Raio-X automático: Kernel-Power 41, Minidumps/BSOD, saúde real da bateria, SMART de discos, drivers PnP com erro, NTP, reinício pendente e falhas de apps.
- `src/02-Limpeza.ps1` — Limpeza de arquivos temporários, cache do Windows Update e Lixeira.
- `src/03-Correcoes.ps1` — DISM, SFC, reset de rede, reset de spooler e sincronização de hora/GPO.
- `src/99-Menu.ps1` — Menu interativo no terminal (já executa o Raio-X ao abrir).
- `Build.ps1` — Junta todos os módulos de `src/` em `dist/ssgtic.ps1`.

## Como publicar para usar com `irm`

1. Edite os módulos em `src/` conforme a necessidade da SSGTIC.
2. No Windows (ou PowerShell 7), rode `.\Build.ps1` para atualizar `dist/ssgtic.ps1`.
3. Hospede o arquivo `dist/ssgtic.ps1` em:
   - Um repositório GitHub (usando o link `https://raw.githubusercontent.com/<usuario>/<repo>/main/dist/ssgtic.ps1`), **ou**
   - Um servidor web interno (IIS/Nginx/Intranet) com um domínio curto (ex: `https://ti.ssgtic.local/win`).
4. Na máquina do usuário, abra o **PowerShell como Administrador** e rode:
   ```powershell
   irm https://sua-url/ssgtic.ps1 | iex
   ```
