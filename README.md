# Nexo Cleaner (unidade C:)

Procura e limpa o que sobrou de programas e jogos desinstalados, além de arquivos temporários.

## Como usar
1. Dê dois cliques em **Abrir Nexo Cleaner.bat** e aceite o pedido de administrador.
2. Clique em **Analisar** (leva de 15 s a 1 min).
3. Confira a lista. Os itens de confiança **Alta** já vêm marcados. Com um duplo clique, o local do item abre no Explorador.
4. Clique em **Limpar selecionados**.
5. Use o PC normalmente por alguns dias. Se nada faltar, abra **Quarentena...** e clique em **Apagar definitivamente** para liberar o espaço.
6. Se algo parar de funcionar, abra **Quarentena...** e clique em **Restaurar esta limpeza**.

## O que ele encontra
- Jogos da Steam e da Epic que já foram desinstalados, mas deixaram pasta, mods ou cache.
- Pastas em Arquivos de Programas, ProgramData e AppData que nenhum programa instalado usa.
- Instaladores de driver já extraídos (C:\NVIDIA, C:\AMD...).
- Atalhos quebrados na Área de Trabalho e no Menu Iniciar, e pastas vazias no Menu Iniciar.
- Arquivos temporários, despejos de erro e relatórios de erro do Windows.
- Windows.old e arquivos do Windows Update: só aparecem como informação. Para removê-los, use o botão **Limpeza de Disco do Windows**.

## Segurança
- Pastas e atalhos vão para `C:\Quarentena-Limpeza` e podem ser restaurados. Só os temporários são apagados direto.
- Pastas alteradas nos últimos 90 dias são consideradas em uso e não aparecem.
- Pastas do Windows, da Microsoft, de drivers e de fabricantes de hardware nunca são sugeridas.
- Confiança **Baixa**: a pasta pode guardar configurações, jogos salvos ou bancos de dados. Confira antes de marcar.
- O arquivo `historico.txt`, dentro da quarentena, registra tudo o que foi feito.

## Teste automático
`scripts\testar-nexo-cleaner.ps1` testa a quarentena, a restauração e as travas de segurança usando pastas falsas.
