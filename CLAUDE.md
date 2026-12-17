# Nexo Cleaner

Ferramenta para Windows (PowerShell 5.1 + WinForms, sem dependências externas) que encontra restos de programas e jogos desinstalados e arquivos temporários na unidade C: e limpa só o que o usuário marcar.

## Arquivos
- `NexoCleaner.ps1`: o programa inteiro (análise, quarentena, janela). Salvar sempre em **UTF-8 com BOM**, senão o PowerShell 5.1 quebra os acentos.
- `Abrir Nexo Cleaner.bat`: abre o programa. O próprio script pede permissão de administrador.
- `scripts/testar-nexo-cleaner.ps1`: teste automático com pastas falsas. Rodar depois de qualquer mudança.
- Modo só leitura, sem janela: `powershell -ExecutionPolicy Bypass -File NexoCleaner.ps1 -SomenteAnalise`.

## Regras de segurança (não enfraquecer)
- Pastas e atalhos vão para a quarentena (`C:\Quarentena-Limpeza`), nunca são apagados direto. Só os temporários e despejos de erro são apagados.
- `Test-PodeMover` bloqueia o Windows, as pastas-raiz do sistema, os arquivos pessoais e outras unidades.
- `$script:Protegidos` lista nomes que nunca são sugeridos. Para corrigir um falso positivo, inclua o nome ali ou melhore o inventário em `Get-Inventario`.
- Pastas alteradas há menos de `$DiasEmUso` dias (padrão 90) contam como em uso.
