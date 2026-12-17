<#
  NEXO CLEANER - unidade C:
  O que faz: procura restos de programas e jogos desinstalados, instaladores de driver extraidos,
  arquivos temporarios, despejos de erro e atalhos quebrados na unidade do Windows (C:).
  Mostra tudo numa lista e so remove o que voce marcar.
    - Pastas e atalhos vao para a QUARENTENA (C:\Quarentena-Limpeza) e podem ser restaurados.
    - Arquivos temporarios e despejos de erro sao apagados definitivamente.
  Como rodar: dois cliques em "Abrir Nexo Cleaner.bat" (pede permissao de administrador).
  Modo so relatorio (sem janela, nao apaga nada):
    powershell -ExecutionPolicy Bypass -File NexoCleaner.ps1 -SomenteAnalise -Relatorio C:\caminho\relatorio.csv
#>
[CmdletBinding()]
param(
    [switch]$SomenteAnalise,
    [string]$Relatorio,
    [int]$DiasEmUso = 90,           # pastas alteradas nos ultimos N dias sao consideradas em uso e ignoradas
    [int]$DiasTemporarios = 2,      # temporarios mais novos que N dias nao sao apagados
    [string]$PastaQuarentena = (Join-Path $env:SystemDrive 'Quarentena-Limpeza')
)

