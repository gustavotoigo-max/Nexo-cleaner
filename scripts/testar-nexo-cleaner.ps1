<#
  Teste automatico do Nexo Cleaner (nao toca em nada real do PC).
  Cria pastas falsas numa pasta temporaria, move para uma quarentena de teste, restaura,
  move de novo, apaga a quarentena e confere as travas de seguranca.
  Como rodar:  powershell -ExecutionPolicy Bypass -File scripts\testar-nexo-cleaner.ps1
#>
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:TEMP ('teste-nexo-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$quar = Join-Path $base 'quarentena'
. (Join-Path $PSScriptRoot '..\NexoCleaner.ps1') -PastaQuarentena $quar

$falhas = 0
function Confere([bool]$Cond, [string]$Texto) {
    if ($Cond) { Write-Host "OK    $Texto" -ForegroundColor Green }
    else { Write-Host "FALHA $Texto" -ForegroundColor Red; $script:falhas++ }
}

try {
    # pastas falsas
    $prog = Join-Path $base 'origem\ProgramaVelho'
    New-Item -ItemType Directory -Path (Join-Path $prog 'sub') -Force | Out-Null
    Set-Content (Join-Path $prog 'a.txt') ('x' * 1000)
    Set-Content (Join-Path $prog 'sub\b.txt') ('y' * 500)
    $vazia = Join-Path $base 'origem\PastaVazia'
    New-Item -ItemType Directory -Path $vazia -Force | Out-Null
    $tmp = Join-Path $base 'temporarios'
    New-Item -ItemType Directory -Path (Join-Path $tmp 'velha') -Force | Out-Null
    $velho = Join-Path $tmp 'velha\velho.tmp'; Set-Content $velho ('z' * 2000)
    $novo = Join-Path $tmp 'novo.tmp'; Set-Content $novo 'novo'
    $antigo = (Get-Date).AddDays(-10)
    foreach ($p in $velho, (Join-Path $tmp 'velha')) { (Get-Item $p).CreationTime = $antigo; (Get-Item $p).LastWriteTime = $antigo }

    # medicao
    $m = Measure-Pasta $prog
    Confere ($m.Arquivos -eq 2) 'Measure-Pasta conta 2 arquivos'
    $t = Invoke-Temporarios -Caminho $tmp -Dias 2
    Confere ($t.Arquivos -eq 1) 'Temporarios: so o arquivo antigo e contado'

    # quarentena
    $itens = @(
        (New-Candidato -Categoria 'Teste' -Confianca 'Alta' -Bytes 1500 -Caminho $prog -Observacao ''),
        (New-Candidato -Categoria 'Teste' -Confianca 'Alta' -Bytes 0 -Caminho $vazia -Observacao ''),
        (New-Candidato -Categoria 'Temp' -Confianca 'Alta' -Bytes 2000 -Caminho $tmp -Observacao '' -Acao 'Apagar' -Dias 2))
    $res = @(Invoke-Limpeza -Itens $itens)
    Confere (@($res | Where-Object Ok).Count -eq 3) 'Limpeza tratou os 3 itens'
    Confere (-not (Test-Path $prog) -and -not (Test-Path $vazia)) 'Pastas sairam do lugar original'
    Confere (-not (Test-Path $velho) -and (Test-Path $novo)) 'Temporario antigo apagado, recente mantido'
    Confere (-not (Test-Path (Join-Path $tmp 'velha'))) 'Subpasta antiga e vazia de temporarios removida'
    $lotes = @(Get-Lotes)
    Confere ($lotes.Count -eq 1 -and $lotes[0].Itens -eq 2) 'Quarentena tem 1 lote com 2 itens'

    # restaurar
    $f = @(Restore-Lote $lotes[0].Pasta)
    Confere ($f.Count -eq 0) 'Restauracao sem falhas'
    Confere ((Test-Path (Join-Path $prog 'sub\b.txt')) -and (Test-Path $vazia)) 'Pastas voltaram com o conteudo'
    Confere (@(Get-Lotes).Count -eq 0) 'Lote restaurado some da quarentena'

    # mover de novo e apagar definitivamente
    $res = @(Invoke-Limpeza -Itens @($itens[0]))
    $l = @(Get-Lotes)[0]
    Confere (Remove-Lote $l.Pasta) 'Lote apagado definitivamente'
    Confere (-not (Test-Path $prog)) 'Pasta apagada nao voltou'

    # travas de seguranca
    Confere (-not (Test-PodeMover $env:windir)) 'Trava: Windows'
    Confere (-not (Test-PodeMover (Join-Path $env:windir 'System32\drivers'))) 'Trava: dentro do Windows'
    Confere (-not (Test-PodeMover $env:ProgramFiles)) 'Trava: Arquivos de Programas'
    Confere (-not (Test-PodeMover (Join-Path $env:USERPROFILE 'Documents\x'))) 'Trava: Documentos do usuario'
    Confere (-not (Test-PodeMover 'D:\Jogos\x')) 'Trava: outra unidade'
    Confere (-not (Test-PodeMover ($env:SystemDrive + '\Projetos'))) 'Trava: pasta na raiz do C: nao listada'
    Confere (Test-PodeMover ($env:SystemDrive + '\NVIDIA')) 'Permitido: C:\NVIDIA'
    Confere (Test-PodeMover (Join-Path $env:ProgramFiles 'AlgumResto')) 'Permitido: subpasta de Arquivos de Programas'
    $r = @(Invoke-Limpeza -Itens @((New-Candidato -Categoria 'X' -Confianca 'Alta' -Bytes 0 -Caminho $env:windir -Observacao '')))
    Confere (-not $r[0].Ok -and (Test-Path $env:windir)) 'Limpeza recusa mover C:\Windows'

    # leitura de caminhos do registro
    Confere ((Get-CaminhoDeTexto '"C:\Program Files\App\a.exe" /S') -eq 'C:\Program Files\App\a.exe') 'Caminho entre aspas'
    Confere ((Get-CaminhoDeTexto 'C:\Program Files\App\a.exe,0') -eq 'C:\Program Files\App\a.exe') 'Caminho com indice de icone'
    Confere ((Get-CaminhoDeTexto '\??\C:\Program Files\App\d.sys') -eq 'C:\Program Files\App\d.sys') 'Caminho de driver'
    Confere ($null -eq (Get-CaminhoDeTexto 'MsiExec.exe /X{123}')) 'MsiExec sem caminho e ignorado'
} finally {
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
if ($falhas -eq 0) { Write-Host 'TODOS OS TESTES PASSARAM' -ForegroundColor Green } else { Write-Host "$falhas TESTE(S) FALHARAM" -ForegroundColor Red; exit 1 }