$ErrorActionPreference = 'Continue'
$script:Unidade = $env:SystemDrive
$script:Hoje = Get-Date
$script:PastaQuarentena = $PastaQuarentena.TrimEnd('\')

# Nomes de pastas que nunca sao sugeridas (comparados sem espacos/pontuacao, em minusculas).
$script:Protegidos = @(
    'windows*', 'microsoft*', 'commonfiles', 'internetexplorer', 'modifiablewindowsapps', 'referenceassemblies',
    'msbuild', 'dotnet', 'uninstallinformation', 'packagecache', 'packages', 'temp', 'tmp', 'msecache',
    'installshieldinstallationinformation', 'iis', 'iisexpress', 'onlineservices', 'applicationverifier',
    'usoprivate', 'usoshared', 'softwaredistribution', 'comms', 'applicationdata', 'desktop', 'documents',
    'startmenu', 'templates', 'favorites', 'regid*', 'ssh', 'programs', 'connecteddevicesplatform', 'd3dscache',
    'crashdumps', 'publishers', 'virtualstore', 'history', 'temporaryinternetfiles', 'elevateddiagnostics',
    'diagnostics', 'placeholdertilelogofolder', 'peerdistrepub', 'squirreltemp', 'deployment', 'apps',
    'fontcache', 'identities', 'ruxim', 'onedrive*', 'powershell', 'packagemanagement', 'nuget', 'assembly', 'isolatedstorage', 'unity',
    # fabricantes de hardware e drivers
    'nvidia*', 'intel*', 'amd*', 'ati', 'atitechnologies', 'realtek*', 'dell*', 'hp', 'hpinc', 'hewlettpackard',
    'lenovo*', 'asus*', 'acer*', 'msi', 'synaptics*', 'elan*', 'conexant*', 'dolby*', 'dts*', 'waves*', 'killer*',
    'rivet*', 'qualcomm*', 'broadcom*', 'mediatek*', 'razer*', 'logitech*', 'corsair*', 'steelseries*', 'oem',
    'drivers', 'sentinel*', 'flexnet*', 'safenet*', 'wibu*', 'macrovision*', 'oracle', 'java',
    # o proprio Claude
    'claude*', 'anthropic*'
)

# ---------------------------------------------------------------- utilidades
function ConvertTo-NomeSimples([string]$Texto) {
    if (-not $Texto) { return '' }
    return ($Texto.ToLowerInvariant() -replace '[^\p{L}\p{Nd}]', '')
}

function Format-Tamanho([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Test-Administrador {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Extrai um caminho de arquivo/pasta de textos como '"C:\x\a.exe" /S', 'C:\x\a.exe,0', '\??\C:\x\a.sys'.
function Get-CaminhoDeTexto([string]$Texto) {
    if (-not $Texto) { return $null }
    $s = [Environment]::ExpandEnvironmentVariables($Texto.Trim())
    if ($s.StartsWith('\??\')) { $s = $s.Substring(4) }
    if ($s -match '^\\SystemRoot\\') { $s = $env:windir + $s.Substring(11) }
    if ($s.StartsWith('"')) {
        $fim = $s.IndexOf('"', 1)
        if ($fim -gt 1) { $s = $s.Substring(1, $fim - 1) } else { $s = $s.Trim('"') }
    } else {
        $m = [regex]::Match($s, '^[a-zA-Z]:\\.*?\.(exe|dll|ico|bat|cmd|msi|sys|ocx|cpl|com|lnk|ax)(?=$|[\s,"])', 'IgnoreCase')
        if ($m.Success) { $s = $m.Value } else { $s = ($s -split ',')[0] }
    }
    $s = $s.Trim().TrimEnd('\')
    if ($s -match '^[a-zA-Z]:\\') { return $s }
    return $null
}

function Test-Protegido([string]$NomeSimples) {
    foreach ($p in $script:Protegidos) { if ($NomeSimples -like $p) { return $true } }
    return $false
}

function Write-Historico([string]$Texto) {
    try {
        if (-not (Test-Path -LiteralPath $script:PastaQuarentena)) {
            New-Item -ItemType Directory -Path $script:PastaQuarentena -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $script:PastaQuarentena 'LEIA-ME.txt') -Encoding UTF8 -Value @(
                'Esta pasta guarda os itens removidos pelo Nexo Cleaner.',
                'Para restaurar ou apagar de vez, abra o Nexo Cleaner e clique em "Quarentena...".',
                'Nao mova nem renomeie as pastas daqui manualmente.')
        }
        Add-Content -LiteralPath (Join-Path $script:PastaQuarentena 'historico.txt') -Encoding UTF8 `
            -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Texto)
    } catch { }
}

function Get-MensagemErro($Erro) {
    $msg = $Erro.Exception.Message
    if ($Erro.Exception.InnerException) { $msg = $Erro.Exception.InnerException.Message }
    if ($msg -match 'negado|denied|being used|sendo usado|em uso') { return "Em uso ou sem permissao: $msg" }
    return $msg
}

# Tamanho, quantidade de arquivos e data mais recente (criacao ou alteracao) de uma pasta.
function Measure-Pasta([string]$Caminho, [int]$LimiteArquivos = 400000) {
    $r = [pscustomobject]@{ Bytes = 0L; Arquivos = 0; MaisRecente = [datetime]::MinValue; Parcial = $false }
    try { $raiz = New-Object IO.DirectoryInfo $Caminho } catch { $r.Parcial = $true; return $r }
    $r.MaisRecente = $raiz.CreationTime
    if ($raiz.LastWriteTime -gt $r.MaisRecente) { $r.MaisRecente = $raiz.LastWriteTime }
    $pilha = New-Object 'System.Collections.Generic.Stack[IO.DirectoryInfo]'
    $pilha.Push($raiz)
    while ($pilha.Count -gt 0) {
        $d = $pilha.Pop()
        try { $itens = $d.GetFileSystemInfos() } catch { $r.Parcial = $true; continue }
        foreach ($i in $itens) {
            $t = $i.LastWriteTime
            if ($i.CreationTime -gt $t) { $t = $i.CreationTime }
            if ($t -gt $r.MaisRecente -and $t -le $script:Hoje.AddDays(1)) { $r.MaisRecente = $t }
            if ($i -is [IO.DirectoryInfo]) {
                if (-not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pilha.Push($i) }
            } else {
                $r.Bytes += $i.Length
                $r.Arquivos++
            }
        }
        if ($r.Arquivos -gt $LimiteArquivos) { $r.Parcial = $true; break }
    }
    return $r
}

function New-Candidato {
    param([string]$Categoria, [string]$Confianca, [long]$Bytes, [string]$Caminho, [string]$Observacao,
          [string]$Acao = 'Quarentena', [int]$Dias = 0, [int]$Arquivos = 0)
    $rec = ($Confianca -eq 'Alta' -and $Acao -ne 'Info')
    return [pscustomobject]@{
        Categoria = $Categoria; Confianca = $Confianca; Bytes = $Bytes; Caminho = $Caminho
        Observacao = $Observacao; Acao = $Acao; Dias = $Dias; Arquivos = $Arquivos
        Recomendado = $rec; Marcado = $rec
    }
}

# Mede a pasta e devolve um candidato, ou nada se ela foi alterada recentemente (sinal de uso).
function Test-PastaCandidata {
    param([string]$Caminho, [string]$Categoria, [string]$Confianca, [string]$Observacao = '',
          [int]$DiasRecencia = $DiasEmUso)
    $m = Measure-Pasta $Caminho
    if ($DiasRecencia -gt 0 -and $m.MaisRecente -gt $script:Hoje.AddDays(-$DiasRecencia)) { return }
    if ($m.Arquivos -eq 0 -and -not $m.Parcial) {
        return New-Candidato -Categoria $Categoria -Confianca 'Alta' -Bytes 0 -Caminho $Caminho `
            -Observacao (('Pasta vazia. ' + $Observacao).Trim())
    }
    $obs = ('Ultima alteracao: {0:dd/MM/yyyy}. {1}' -f $m.MaisRecente, $Observacao).Trim()
    if ($m.Parcial) { $obs += ' Tamanho parcial (sem acesso a parte dos arquivos).' }
    return New-Candidato -Categoria $Categoria -Confianca $Confianca -Bytes $m.Bytes -Caminho $Caminho `
        -Observacao $obs -Arquivos $m.Arquivos
}

# Seguranca extra: so deixa mover itens dentro da unidade C:, fora do Windows e fora das pastas-raiz do sistema.
$script:PastasRaizPermitidas = @('NVIDIA', 'AMD', 'Intel', 'SWSetup', 'Dell')
function Test-PodeMover([string]$Caminho) {
    try { $c = [IO.Path]::GetFullPath($Caminho).TrimEnd('\') } catch { return $false }
    if (-not $c.StartsWith($script:Unidade + '\', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    $proibidos = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:USERPROFILE,
        $env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow'),
        (Join-Path $env:LOCALAPPDATA 'Programs'), (Join-Path $script:Unidade 'Users'), $script:PastaQuarentena) |
        Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') }
    foreach ($p in $proibidos) { if ($c -ieq $p) { return $false } }
    if ($c.StartsWith($env:windir + '\', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ($c.StartsWith($script:PastaQuarentena + '\', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ($c.StartsWith($env:USERPROFILE + '\', [StringComparison]::OrdinalIgnoreCase)) {
        $ok = $c.StartsWith((Join-Path $env:USERPROFILE 'AppData') + '\', [StringComparison]::OrdinalIgnoreCase) -or
              $c.EndsWith('.lnk', [StringComparison]::OrdinalIgnoreCase)
        if (-not $ok) { return $false }
    }
    $partes = $c.Substring(3).Split('\')
    if ($partes.Count -lt 2 -and ($script:PastasRaizPermitidas -notcontains $partes[0])) { return $false }
    return $true
}

# ---------------------------------------------------------------- inventario do que esta instalado/em uso
function Get-ValoresDeSubchaves {
    param([string]$Hive, [string]$Caminho, [string[]]$Valores, [string]$Sufixo = '')
    $h = [Microsoft.Win32.Registry]::LocalMachine
    if ($Hive -eq 'HKCU') { $h = [Microsoft.Win32.Registry]::CurrentUser }
    $raiz = $null
    try { $raiz = $h.OpenSubKey($Caminho) } catch { }
    if (-not $raiz) { return }
    try {
        foreach ($nome in $raiz.GetSubKeyNames()) {
            $k = $null
            try {
                $sub = $nome
                if ($Sufixo) { $sub = "$nome\$Sufixo" }
                $k = $raiz.OpenSubKey($sub)
                if ($k) {
                    $o = [ordered]@{ Chave = $nome }
                    foreach ($v in $Valores) { $o[$v] = $k.GetValue($v) }
                    [pscustomobject]$o
                }
            } catch { } finally { if ($k) { $k.Close() } }
        }
    } finally { $raiz.Close() }
}

function Get-ValoresDaChave([string]$Hive, [string]$Caminho) {
    $h = [Microsoft.Win32.Registry]::LocalMachine
    if ($Hive -eq 'HKCU') { $h = [Microsoft.Win32.Registry]::CurrentUser }
    $k = $null
    try {
        $k = $h.OpenSubKey($Caminho)
        if ($k) { foreach ($n in $k.GetValueNames()) { $k.GetValue($n) } }
    } catch { } finally { if ($k) { $k.Close() } }
}

function Add-CaminhoAoInventario($Inv, [string]$Texto) {
    $p = Get-CaminhoDeTexto $Texto
    if (-not $p) { return }
    $atual = $p.ToLowerInvariant()
    [void]$Inv.Caminhos.Add($atual)
    # a pasta e todas as pastas acima dela ficam marcadas como "em uso"
    try {
        while ($atual -and $atual.Length -gt 3) {
            if (-not $Inv.Ancestrais.Add($atual)) { break }
            $atual = [IO.Path]::GetDirectoryName($atual)
        }
    } catch { }
}

function Add-NomeAoInventario($Inv, [string]$Texto) {
    $n = ConvertTo-NomeSimples $Texto
    if ($n.Length -ge 3) { [void]$Inv.Nomes.Add($n) }
}

function Get-Inventario([scriptblock]$Progresso) {
    $inv = [pscustomobject]@{
        Nomes      = New-Object 'System.Collections.Generic.HashSet[string]'
        Caminhos   = New-Object 'System.Collections.Generic.HashSet[string]'
        Ancestrais = New-Object 'System.Collections.Generic.HashSet[string]'
    }
    & $Progresso 'Lendo a lista de programas instalados...'
    $desinst = @(
        @('HKLM', 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'),
        @('HKLM', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'),
        @('HKCU', 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'),
        @('HKCU', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'))
    foreach ($d in $desinst) {
        foreach ($p in @(Get-ValoresDeSubchaves $d[0] $d[1] @('DisplayName', 'Publisher', 'InstallLocation', 'DisplayIcon', 'UninstallString', 'QuietUninstallString'))) {
            Add-NomeAoInventario $inv $p.DisplayName
            Add-NomeAoInventario $inv $p.Publisher
            if ($p.Chave -notmatch '^\{') { Add-NomeAoInventario $inv $p.Chave }
            foreach ($c in 'InstallLocation', 'DisplayIcon', 'UninstallString', 'QuietUninstallString') { Add-CaminhoAoInventario $inv $p.$c }
        }
    }

    & $Progresso 'Lendo os aplicativos da Microsoft Store...'
    try { foreach ($a in @(Get-AppxPackage -ErrorAction SilentlyContinue)) { Add-NomeAoInventario $inv $a.Name; Add-CaminhoAoInventario $inv $a.InstallLocation } } catch { }

    & $Progresso 'Verificando servicos, drivers e programas em execucao...'
    foreach ($s in @(Get-ValoresDeSubchaves 'HKLM' 'SYSTEM\CurrentControlSet\Services' @('ImagePath'))) { Add-CaminhoAoInventario $inv $s.ImagePath }
    foreach ($s in @(Get-ValoresDeSubchaves 'HKLM' 'SYSTEM\CurrentControlSet\Services' @('ServiceDll') 'Parameters')) { Add-CaminhoAoInventario $inv $s.ServiceDll }
    foreach ($pr in @(Get-Process -ErrorAction SilentlyContinue)) { try { Add-CaminhoAoInventario $inv $pr.Path } catch { } }

    & $Progresso 'Verificando inicializacao, atalhos de programas e caminhos do sistema...'
    foreach ($h in 'HKLM', 'HKCU') {
        foreach ($k in 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
                       'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
            foreach ($v in @(Get-ValoresDaChave $h $k)) { Add-CaminhoAoInventario $inv ([string]$v) }
        }
        foreach ($a in @(Get-ValoresDeSubchaves $h 'SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths' @('', 'Path'))) {
            Add-CaminhoAoInventario $inv $a.''
            Add-CaminhoAoInventario $inv $a.Path
        }
    }
    foreach ($alvo in 'Machine', 'User') {
        $path = [Environment]::GetEnvironmentVariable('Path', $alvo)
        if ($path) { foreach ($x in $path.Split(';')) { Add-CaminhoAoInventario $inv $x } }
    }

    & $Progresso 'Verificando tarefas agendadas...'
    try {
        foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
            foreach ($a in @($t.Actions)) {
                if ($a.PSObject.Properties['Execute']) {
                    Add-CaminhoAoInventario $inv $a.Execute
                    Add-CaminhoAoInventario $inv $a.Arguments
                }
            }
        }
    } catch { }

    & $Progresso 'Verificando componentes registrados no Windows (pode levar alguns segundos)...'
    $clsid = @(@('HKLM', 'SOFTWARE\Classes\CLSID'), @('HKLM', 'SOFTWARE\WOW6432Node\Classes\CLSID'), @('HKCU', 'SOFTWARE\Classes\CLSID'))
    foreach ($c in $clsid) {
        foreach ($suf in 'InprocServer32', 'LocalServer32') {
            foreach ($x in @(Get-ValoresDeSubchaves $c[0] $c[1] @('') $suf)) { Add-CaminhoAoInventario $inv $x.'' }
        }
    }
    return $inv
}

function Test-NomeConhecido([string]$NomeSimples, $Inv) {
    if ($NomeSimples.Length -lt 3) { return $true }   # nome curto demais: nao arrisca
    if ($Inv.Nomes.Contains($NomeSimples)) { return $true }
    foreach ($x in $Inv.Nomes) {
        if ($x.Contains($NomeSimples)) { return $true }
        if ($x.Length -ge 4 -and $NomeSimples.Contains($x)) { return $true }
    }
    return $false
}

# ---------------------------------------------------------------- detectores
function Get-RestosEmPasta {
    param([string]$Container, [string]$Tipo, $Inv)
    if (-not (Test-Path -LiteralPath $Container -PathType Container)) { return }
    switch ($Tipo) {
        'ProgramFiles' { $conf = 'Media'; $cat = 'Resto de programa'; $obs = 'Nenhum programa instalado usa esta pasta.' }
        'ProgramData'  { $conf = 'Baixa'; $cat = 'Resto de programa (dados)'; $obs = 'Pode conter dados ou licencas. Confira antes.' }
        'AppData'      { $conf = 'Baixa'; $cat = 'Resto de programa (configuracoes)'; $obs = 'Pode conter configuracoes ou jogos salvos. Confira antes.' }
        'JogosLauncher'{ $conf = 'Media'; $cat = 'Resto de jogo'; $obs = 'Nenhum jogo instalado usa esta pasta.' }
        default        { $conf = 'Baixa'; $cat = 'Resto de jogo'; $obs = 'Jogo sem registro de instalacao (pode ser jogo portatil).' }
    }
    try { $filhas = (New-Object IO.DirectoryInfo $Container).GetDirectories() } catch { return }
    foreach ($d in $filhas) {
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $n = ConvertTo-NomeSimples $d.Name
        if (Test-Protegido $n) { continue }
        $low = $d.FullName.ToLowerInvariant()
        if ($Inv.Ancestrais.Contains($low) -or $Inv.Caminhos.Contains($low)) { continue }
        if (Test-NomeConhecido $n $Inv) { continue }
        $c = $conf; $o = $obs
        if ($n -match 'postgre|mysql|mariadb|mongo|sqlserver|firebird|redis') {
            $c = 'Baixa'; $o = 'Pode conter BANCOS DE DADOS. So remova se tiver certeza de que nao precisa dos dados.'
        }
        Test-PastaCandidata -Caminho $d.FullName -Categoria $cat -Confianca $c -Observacao $o
    }
}

function Get-RestosSteam {
    $steam = $null
    try { $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch { }
    if (-not $steam) { try { $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction Stop).InstallPath } catch { } }
    if (-not $steam) { return }
    $steam = ($steam -replace '/', '\').TrimEnd('\')
    $bibliotecas = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [void]$bibliotecas.Add($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        $txt = Get-Content -LiteralPath $vdf -Raw
        foreach ($m in [regex]::Matches($txt, '"(?:path|\d+)"\s+"([a-zA-Z]:\\\\[^"]*)"')) {
            [void]$bibliotecas.Add((($m.Groups[1].Value -replace '\\\\', '\').TrimEnd('\')))
        }
    }
    foreach ($lib in $bibliotecas) {
        if (-not $lib.StartsWith($script:Unidade, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $sa = Join-Path $lib 'steamapps'
        if (-not (Test-Path -LiteralPath $sa)) { continue }
        $ids = New-Object 'System.Collections.Generic.HashSet[string]'
        $dirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $manifestos = @(Get-ChildItem -LiteralPath $sa -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)
        foreach ($mf in $manifestos) {
            if ($mf.Name -match 'appmanifest_(\d+)\.acf') { [void]$ids.Add($Matches[1]) }
            $m = [regex]::Match((Get-Content -LiteralPath $mf.FullName -Raw), '"installdir"\s+"([^"]+)"')
            if ($m.Success) { [void]$dirs.Add($m.Groups[1].Value) }
        }
        $conf = 'Alta'
        if ($manifestos.Count -eq 0) { $conf = 'Media' }
        $comum = Join-Path $sa 'common'
        if (Test-Path -LiteralPath $comum) {
            foreach ($d in @(Get-ChildItem -LiteralPath $comum -Directory -ErrorAction SilentlyContinue)) {
                if ($dirs.Contains($d.Name)) { continue }
                Test-PastaCandidata -Caminho $d.FullName -Categoria 'Jogo Steam desinstalado' -Confianca $conf `
                    -Observacao 'A Steam nao tem mais este jogo instalado.' -DiasRecencia 2
            }
        }
        foreach ($sub in @(@('workshop\content', 'Mods da Steam de jogo desinstalado'),
                           @('shadercache', 'Cache de shader de jogo desinstalado'),
                           @('downloading', 'Download da Steam abandonado'))) {
            $pasta = Join-Path $sa $sub[0]
            if (-not (Test-Path -LiteralPath $pasta)) { continue }
            foreach ($d in @(Get-ChildItem -LiteralPath $pasta -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Name -notmatch '^\d+$' -or $ids.Contains($d.Name)) { continue }
                Test-PastaCandidata -Caminho $d.FullName -Categoria $sub[1] -Confianca $conf `
                    -Observacao "Jogo Steam (id $($d.Name)) nao esta instalado." -DiasRecencia 2
            }
        }
    }
}

function Get-RestosEpic {
    $dirMan = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $dirMan)) { return }
    $instalados = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($f in @(Get-ChildItem -LiteralPath $dirMan -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
        try {
            $j = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
            if ($j.InstallLocation) { [void]$instalados.Add((($j.InstallLocation -replace '/', '\').TrimEnd('\'))) }
        } catch { }
    }
    $dat = Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'
    if (Test-Path -LiteralPath $dat) {
        try {
            $j = Get-Content -LiteralPath $dat -Raw | ConvertFrom-Json
            foreach ($i in @($j.InstallationList)) { if ($i.InstallLocation) { [void]$instalados.Add((($i.InstallLocation -replace '/', '\').TrimEnd('\'))) } }
        } catch { }
    }
    $raizes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [void]$raizes.Add((Join-Path $env:ProgramFiles 'Epic Games'))
    foreach ($i in $instalados) { $pai = Split-Path $i -Parent; if ((Split-Path $pai -Leaf) -eq 'Epic Games') { [void]$raizes.Add($pai) } }
    $conf = 'Alta'
    if ($instalados.Count -eq 0) { $conf = 'Media' }
    foreach ($r in $raizes) {
        if (-not $r.StartsWith($script:Unidade, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -in @('Launcher', 'DirectXRedist', 'Epic Online Services') -or $d.Name -like 'UE_*') { continue }
            if ($instalados.Contains($d.FullName)) { continue }
            Test-PastaCandidata -Caminho $d.FullName -Categoria 'Jogo Epic desinstalado' -Confianca $conf `
                -Observacao 'A Epic Games nao tem mais este jogo instalado.' -DiasRecencia 2
        }
    }
}

function Get-InstaladoresDeDriver {
    $lista = @(@('NVIDIA', 'Alta', 'Instalador de driver NVIDIA ja extraido; o driver continua instalado.'),
               @('AMD', 'Alta', 'Instalador de driver AMD ja extraido; o driver continua instalado.'),
               @('Intel', 'Media', 'Arquivos de instalacao/logs de drivers Intel.'),
               @('SWSetup', 'Media', 'Instaladores de drivers HP ja extraidos.'),
               @('Dell', 'Media', 'Instaladores de drivers Dell ja extraidos.'))
    foreach ($x in $lista) {
        $p = Join-Path ($script:Unidade + '\') $x[0]
        if (Test-Path -LiteralPath $p -PathType Container) {
            Test-PastaCandidata -Caminho $p -Categoria 'Instalador de driver extraido' -Confianca $x[1] -Observacao $x[2] -DiasRecencia 2
        }
    }
}

function Get-AtalhosQuebrados {
    $shell = New-Object -ComObject WScript.Shell
    $pastas = @(
        @([Environment]::GetFolderPath('Desktop'), $false),
        @([Environment]::GetFolderPath('CommonDesktopDirectory'), $false),
        @([Environment]::GetFolderPath('StartMenu'), $true),
        @([Environment]::GetFolderPath('CommonStartMenu'), $true))
    foreach ($p in $pastas) {
        if (-not $p[0] -or -not (Test-Path -LiteralPath $p[0])) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $p[0] -Filter '*.lnk' -File -Recurse:$p[1] -ErrorAction SilentlyContinue)) {
            try { $alvo = $shell.CreateShortcut($f.FullName).TargetPath } catch { continue }
            if (-not $alvo -or $alvo -notmatch '^[a-zA-Z]:\\') { continue }
            if (-not (Test-Path -LiteralPath $alvo.Substring(0, 3))) { continue }   # unidade ausente (ex.: HD externo)
            if (Test-Path -LiteralPath $alvo) { continue }
            # atalhos de programas 32 bits as vezes apontam para "Program Files" em vez de "Program Files (x86)"
            $alt = $null
            if ($env:ProgramFiles -and ${env:ProgramFiles(x86)}) {
                if ($alvo.StartsWith($env:ProgramFiles + '\', [StringComparison]::OrdinalIgnoreCase)) { $alt = ${env:ProgramFiles(x86)} + $alvo.Substring($env:ProgramFiles.Length) }
                elseif ($alvo.StartsWith(${env:ProgramFiles(x86)} + '\', [StringComparison]::OrdinalIgnoreCase)) { $alt = $env:ProgramFiles + $alvo.Substring(${env:ProgramFiles(x86)}.Length) }
            }
            if ($alt -and (Test-Path -LiteralPath $alt)) { continue }
            New-Candidato -Categoria 'Atalho quebrado' -Confianca 'Alta' -Bytes $f.Length -Caminho $f.FullName `
                -Observacao "Aponta para algo que nao existe mais: $alvo"
        }
        if ($p[1]) {
            # pastas vazias no Menu Iniciar
            foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $p[0] 'Programs') -Directory -Recurse -ErrorAction SilentlyContinue)) {
                if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if (@(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }).Count -eq 0) {
                    New-Candidato -Categoria 'Pasta vazia no Menu Iniciar' -Confianca 'Alta' -Bytes 0 -Caminho $d.FullName -Observacao 'Pasta vazia.'
                }
            }
        }
    }
}

function Get-Temporarios {
    $alvos = @(
        @($env:TEMP, 'Arquivos temporarios do usuario', $DiasTemporarios),
        @((Join-Path $env:windir 'Temp'), 'Arquivos temporarios do Windows', $DiasTemporarios),
        @((Join-Path $env:LOCALAPPDATA 'CrashDumps'), 'Despejos de erro de programas', 0),
        @((Join-Path $env:windir 'Minidump'), 'Despejos de erro de tela azul', 0),
        @((Join-Path $env:windir 'MEMORY.DMP'), 'Despejo de memoria de tela azul', 0),
        @((Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'), 'Relatorios de erro do Windows', 0),
        @((Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue'), 'Relatorios de erro do Windows', 0),
        @((Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER\ReportArchive'), 'Relatorios de erro do Windows', 0),
        @((Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER\ReportQueue'), 'Relatorios de erro do Windows', 0))
    foreach ($a in $alvos) {
        if (-not $a[0] -or -not (Test-Path -LiteralPath $a[0])) { continue }
        $r = Invoke-Temporarios -Caminho $a[0] -Dias $a[2]
        if ($r.Arquivos -eq 0) { continue }
        $obs = 'Sera apagado definitivamente (nao vai para a quarentena).'
        if ($a[2] -gt 0) { $obs = "Arquivos com mais de $($a[2]) dias. $obs" }
        New-Candidato -Categoria $a[1] -Confianca 'Alta' -Bytes $r.Bytes -Caminho $a[0] -Observacao "$($r.Arquivos) arquivos. $obs" `
            -Acao 'Apagar' -Dias $a[2] -Arquivos $r.Arquivos
    }
}

function Get-SobrasDoWindows {
    foreach ($n in 'Windows.old', '$Windows.~BT', '$Windows.~WS') {
        $p = Join-Path ($script:Unidade + '\') $n
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $m = Measure-Pasta $p 200000
        New-Candidato -Categoria 'Sobra de atualizacao do Windows' -Confianca '-' -Bytes $m.Bytes -Caminho $p -Acao 'Info' `
            -Observacao 'So informativo. Remova pelo botao "Limpeza de Disco do Windows" > "Limpar arquivos do sistema".'
    }
    $sd = Join-Path $env:windir 'SoftwareDistribution\Download'
    if (Test-Path -LiteralPath $sd) {
        $m = Measure-Pasta $sd 200000
        if ($m.Bytes -gt 100MB) {
            New-Candidato -Categoria 'Arquivos do Windows Update' -Confianca '-' -Bytes $m.Bytes -Caminho $sd -Acao 'Info' `
                -Observacao 'So informativo. Remova pela Limpeza de Disco do Windows ("Limpeza do Windows Update").'
        }
    }
}

# ---------------------------------------------------------------- analise completa
function Invoke-Analise([scriptblock]$Progresso) {
    if (-not $Progresso) { $Progresso = { param($m) } }
    $script:Hoje = Get-Date
    $res = New-Object 'System.Collections.Generic.List[object]'
    $add = { param($itens) foreach ($i in @($itens)) { if ($i) { $res.Add($i) } } }

    $inv = Get-Inventario $Progresso

    & $Progresso 'Procurando restos de jogos da Steam...'
    & $add (Get-RestosSteam)
    & $Progresso 'Procurando restos de jogos da Epic Games...'
    & $add (Get-RestosEpic)
    & $Progresso 'Procurando instaladores de driver ja extraidos...'
    & $add (Get-InstaladoresDeDriver)

    $u = $script:Unidade + '\'
    $containers = @(
        @($env:ProgramFiles, 'ProgramFiles'), @(${env:ProgramFiles(x86)}, 'ProgramFiles'),
        @((Join-Path $env:LOCALAPPDATA 'Programs'), 'ProgramFiles'),
        @($env:ProgramData, 'ProgramData'),
        @($env:APPDATA, 'AppData'), @($env:LOCALAPPDATA, 'AppData'), @((Join-Path $env:USERPROFILE 'AppData\LocalLow'), 'AppData'),
        @((Join-Path ${env:ProgramFiles(x86)} 'GOG Galaxy\Games'), 'JogosLauncher'),
        @((Join-Path $u 'GOG Games'), 'JogosLauncher'),
        @((Join-Path $env:ProgramFiles 'EA Games'), 'JogosLauncher'),
        @((Join-Path ${env:ProgramFiles(x86)} 'Origin Games'), 'JogosLauncher'),
        @((Join-Path ${env:ProgramFiles(x86)} 'Ubisoft\Ubisoft Game Launcher\games'), 'JogosLauncher'),
        @((Join-Path $u 'Riot Games'), 'JogosLauncher'),
        @((Join-Path $u 'Games'), 'Jogos'))
    foreach ($c in $containers) {
        if (-not $c[0] -or -not $c[0].StartsWith($u, [StringComparison]::OrdinalIgnoreCase)) { continue }
        & $Progresso "Procurando restos em $($c[0])..."
        & $add (Get-RestosEmPasta -Container $c[0] -Tipo $c[1] -Inv $inv)
    }

    & $Progresso 'Procurando atalhos quebrados...'
    & $add (Get-AtalhosQuebrados)
    & $Progresso 'Medindo arquivos temporarios e despejos de erro...'
    & $add (Get-Temporarios)
    & $Progresso 'Medindo sobras de atualizacoes do Windows...'
    & $add (Get-SobrasDoWindows)

    $ordem = @{ 'Alta' = 0; 'Media' = 1; 'Baixa' = 2; '-' = 3 }
    return @($res | Sort-Object @{ e = { $ordem[$_.Confianca] } }, Categoria, @{ e = { $_.Bytes }; Descending = $true })
}

# ---------------------------------------------------------------- limpeza, quarentena e restauracao
# Conta (ou apaga, com -Apagar) arquivos mais antigos que N dias dentro de uma pasta de temporarios.
function Invoke-Temporarios {
    param([string]$Caminho, [int]$Dias, [switch]$Apagar)
    $limite = (Get-Date).AddDays(-$Dias)
    $r = [pscustomobject]@{ Bytes = 0L; Arquivos = 0; Falhas = 0 }
    $arquivos = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
    $pastas = New-Object 'System.Collections.Generic.List[IO.DirectoryInfo]'
    if (Test-Path -LiteralPath $Caminho -PathType Leaf) {
        $arquivos.Add((New-Object IO.FileInfo $Caminho))
    } elseif (Test-Path -LiteralPath $Caminho -PathType Container) {
        $pilha = New-Object 'System.Collections.Generic.Stack[IO.DirectoryInfo]'
        $pilha.Push((New-Object IO.DirectoryInfo $Caminho))
        while ($pilha.Count -gt 0) {
            $d = $pilha.Pop()
            try { $itens = $d.GetFileSystemInfos() } catch { continue }
            foreach ($i in $itens) {
                if ($i -is [IO.DirectoryInfo]) {
                    if (-not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pilha.Push($i); $pastas.Add($i) }
                } else { $arquivos.Add($i) }
            }
        }
    }
    foreach ($f in $arquivos) {
        $t = $f.LastWriteTime
        if ($f.CreationTime -gt $t) { $t = $f.CreationTime }
        if ($Dias -gt 0 -and $t -gt $limite) { continue }
        $tam = $f.Length
        if ($Apagar) {
            try {
                if ($f.IsReadOnly) { $f.IsReadOnly = $false }
                $f.Delete()
                $r.Bytes += $tam; $r.Arquivos++
            } catch { $r.Falhas++ }
        } else { $r.Bytes += $tam; $r.Arquivos++ }
    }
    if ($Apagar) {
        foreach ($d in @($pastas | Sort-Object { $_.FullName.Length } -Descending)) {
            if ($Dias -gt 0 -and $d.CreationTime -gt $limite) { continue }
            try { [IO.Directory]::Delete($d.FullName, $false) } catch { }   # so apaga se estiver vazia
        }
    }
    return $r
}

function Invoke-Limpeza {
    param([object[]]$Itens, [scriptblock]$Progresso)
    if (-not $Progresso) { $Progresso = { param($m) } }
    $resultados = New-Object 'System.Collections.Generic.List[object]'
    # pastas mais profundas primeiro, para que uma pasta-mae marcada nao "engula" a filha antes
    $mover = @($Itens | Where-Object { $_.Acao -eq 'Quarentena' } | Sort-Object { $_.Caminho.Length } -Descending)
    $apagar = @($Itens | Where-Object { $_.Acao -eq 'Apagar' })
    $lote = $null
    if ($mover.Count -gt 0) {
        Write-Historico "Inicio da limpeza: $($mover.Count) itens para a quarentena, $($apagar.Count) grupos de temporarios."
        $lote = Join-Path $script:PastaQuarentena (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
        New-Item -ItemType Directory -Path $lote -Force | Out-Null
    }
    $manifesto = $null
    if ($lote) { $manifesto = Join-Path $lote 'manifesto.csv' }
    $n = 0
    foreach ($it in $mover) {
        $n++
        & $Progresso ('Movendo para a quarentena ({0}/{1}): {2}' -f $n, $mover.Count, $it.Caminho)
        $r = [pscustomobject]@{ Item = $it; Ok = $false; Mensagem = ''; Liberado = 0L }
        try {
            if (-not (Test-PodeMover $it.Caminho)) { throw 'Caminho protegido pela ferramenta; nao foi movido.' }
            if (-not (Test-Path -LiteralPath $it.Caminho)) { throw 'Nao existe mais (talvez ja tenha saido junto com outra pasta).' }
            $destino = Join-Path $lote ('{0:D4}_{1}' -f $n, (Split-Path $it.Caminho -Leaf))
            if (Test-Path -LiteralPath $it.Caminho -PathType Container) { [IO.Directory]::Move($it.Caminho, $destino) }
            else { [IO.File]::Move($it.Caminho, $destino) }
            [pscustomobject]@{ Original = $it.Caminho; NaQuarentena = $destino; Bytes = $it.Bytes; Categoria = $it.Categoria
                Data = (Get-Date -Format 'dd/MM/yyyy HH:mm'); Situacao = 'Na quarentena' } |
                Export-Csv -LiteralPath $manifesto -Append -NoTypeInformation -Delimiter ';' -Encoding UTF8
            $r.Ok = $true; $r.Mensagem = 'Movido para a quarentena'
            Write-Historico "QUARENTENA  $($it.Caminho)  ->  $destino"
        } catch {
            $r.Mensagem = Get-MensagemErro $_
            Write-Historico "FALHOU      $($it.Caminho)  ($($r.Mensagem))"
        }
        $resultados.Add($r)
    }
    if ($lote -and -not (Test-Path -LiteralPath $manifesto)) { Remove-Item -LiteralPath $lote -Recurse -Force -ErrorAction SilentlyContinue }
    foreach ($it in $apagar) {
        & $Progresso "Apagando temporarios: $($it.Caminho)"
        $r = [pscustomobject]@{ Item = $it; Ok = $false; Mensagem = ''; Liberado = 0L }
        try {
            $x = Invoke-Temporarios -Caminho $it.Caminho -Dias $it.Dias -Apagar
            $r.Ok = $true; $r.Liberado = $x.Bytes
            $r.Mensagem = '{0} arquivos apagados ({1}); {2} em uso ficaram.' -f $x.Arquivos, (Format-Tamanho $x.Bytes), $x.Falhas
            Write-Historico "APAGADO     $($it.Caminho)  $($r.Mensagem)"
        } catch { $r.Mensagem = Get-MensagemErro $_ }
        $resultados.Add($r)
    }
    return $resultados
}

function Get-Lotes {
    if (-not (Test-Path -LiteralPath $script:PastaQuarentena)) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $script:PastaQuarentena -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $m = Join-Path $d.FullName 'manifesto.csv'
        if (-not (Test-Path -LiteralPath $m)) { continue }
        $linhas = @(Import-Csv -LiteralPath $m -Delimiter ';' -Encoding UTF8)
        $ativas = @($linhas | Where-Object { $_.Situacao -eq 'Na quarentena' })
        $bytes = 0L; foreach ($l in $ativas) { $bytes += [long]$l.Bytes }
        [pscustomobject]@{ Pasta = $d.FullName; Nome = $d.Name; Linhas = $linhas; Itens = $ativas.Count; Bytes = $bytes }
    }
}

function Restore-Lote([string]$Lote) {
    $m = Join-Path $Lote 'manifesto.csv'
    $linhas = @(Import-Csv -LiteralPath $m -Delimiter ';' -Encoding UTF8)
    $falhas = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $linhas) {
        if ($l.Situacao -ne 'Na quarentena') { continue }
        try {
            if (Test-Path -LiteralPath $l.Original) { throw 'ja existe algo no lugar original' }
            if (-not (Test-Path -LiteralPath $l.NaQuarentena)) { throw 'item nao encontrado na quarentena' }
            $pai = Split-Path $l.Original -Parent
            if (-not (Test-Path -LiteralPath $pai)) { New-Item -ItemType Directory -Path $pai -Force | Out-Null }
            if (Test-Path -LiteralPath $l.NaQuarentena -PathType Container) { [IO.Directory]::Move($l.NaQuarentena, $l.Original) }
            else { [IO.File]::Move($l.NaQuarentena, $l.Original) }
            $l.Situacao = 'Restaurado'
            Write-Historico "RESTAURADO  $($l.Original)"
        } catch { $falhas.Add("$($l.Original): $(Get-MensagemErro $_)") }
    }
    $linhas | Export-Csv -LiteralPath $m -NoTypeInformation -Delimiter ';' -Encoding UTF8
    if (@($linhas | Where-Object { $_.Situacao -eq 'Na quarentena' }).Count -eq 0) {
        Remove-Item -LiteralPath $Lote -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $falhas
}

function Remove-Lote([string]$Lote) {
    if (-not $Lote.StartsWith($script:PastaQuarentena + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Pasta fora da quarentena.' }
    Remove-Item -LiteralPath $Lote -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $Lote) { cmd.exe /c "rd /s /q `"\\?\$Lote`"" | Out-Null }
    Write-Historico "LOTE APAGADO DEFINITIVAMENTE  $Lote"
    return -not (Test-Path -LiteralPath $Lote)
}

function Export-Relatorio($Lista, [string]$Arquivo) {
    $Lista | Select-Object Categoria, Confianca, @{ n = 'TamanhoMB'; e = { [math]::Round($_.Bytes / 1MB, 1) } }, Caminho, Acao, Observacao |
        Export-Csv -LiteralPath $Arquivo -NoTypeInformation -Delimiter ';' -Encoding UTF8
}

# ---------------------------------------------------------------- janela principal
function New-Botao([string]$Texto, [int]$Largura = 150) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $Texto; $b.Width = $Largura; $b.Height = 32; $b.Margin = New-Object Windows.Forms.Padding(4)
    return $b
}

function Set-Ocupado([bool]$Sim) {
    foreach ($b in $script:UI.Botoes) { $b.Enabled = -not $Sim }
    if ($Sim) { $script:UI.Form.Cursor = [Windows.Forms.Cursors]::WaitCursor } else { $script:UI.Form.Cursor = [Windows.Forms.Cursors]::Default }
}

function Set-Status([string]$Texto) {
    $script:UI.Status.Text = $Texto
    [Windows.Forms.Application]::DoEvents()
}

function Sync-Marcados { foreach ($it in $script:UI.Lista.Items) { $it.Tag.Marcado = $it.Checked } }

function Update-Total {
    $n = 0; $b = 0L
    foreach ($it in $script:UI.Lista.Items) { if ($it.Checked -and $it.Tag.Acao -ne 'Info') { $n++; $b += $it.Tag.Bytes } }
    $script:UI.Total.Text = 'Selecionados: {0} itens  -  {1}' -f $n, (Format-Tamanho $b)
}

function Update-Lista {
    $lv = $script:UI.Lista
    $script:Preenchendo = $true
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($c in $script:Candidatos) {
        $it = New-Object Windows.Forms.ListViewItem($c.Categoria)
        $conf = $c.Confianca
        if ($conf -eq 'Media') { $conf = 'Média' }
        [void]$it.SubItems.Add($conf)
        [void]$it.SubItems.Add((Format-Tamanho $c.Bytes))
        [void]$it.SubItems.Add($c.Caminho)
        [void]$it.SubItems.Add($c.Observacao)
        $it.Tag = $c
        switch ($c.Confianca) {
            'Alta'  { $it.ForeColor = [Drawing.Color]::DarkGreen }
            'Baixa' { $it.ForeColor = [Drawing.Color]::FromArgb(160, 80, 0) }
            '-'     { $it.ForeColor = [Drawing.Color]::Gray }
        }
        $it.Checked = [bool]$c.Marcado
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $script:Preenchendo = $false
    Update-Total
}

function Show-Mensagem([string]$Texto, [string]$Icone = 'Information', [string]$Botoes = 'OK') {
    return [Windows.Forms.MessageBox]::Show($Texto, 'Nexo Cleaner', $Botoes, $Icone)
}

function Open-Local {
    $sel = $script:UI.Lista.SelectedItems
    if ($sel.Count -eq 0) { Show-Mensagem 'Selecione (clique) um item da lista primeiro.'; return }
    $p = $sel[0].Tag.Caminho
    if (Test-Path -LiteralPath $p) { Start-Process explorer.exe "/select,`"$p`"" }
    else { Show-Mensagem 'Esse item nao existe mais.' }
}

function Invoke-CliqueAnalisar {
    Set-Ocupado $true
    try {
        $script:Candidatos = @(Invoke-Analise -Progresso { param($m) Set-Status $m })
        Update-Lista
        $total = 0L; $rec = 0L
        foreach ($c in $script:Candidatos) { if ($c.Acao -ne 'Info') { $total += $c.Bytes; if ($c.Recomendado) { $rec += $c.Bytes } } }
        Set-Status ('Analise concluida: {0} itens encontrados ({1}). Ja marcados os de confianca Alta ({2}). Confira e clique em "Limpar selecionados".' -f `
            $script:Candidatos.Count, (Format-Tamanho $total), (Format-Tamanho $rec))
    } catch {
        Set-Status 'Erro na analise.'
        Show-Mensagem ("Erro durante a analise:`n`n" + $_.Exception.Message) 'Error' | Out-Null
    } finally { Set-Ocupado $false }
}

function Invoke-CliqueLimpar {
    Sync-Marcados
    $sel = @($script:Candidatos | Where-Object { $_.Marcado -and $_.Acao -ne 'Info' })
    if ($sel.Count -eq 0) { Show-Mensagem 'Nenhum item marcado.' | Out-Null; return }
    $mov = @($sel | Where-Object { $_.Acao -eq 'Quarentena' })
    $apa = @($sel | Where-Object { $_.Acao -eq 'Apagar' })
    $bytes = 0L; foreach ($s in $sel) { $bytes += $s.Bytes }
    $txt = "Voce vai limpar $($sel.Count) itens ($(Format-Tamanho $bytes)).`n`n" +
           "- $($mov.Count) pastas/atalhos vao para a quarentena em $($script:PastaQuarentena). Podem ser restaurados pelo botao 'Quarentena...'. O espaco so e liberado quando voce esvaziar a quarentena.`n" +
           "- $($apa.Count) grupos de arquivos temporarios/erros serao apagados definitivamente.`n`n" +
           'Feche programas e jogos antes. Deseja continuar?'
    if ((Show-Mensagem $txt 'Warning' 'YesNo') -ne 'Yes') { return }
    Set-Ocupado $true
    try {
        $res = @(Invoke-Limpeza -Itens $sel -Progresso { param($m) Set-Status $m })
        $ok = @($res | Where-Object { $_.Ok })
        $falhas = @($res | Where-Object { -not $_.Ok })
        $liberado = 0L; foreach ($r in $ok) { $liberado += $r.Liberado }
        $okItens = @($ok | ForEach-Object { $_.Item })
        $script:Candidatos = @($script:Candidatos | Where-Object { $okItens -notcontains $_ })
        Update-Lista
        $msg = "Concluido.`n`n- Itens tratados: $($ok.Count)`n- Espaco liberado agora (temporarios): $(Format-Tamanho $liberado)`n" +
               "- Itens na quarentena: $(@($ok | Where-Object { $_.Item.Acao -eq 'Quarentena' }).Count) (use o PC normalmente por alguns dias; se nada faltar, esvazie a quarentena)."
        if ($falhas.Count -gt 0) {
            $msg += "`n`nNao foi possivel tratar $($falhas.Count) itens (geralmente estao em uso):`n" +
                (($falhas | Select-Object -First 12 | ForEach-Object { "- $($_.Item.Caminho)`n    $($_.Mensagem)" }) -join "`n")
            if ($falhas.Count -gt 12) { $msg += "`n... e mais $($falhas.Count - 12)." }
        }
        Set-Status 'Limpeza concluida. Detalhes em historico.txt dentro da pasta de quarentena.'
        Show-Mensagem $msg | Out-Null
    } catch {
        Show-Mensagem ("Erro durante a limpeza:`n`n" + $_.Exception.Message) 'Error' | Out-Null
    } finally { Set-Ocupado $false }
}

function Invoke-CliqueExportar {
    Sync-Marcados
    if (-not $script:Candidatos -or $script:Candidatos.Count -eq 0) { Show-Mensagem 'Faca a analise primeiro.' | Out-Null; return }
    $dlg = New-Object Windows.Forms.SaveFileDialog
    $dlg.Filter = 'Planilha CSV (*.csv)|*.csv'
    $dlg.FileName = 'relatorio-limpeza-{0:yyyy-MM-dd}.csv' -f (Get-Date)
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    if ($dlg.ShowDialog() -eq 'OK') {
        Export-Relatorio $script:Candidatos $dlg.FileName
        Show-Mensagem "Relatorio salvo em:`n$($dlg.FileName)" | Out-Null
    }
}

function Show-Janela {
    $script:UI = @{ Botoes = @() }
    $script:Candidatos = @()
    $admin = Test-Administrador

    $form = New-Object Windows.Forms.Form
    $form.Text = 'Nexo Cleaner - Unidade ' + $script:Unidade
    if (-not $admin) { $form.Text += '   (SEM administrador: analise e limpeza parciais)' }
    $form.Size = New-Object Drawing.Size(1250, 740)
    $form.MinimumSize = New-Object Drawing.Size(900, 500)
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object Drawing.Font('Segoe UI', 9)
    $script:UI.Form = $form

    $topo = New-Object Windows.Forms.Panel
    $topo.Dock = 'Top'; $topo.Height = 78; $topo.Padding = New-Object Windows.Forms.Padding(10, 8, 10, 6)
    $info = New-Object Windows.Forms.Label
    $info.Dock = 'Fill'
    $info.Text = "1) Clique em Analisar.  2) Confira a lista (duplo clique abre o local).  3) Clique em Limpar selecionados.`n" +
                 "Alta (verde) = resto quase certo, ja vem marcado.   Média = provavel resto, confira.   Baixa (laranja) = pode ter configuracoes ou jogos salvos.   Cinza = so informativo.`n" +
                 "Pastas e atalhos vao para a quarentena e podem ser restaurados. Temporarios sao apagados de vez."
    $btnAnalisar = New-Botao 'Analisar' 160
    $btnAnalisar.Dock = 'Right'
    $btnAnalisar.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
    $topo.Controls.Add($btnAnalisar); $topo.Controls.Add($info); $info.BringToFront()

    $lv = New-Object Windows.Forms.ListView
    $lv.View = [Windows.Forms.View]::Details
    $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false; $lv.MultiSelect = $false
    $lv.Dock = 'Fill'
    [void]$lv.Columns.Add('Categoria', 230)
    [void]$lv.Columns.Add('Confiança', 75)
    [void]$lv.Columns.Add('Tamanho', 85, [Windows.Forms.HorizontalAlignment]::Right)
    [void]$lv.Columns.Add('Caminho', 480)
    [void]$lv.Columns.Add('Observação', 420)
    $script:UI.Lista = $lv

    $rodape = New-Object Windows.Forms.Panel
    $rodape.Dock = 'Bottom'; $rodape.Height = 96
    $status = New-Object Windows.Forms.Label
    $status.Dock = 'Top'; $status.Height = 22; $status.Padding = New-Object Windows.Forms.Padding(10, 4, 10, 0)
    $status.Text = 'Pronto. Clique em Analisar.'
    $script:UI.Status = $status
    $total = New-Object Windows.Forms.Label
    $total.Dock = 'Top'; $total.Height = 22; $total.Padding = New-Object Windows.Forms.Padding(10, 2, 10, 0)
    $total.Font = New-Object Drawing.Font('Segoe UI', 9, [Drawing.FontStyle]::Bold)
    $script:UI.Total = $total
    $fluxo = New-Object Windows.Forms.FlowLayoutPanel
    $fluxo.Dock = 'Fill'; $fluxo.Padding = New-Object Windows.Forms.Padding(6, 2, 6, 2)
    $btnRec = New-Botao 'Marcar recomendados'
    $btnNada = New-Botao 'Desmarcar tudo' 120
    $btnAbrir = New-Botao 'Abrir local' 110
    $btnExp = New-Botao 'Exportar relatório...' 145
    $btnQuar = New-Botao 'Quarentena...' 120
    $btnDisco = New-Botao 'Limpeza de Disco do Windows' 200
    $btnLimpar = New-Botao 'Limpar selecionados' 180
    $btnLimpar.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
    foreach ($b in $btnRec, $btnNada, $btnAbrir, $btnExp, $btnQuar, $btnDisco, $btnLimpar) { $fluxo.Controls.Add($b) }
    $rodape.Controls.Add($fluxo); $rodape.Controls.Add($total); $rodape.Controls.Add($status)
    $fluxo.BringToFront()
    $script:UI.Botoes = @($btnAnalisar, $btnRec, $btnNada, $btnAbrir, $btnExp, $btnQuar, $btnDisco, $btnLimpar)

    $form.Controls.Add($lv); $form.Controls.Add($topo); $form.Controls.Add($rodape)
    $lv.BringToFront()
    Update-Total

    # eventos
    $lv.Add_ItemCheck({ param($s, $e)
        $t = $s.Items[$e.Index].Tag
        if ($t -and $t.Acao -eq 'Info') { $e.NewValue = $e.CurrentValue }
    })
    $lv.Add_ItemChecked({ if (-not $script:Preenchendo) { Update-Total } })
    $lv.Add_DoubleClick({ Open-Local })
    $lv.Add_ColumnClick({ param($s, $e)
        Sync-Marcados
        $script:OrdemDesc = -not $script:OrdemDesc
        $chave = switch ($e.Column) { 0 { 'Categoria' } 1 { 'Confianca' } 2 { 'Bytes' } 3 { 'Caminho' } default { 'Observacao' } }
        $script:Candidatos = @($script:Candidatos | Sort-Object $chave -Descending:$script:OrdemDesc)
        Update-Lista
    })
    $btnAnalisar.Add_Click({ Invoke-CliqueAnalisar })
    $btnLimpar.Add_Click({ Invoke-CliqueLimpar })
    $btnRec.Add_Click({ foreach ($it in $script:UI.Lista.Items) { $it.Checked = [bool]$it.Tag.Recomendado } })
    $btnNada.Add_Click({ foreach ($it in $script:UI.Lista.Items) { $it.Checked = $false } })
    $btnAbrir.Add_Click({ Open-Local })
    $btnExp.Add_Click({ Invoke-CliqueExportar })
    $btnQuar.Add_Click({ Show-Quarentena })
    $btnDisco.Add_Click({
        Show-Mensagem "Vai abrir a Limpeza de Disco do Windows.`nNela, clique em 'Limpar arquivos do sistema' para remover Windows.old e arquivos do Windows Update." | Out-Null
        Start-Process cleanmgr.exe -ArgumentList "/d $($script:Unidade)"
    })

    if (-not $admin) {
        Show-Mensagem ("O Nexo Cleaner esta sem permissao de administrador.`n`nA analise sera parcial e pastas em Arquivos de Programas e ProgramData nao poderao ser movidas. " +
            "Para resultado completo, feche e abra de novo aceitando o pedido de administrador.") 'Warning' | Out-Null
    }
    [void]$form.ShowDialog()
}

# ---------------------------------------------------------------- janela da quarentena
function Show-Quarentena {
    $f = New-Object Windows.Forms.Form
    $f.Text = 'Quarentena - itens removidos que podem ser restaurados'
    $f.Size = New-Object Drawing.Size(1000, 600)
    $f.StartPosition = 'CenterParent'
    $f.Font = New-Object Drawing.Font('Segoe UI', 9)

    $lvL = New-Object Windows.Forms.ListView
    $lvL.View = 'Details'; $lvL.FullRowSelect = $true; $lvL.MultiSelect = $false; $lvL.HideSelection = $false
    $lvL.Dock = 'Top'; $lvL.Height = 190
    [void]$lvL.Columns.Add('Limpeza feita em', 170); [void]$lvL.Columns.Add('Itens', 60)
    [void]$lvL.Columns.Add('Tamanho', 100, [Windows.Forms.HorizontalAlignment]::Right); [void]$lvL.Columns.Add('Pasta', 600)

    $lvI = New-Object Windows.Forms.ListView
    $lvI.View = 'Details'; $lvI.FullRowSelect = $true; $lvI.Dock = 'Fill'
    [void]$lvI.Columns.Add('Situação', 110); [void]$lvI.Columns.Add('Tamanho', 90, [Windows.Forms.HorizontalAlignment]::Right)
    [void]$lvI.Columns.Add('Categoria', 200); [void]$lvI.Columns.Add('Local original', 560)

    $fluxo = New-Object Windows.Forms.FlowLayoutPanel
    $fluxo.Dock = 'Bottom'; $fluxo.Height = 46; $fluxo.Padding = New-Object Windows.Forms.Padding(6)
    $bRest = New-Botao 'Restaurar esta limpeza' 180
    $bApag = New-Botao 'Apagar definitivamente' 180
    $bAbrir = New-Botao 'Abrir pasta' 110
    $bFechar = New-Botao 'Fechar' 100
    foreach ($b in $bRest, $bApag, $bAbrir, $bFechar) { $fluxo.Controls.Add($b) }

    $f.Controls.Add($lvI); $f.Controls.Add($lvL); $f.Controls.Add($fluxo)
    $lvI.BringToFront()

    $carregar = {
        $lvL.Items.Clear(); $lvI.Items.Clear()
        foreach ($l in @(Get-Lotes)) {
            $data = $l.Nome
            try { $data = ([datetime]::ParseExact($l.Nome, 'yyyy-MM-dd_HH-mm-ss', $null)).ToString('dd/MM/yyyy HH:mm') } catch { }
            $it = New-Object Windows.Forms.ListViewItem($data)
            [void]$it.SubItems.Add([string]$l.Itens); [void]$it.SubItems.Add((Format-Tamanho $l.Bytes)); [void]$it.SubItems.Add($l.Pasta)
            $it.Tag = $l
            [void]$lvL.Items.Add($it)
        }
        if ($lvL.Items.Count -gt 0) { $lvL.Items[0].Selected = $true }
    }
    $lvL.Add_SelectedIndexChanged({
        $lvI.Items.Clear()
        if ($lvL.SelectedItems.Count -eq 0) { return }
        foreach ($x in $lvL.SelectedItems[0].Tag.Linhas) {
            $it = New-Object Windows.Forms.ListViewItem($x.Situacao)
            [void]$it.SubItems.Add((Format-Tamanho ([long]$x.Bytes))); [void]$it.SubItems.Add($x.Categoria); [void]$it.SubItems.Add($x.Original)
            [void]$lvI.Items.Add($it)
        }
    })
    $bRest.Add_Click({
        if ($lvL.SelectedItems.Count -eq 0) { return }
        $l = $lvL.SelectedItems[0].Tag
        if ((Show-Mensagem "Devolver $($l.Itens) itens aos locais originais?" 'Question' 'YesNo') -ne 'Yes') { return }
        $falhas = @(Restore-Lote $l.Pasta)
        if ($falhas.Count -gt 0) { Show-Mensagem ("Alguns itens nao voltaram:`n" + (($falhas | Select-Object -First 12) -join "`n")) 'Warning' | Out-Null }
        else { Show-Mensagem 'Itens restaurados.' | Out-Null }
        & $carregar
    })
    $bApag.Add_Click({
        if ($lvL.SelectedItems.Count -eq 0) { return }
        $l = $lvL.SelectedItems[0].Tag
        $txt = "Apagar DEFINITIVAMENTE $($l.Itens) itens ($(Format-Tamanho $l.Bytes))?`n`nDepois disso nao sera possivel restaura-los."
        if ((Show-Mensagem $txt 'Warning' 'YesNo') -ne 'Yes') { return }
        $f.Cursor = [Windows.Forms.Cursors]::WaitCursor
        $ok = Remove-Lote $l.Pasta
        $f.Cursor = [Windows.Forms.Cursors]::Default
        if ($ok) { Show-Mensagem "Apagado. $(Format-Tamanho $l.Bytes) liberados." | Out-Null }
        else { Show-Mensagem 'Parte dos arquivos nao pode ser apagada (em uso). Tente de novo apos reiniciar o PC.' 'Warning' | Out-Null }
        & $carregar
    })
    $bAbrir.Add_Click({
        if ($lvL.SelectedItems.Count -gt 0) { Start-Process explorer.exe "`"$($lvL.SelectedItems[0].Tag.Pasta)`"" }
        elseif (Test-Path -LiteralPath $script:PastaQuarentena) { Start-Process explorer.exe "`"$($script:PastaQuarentena)`"" }
    })
    $bFechar.Add_Click({ $f.Close() })
    $f.Add_Shown({ & $carregar })
    if ($script:UI -and $script:UI.Form) { [void]$f.ShowDialog($script:UI.Form) } else { [void]$f.ShowDialog() }
}

# ---------------------------------------------------------------- inicio
if ($MyInvocation.InvocationName -eq '.') { return }   # carregado por um script de teste: so define as funcoes

if ($SomenteAnalise) {
    $t0 = Get-Date
    $lista = @(Invoke-Analise -Progresso { param($m) Write-Host $m })
    Write-Host ''
    $lista | Group-Object Categoria | ForEach-Object {
        $s = 0L; foreach ($x in $_.Group) { $s += $x.Bytes }
        [pscustomobject]@{ Categoria = $_.Name; Itens = $_.Count; Tamanho = (Format-Tamanho $s) }
    } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    $lista | Select-Object Confianca, Categoria, @{ n = 'Tamanho'; e = { Format-Tamanho $_.Bytes } }, Caminho |
        Format-Table -AutoSize | Out-String -Width 300 | Write-Host
    if ($Relatorio) { Export-Relatorio $lista $Relatorio; Write-Host "Relatorio salvo em $Relatorio" }
    Write-Host ('Analise concluida em {0:N0} s. Nada foi apagado.' -f ((Get-Date) - $t0).TotalSeconds)
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

if (-not (Test-Administrador)) {
    try {
        Start-Process powershell.exe -Verb RunAs -ErrorAction Stop -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
        return
    } catch { }   # pedido de administrador recusado: segue em modo parcial
}

try { Show-Janela }
catch {
    Write-Historico "ERRO GERAL: $($_.Exception.Message)"
    [Windows.Forms.MessageBox]::Show("Erro inesperado:`n`n$($_.Exception.Message)", 'Nexo Cleaner', 'OK', 'Error') | Out-Null
}
