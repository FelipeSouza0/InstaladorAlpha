#Requires -Version 5.1
# Execute no Windows PowerShell com -STA. A instalacao real exige administrador.

$motorInstalacao = {
    param([hashtable]$opcoes, $eventos)
    $ErrorActionPreference = 'Stop'
    $avisos = [System.Collections.Generic.List[string]]::new()
    $trabalho = @{ Pasta = $null; PastaCriada = $false; TLSAnterior = $null }

    function Registrar($tipo, $mensagem, $percentual = -1) {
        $eventos.Enqueue([pscustomobject]@{ Tipo = $tipo; Mensagem = $mensagem; Percentual = $percentual })
    }

    function Avisar($mensagem) {
        $avisos.Add($mensagem)
        Registrar 'Aviso' $mensagem
    }

    function Executar-Etapa($numero, $nome, [scriptblock]$acao) {
        Registrar 'Etapa' $nome ([int][Math]::Floor(100 * ($numero - 1) / $totalEtapas))
        if ($opcoes.Simular) {
            Start-Sleep -Milliseconds 250
            return
        }
        try {
            & $acao
            Registrar 'Info' ("Etapa concluida: $nome")
        }
        catch {
            throw ('{0}: {1}' -f $nome, $_.Exception.Message)
        }
    }

    $programas = @(
        @{ Id = 'PDV'; Nome = 'A7 PDV'; Arquivo = 'a7pdv.exe'; Argumentos = '-q'; Link = 'aHR0cHM6Ly93d3cuZHJvcGJveC5jb20vc2NsL2ZpLzRhbzRpazR3aWZ1enk0Z3lmYmM5Yy9BN1BoYXJtYS1QRFYtMy4xMDQuMTEuMC5leGU/cmxrZXk9enV1Mzk4cjIxbXZ6amxlOTl1cGlseTRwaiZzdD1iZ252eDl5NSZkbD0x' },
        @{ Id = 'Retaguarda'; Nome = 'A7 Retaguarda'; Arquivo = 'a7retag.exe'; Argumentos = '-q'; Link = 'aHR0cHM6Ly9kb3dubG9hZC5hNy5uZXQuYnIvYXJxdWl2b3MvSW5zdGFsYWRvcl9BN1BoYXJtYS5leGU=' },
        @{ Id = 'Notepad'; Nome = 'Notepad++'; Arquivo = 'npp.exe'; Argumentos = '/S'; Link = 'aHR0cHM6Ly93d3cuZHJvcGJveC5jb20vc2NsL2ZpL3dvdm5jZHZiMnA4cnA5Mmw2anVkMC9ucHAuOC45LjYuMi5JbnN0YWxsZXIueDY0LmV4ZT9ybGtleT1zdjR1ejFoMmt0MWthcTlhcWY4enN1dHpjJnN0PXVpZDV3MHUwJmRsPTE=' }
    )

    $selecionados = @($programas | Where-Object { $_.Id -in $opcoes.Programas })
    if ($selecionados.Count -eq 0) {
        throw 'Selecione pelo menos um programa para instalar.'
    }
    $configurarSistema = ('PDV' -in $selecionados.Id -or 'Retaguarda' -in $selecionados.Id)
    $configurarCaixa = ($opcoes.ConfigurarPDV -and 'PDV' -in $selecionados.Id)
    $totalEtapas = 2 * $selecionados.Count + [int]$configurarSistema + [int]$configurarCaixa + 1

    try {
        $numero = 0
        foreach ($programa in $selecionados) {
            $numero++
            Executar-Etapa $numero "Baixando $($programa.Nome)" {
                if (-not $trabalho.PastaCriada) {
                    $trabalho.TLSAnterior = [System.Net.ServicePointManager]::SecurityProtocol
                    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
                    $trabalho.Pasta = Join-Path ([System.IO.Path]::GetTempPath()) ('A7Pharma-' + [guid]::NewGuid().ToString('N'))
                    $null = New-Item -ItemType Directory -Path $trabalho.Pasta
                    $trabalho.PastaCriada = $true
                }
                $url = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($programa.Link))
                $destino = Join-Path $trabalho.Pasta $programa.Arquivo
                $cliente = New-Object System.Net.WebClient
                try {
                    $cliente.DownloadFile($url, $destino)
                }
                finally {
                    $cliente.Dispose()
                }
                # Detecta, por exemplo, uma pagina HTML salva no lugar do instalador.
                $arquivo = [System.IO.File]::OpenRead($destino)
                try {
                    if ($arquivo.ReadByte() -ne 77 -or $arquivo.ReadByte() -ne 90) {
                        throw 'O download nao retornou um executavel Windows.'
                    }
                }
                finally {
                    $arquivo.Dispose()
                }
            }
        }

        foreach ($programa in $selecionados) {
            $numero++
            Executar-Etapa $numero "Instalando $($programa.Nome)" {
                $destino = Join-Path $trabalho.Pasta $programa.Arquivo
                $processo = Start-Process -FilePath $destino -ArgumentList $programa.Argumentos -Wait -PassThru -NoNewWindow
                try {
                    if ($processo.ExitCode -ne 0) {
                        throw "O instalador retornou o codigo $($processo.ExitCode)."
                    }
                }
                finally {
                    $processo.Dispose()
                }
            }
        }

        if ($configurarSistema) {
            $numero++
            Executar-Etapa $numero 'Configurando os arquivos .jvmargs' {
                $argumentosJvm = @(
                    '-DdesabilitaAlertaLogsDeEventosNaoLidos'
                    '-DdesabilitaAlertaNFCeRejeitada'
                    '-DdesabilitaAlertaSincronizacaoParada'
                )
                $arquivosJvmArgs = @(Get-ChildItem -Path 'C:\Alpha7' -Filter '*.jvmargs' -Recurse -File -ErrorAction SilentlyContinue)
                if ($arquivosJvmArgs.Count -eq 0) {
                    Avisar 'Nenhum arquivo .jvmargs foi encontrado em C:\Alpha7.'
                }
                foreach ($arquivoJvmArgs in $arquivosJvmArgs) {
                    $conteudoJvmArgs = @(Get-Content -LiteralPath $arquivoJvmArgs.FullName)
                    $argumentosFaltantes = @($argumentosJvm | Where-Object {
                        $argumentoVerificado = $_
                        -not ($conteudoJvmArgs | Where-Object { $_.Trim() -eq $argumentoVerificado })
                    })
                    if ($argumentosFaltantes.Count -gt 0) {
                        $conteudoBrutoJvmArgs = [System.IO.File]::ReadAllText($arquivoJvmArgs.FullName)
                        if ($conteudoBrutoJvmArgs.Length -gt 0 -and -not ($conteudoBrutoJvmArgs.EndsWith("`n"))) {
                            # Add-Content uses the existing BOM, if present, for the new line.
                            Add-Content -LiteralPath $arquivoJvmArgs.FullName -Value ([Environment]::NewLine) -NoNewline
                        }
                        Add-Content -LiteralPath $arquivoJvmArgs.FullName -Value $argumentosFaltantes
                    }
                    Registrar 'Info' "Arquivo verificado: $($arquivoJvmArgs.FullName)"
                }
            }
        }

        if ($configurarCaixa) {
            $numero++
            Executar-Etapa $numero 'Configurando o PDV' {
                $ipDigitado = $opcoes.Servidor
                $caixaDigitado = $opcoes.Caixa
                $ipImpressora = $opcoes.Impressora
                $compImpressora = $opcoes.Compartilhamento

                $caminhoProperties = 'C:\Alpha7\A7Pharma-PDV\pdv.properties'
                if (-not (Test-Path -LiteralPath $caminhoProperties -PathType Leaf)) {
                    Avisar "Arquivo pdv.properties nao encontrado: $caminhoProperties"
                    return
                }

                $conteudo = Get-Content -LiteralPath $caminhoProperties
                $conteudo = $conteudo -replace "^servidor\.webServicesURL=.*", "servidor.webServicesURL=http://${ipDigitado}:8080/chinchila-chinchila-ejb-core/PDVWebServices?wsdl"
                $conteudo = $conteudo -replace "^servidor\.numeroCaixa=.*", "servidor.numeroCaixa=$caixaDigitado"
                $conteudo = $conteudo -replace "^#\s*pdv\.tipoDocumentoFiscal=NFCE", "pdv.tipoDocumentoFiscal=NFCE"
                $conteudo = $conteudo -replace "^#\s*impressora\.modelo=epson", "impressora.modelo=epson"
                $conteudo = $conteudo -replace "^#\s*impressora\.endereco=.*ENDERECO_IP_MAQUINA.*", "impressora.endereco=\\\\${ipImpressora}\\${compImpressora}"
                Set-Content -LiteralPath $caminhoProperties -Value $conteudo
                Registrar 'Info' 'Arquivo pdv.properties configurado.'
            }
        }
        else {
            Registrar 'Info' 'Configuracao do PDV ignorada.'
        }

        $numero++
        Executar-Etapa $numero 'Criando os tres atalhos na Area de Trabalho' {
            $desktop = [Environment]::GetFolderPath('Desktop')
            if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
                throw 'A Area de Trabalho do usuario nao foi encontrada.'
            }
            $pastaIcones = 'C:\ProgramData\A7Pharma\Icones'
            $null = New-Item -ItemType Directory -Force -Path $pastaIcones

            $atalhos = @(
                @{ Nome = 'Alpha7 Suporte'; Url = 'https://chat.a7.net.br/'; Icone = 'Suporte_48.ico'; Dados = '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' },
                @{ Nome = 'Base de Conhecimento'; Url = 'https://kb.a7.net.br/P%C3%A1gina_principal'; Icone = 'BaseConhecimento_48.ico'; Dados = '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' },
                @{ Nome = 'Aprenda7'; Url = 'https://aprenda.a7.net.br/login/index.php'; Icone = 'Aprenda7.ico'; Dados = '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' }
            )
            foreach ($atalho in $atalhos) {
                $icone = Join-Path $pastaIcones $atalho.Icone
                [System.IO.File]::WriteAllBytes($icone, [Convert]::FromBase64String($atalho.Dados))
                $atalhoPath = Join-Path $desktop ($atalho.Nome + '.url')
                $linhas = @('[InternetShortcut]', "URL=$($atalho.Url)", "IconFile=$icone", 'IconIndex=0')
                Set-Content -LiteralPath $atalhoPath -Value $linhas -Encoding ASCII
                Registrar 'Info' "Atalho criado: $($atalho.Nome)"
            }

            $cache = Join-Path $env:SystemRoot 'System32\ie4uinit.exe'
            if (Test-Path -LiteralPath $cache -PathType Leaf) {
                try {
                    Start-Process -FilePath $cache -ArgumentList '-ClearIconCache' -WindowStyle Hidden -Wait
                    Start-Process -FilePath $cache -ArgumentList '-show' -WindowStyle Hidden
                }
                catch {
                    Avisar 'Atalhos criados, mas nao foi possivel atualizar o cache de icones.'
                }
            }
        }
    }
    finally {
        if ($trabalho.PastaCriada) {
            try {
                Remove-Item -LiteralPath $trabalho.Pasta -Recurse -Force
            }
            catch {
                Avisar "Nao foi possivel limpar os arquivos temporarios em $($trabalho.Pasta)."
            }
        }
        if ($null -ne $trabalho.TLSAnterior) {
            [System.Net.ServicePointManager]::SecurityProtocol = $trabalho.TLSAnterior
        }
    }

    if ($opcoes.Simular) {
        'Simulado'
    }
    elseif ($avisos.Count -gt 0) {
        'Avisos'
    }
    else {
        'Concluido'
    }
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Esta interface precisa do Windows.'
}
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    throw 'Abra o arquivo com Windows PowerShell usando -STA.'
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing -ErrorAction Stop
[System.Windows.Forms.Application]::EnableVisualStyles()

$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
try {
    $principal = [Security.Principal.WindowsPrincipal]::new($identidade)
    $administrador = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
finally {
    $identidade.Dispose()
}

$azul = [System.Drawing.Color]::FromArgb(19, 41, 73)
$destaque = [System.Drawing.Color]::FromArgb(21, 93, 202)
$azulClaro = [System.Drawing.Color]::FromArgb(231, 241, 255)
$branco = [System.Drawing.Color]::White
$cinza = [System.Drawing.Color]::FromArgb(77, 94, 118)
$alerta = [System.Drawing.Color]::FromArgb(155, 58, 18)
$fundo = [System.Drawing.Color]::FromArgb(241, 245, 251)
$linhaSuave = [System.Drawing.Color]::FromArgb(218, 228, 241)
$fonteSecao = [System.Drawing.Font]::new('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$fonteAuxiliar = [System.Drawing.Font]::new('Segoe UI', 9)

function Novo-Controle($tipo, $pai, $texto, $x, $y, $largura, $altura) {
    $controle = New-Object ("System.Windows.Forms." + $tipo)
    $controle.SetBounds($x, $y, $largura, $altura)
    $controle.Text = $texto
    $pai.Controls.Add($controle)
    return $controle
}

$janela = [System.Windows.Forms.Form]::new()
$janela.SuspendLayout()
$janela.Text = 'A7 Pharma | Instalador'
$janela.AutoScaleDimensions = [System.Drawing.SizeF]::new(96, 96)
$janela.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$janela.ClientSize = [System.Drawing.Size]::new(704, 650)
$janela.StartPosition = 'CenterScreen'
$janela.FormBorderStyle = 'FixedDialog'
$janela.MaximizeBox = $false
$janela.Font = [System.Drawing.Font]::new('Segoe UI', 10)
$janela.BackColor = $fundo
$janela.ForeColor = $azul

$cabecalho = Novo-Controle Panel $janela '' 0 0 704 108
$cabecalho.Anchor = 'Top, Left, Right'
$cabecalho.BackColor = $branco
$cabecalhoLinha = Novo-Controle Panel $cabecalho '' 0 107 704 1
$cabecalhoLinha.Anchor = 'Top, Left, Right'
$cabecalhoLinha.BackColor = $linhaSuave
$conteudoJanela = Novo-Controle Panel $janela '' 0 108 704 542
$conteudoJanela.Anchor = 'Top, Bottom, Left, Right'
$conteudoJanela.AutoScroll = $true

# Logo enviada pelo usuario, incorporada para manter um unico .ps1.
$logo = Novo-Controle PictureBox $cabecalho '' 25 22 84 62
$logo.SizeMode = 'Zoom'
$memoriaLogo = [System.IO.MemoryStream]::new([Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAPIAAACoCAYAAADafbM1AACAAElEQVR42uz9d5xkV3XvgX7X3uecCp2mpydHjcJolCOIICHAiCByuoCBC5hrks0FbAzGYPtiMNEkm2wbk4wAk8ECAxKgBBIKKOeZ0Wg0eTp3pXP2Wu+PU1Vd1V09QRowfu+VPg3TXVUn7LNX/q3fEmZfAtic31uvzr/Pfb/Xe72O99/5Oti9/C7OyyFegwA4HM6tw9z5iDzOsvSl7beldQjJEImRpII2Sngy+go3UFvxepad/3K8biKsdKQ6w0AjQt0gcVSh5EtExRIaZxArfiTimleezUkvuyouDIVEYkppZP2G9oW4MQjRItdww5GGISQpN2Jf9JaVzbI+UykbUvbqiyI+ybxFTkxiIKiKgZhZQKOqmJ/2lk6qCzOpo2aSVpzK/qL50dQzHWDCp340SG2ixvjU5smv1Z+y6QM2oXtJQ4apEqjQ9/DNXPGE1wJVSnyHgY+fQONbn6dxy6lkM2fTqB9DYn00giGY5IvtupbfYYjUrND/HeLMM51uAnOUom3E7h4m0uuJUIJdIiHs5BD2+pHaW3KQ9+1gX+q8GDnEjff7JKwHU0b/HYJ8WMrEiWCYQBnHI3HyegIPx2wYs8jyQzgcikgNtb7mgQLgATjjXd/Asg3UqtOUoohYGlBSHvjZr6V48mMLLp4slX15UJwbyYTFhi72sAyzNYhb5pARMVlszgbFrC+TUAZXcEqCSWTinXpFUFENiKqYiTiNxImQOhAUb4AYll+hmEYmFiHSMHXBtPmmMzKPpSouVZG6KJOYjanLdgA7xWQP5nZCvNM5dqmlo3Wy8b37KzOv/bvj0198aTeN6QaZK0GcsvrNY2z51zE2/+mLSX0Q1QRQxGJA82syh2CINCyWURrubsQ8FqrE8SiN5FEUaoawnyBXSND/BPZh7Dd0a6+HJ4eooO23KchyGJvx90loH8wi/D7cQ+cDbW8AEbDIIbZeEv1LMp5C0NVNC9wSCDf3Fu3F9hjuu/jlyMRSJiaHkO/dIOH4o8tp1LekKIWlztdX1Hz9KELfcd6K68SF5ZG4EdBFASuqWUGEyJl4ma/GDUDNutYtt3HNX83yf5qBCIY0f2/epigiMu/uzVqHc+Rfai2Lyey2bB3YBRFXB5sR0XFwu83sfoEtuOwup9ndmXPbska2/7THSe3+zQm+f4qPveLpnCkmraOJ1DEXUC3iSUkYNed3EbsKUxqxuH+QqcoNaLyMvmpE5jwzejIiINwm6Mcs2H+07lx6SOfhWuwDeWxyOHv4/5sEWf4nXb/gchkVza9LFoF9CscJgp2EIpgJiDSFIn+9xB5jd331jSzfeAqXvufGaOnqcn8hKSyPo/goMduI2bEOOS74aIMThsWyviBZEUsiZzHOGSoht4cimGHSdtdBmlvIZHa5rC23uVPQtrOtjdwh57OC3PxNQERaktp+CG1BFrFcsA+096VDcEwQ1xQuM7AGMGW4nQp3iblbILsVszsbVr9/++jeiTMfdZQm/Tu45H89r3kcw0mVJNpug8nXGK2/DVf+FiI16hMvA2CRv5zgMmrhGIKUcottk5h/ALGLcFwqwe5E1NCWYrPDEuSDhV2HtZ/lMAXh91WY5X/aNTvnEIogZcyGiNwbUX0RZgP5tjDB8K3Yzih9Qo7+XyuLWo6WROW+jTHJ6RKyE/Aca4514mRERMqYi5wIiDN8yLeWYmKCQ8CZqNN80dQhOJG5W9DNWtOWuMwKskoeYc5ZYJtjl9qCLE1rKF2ftZ5flwWcF+the7o+m8t1S62I1sFGDdsczN/iAteZ2bWhXr/7ka9ZMXP/5ntY8gf3sKn0aD7x2AqjugF/45WI1JDpJ1MLa9sHjkoXo9JHoTFMFlYTpEgS7aIYf5up2vswTTGZxiwc7i47nLDvoNb5wQjy76NgyEFckv/+6+2/DmYeS5lfoDJIkGNQ+SYuuh/LTsGxiIKbosEgDT1KLBvOZWrx7Wx4wZZVUo4fJ3BeRHSGuPgYHMMuBDFAnamImIiAOZwIIg5cyF3zpsfaNGli0hRka4qYzVknkeabHRaZWZNtB9sq1v2lLtc6j1S7HknzOppu+3zLJdb23Wc/1/O80uFWmGAmJg4zSZ3q7uD0BsGucuKu10xuLd2zfGftxJ06sHYfV73mOSTcjdug1PcfhU0Wc0Eu/gyVmCHuoZqdQarrUCswmLyD0DgHRcncFVj8GbSuqOrhbLbDScLKwQRZHuTW/H0V5t/P6z356XDz9ynIbgJloIxKEIl2W+LvgWgHK7ItpMl+dlT+Eg0jgnmSVXew6pmbBwrlwlpztioWt0bMHyciGwVZp9hKQxfjpJSbT2cuF2oTpx1C0ilNyoNU4A85/zirHjrs6xxBtg4rLC25bD/DPA43O4Dxspb2asb4Aqb5SRwo2LQJWyzo5ZhdQuauvX/njp3HPWJpiKxOOOZq9n30Sey64wb86J+QBqUcfZ3UlWjoOkz7yOrHM1C8mMyWIOrJ4seiamT1DKz2u9zbCwqyzXkC8j9ImP/bs+qLuZSMW5nk9d2udHQPjiKEYYKVBcmarmfNytFvyJIdLM12UnMFphpPJg2rxKwAoqg5e+bmT7H32kUUp4a59P+8j5P/7F0lF8mgiS5XC8cinCTmThD8MSJurcFi5yxpupxmZoa0YuHfsiBLW6CaCbCOILjHbms637M5sqYgy2xY3nlg6xTkphGedw8t4W/m3PLb7zLyToTUwE+D3Bto/MJUfuw0/Ppx5zx+75W3/Ip6fT+3XTRK/9lrmf7Ps6HRjyvchTMhq29kMPkJgX4ivQ+0zJT+EOXnwO2/jdLUAeVQDqPUdKCD/o6E5dSOf9/0e6c1Bvmn9r/nCrKXezFWARFmXvBTgJpoP+X4l0w3HjN7nOhaGrpOgg2iFhM6aqAiihRqaNgB6ctt5s+u4JVmPPnDwode+4sk6i8OmWddJuFknJ7kxZ0gxiZVXS0ipdzN1Q7nV/IE0hGUYpFZG2HSynprW8BkgeKJdiTYBOu0xLPHo5VXaobuLdvb+b2OLWptT7vbhHdllEQkv0abisxuVZUfiXMX12u7b+5fubweDY2y57oKu396FpWtx7WPsbT8cUBI08Vk6Uqq/JoQ/wWkD9l9tsMQ4p5ZaztMDfE7t8heTgZJCHo9SxNjX3oiUMFTxtw2xIxMKziWABMYQ4DHZHdTuw8AkXjfZ6WkwFT13jxLOfQpyqtew+7b30/gL4+IIBdICUDWdzl9YYJG4zEEGxAznxtJMryboeRvYbpxfvu7RQziW0ltSTNbWhSjiKHN3x1RqYZbvgtOvw0/OUDj6tPIZoYwE3vqT7/I/juUqz9+opz5dFfSqLFasdOcc+cgnA1sNHSZQpS7rnlq7TAyqz02jLTVQkuQrenWdmTL5rrKXaeyZt15viWeFdHcwubSa9J0mzFkzjm6BHm2TGa9drE0Lbxh4lQEEcOx0yz7aRD5mga7culQMjFdHaU65bjjs08hrjUYLH4LcWNkjSGydBnTXNCRzDwTs4BwM1jrzg7ZSNrh5oAOJMiHgtw60tZ4QeXQ1/9FssadOK4Fm6Sa/pLh+FIqNk4aViM2hkQ3MeRLOFPGG78BqRDFyyCrUbV/BoNS8kek+iSc7qAs/wV9w4xPfoWhwY8RZpbQCJNY8SzS2jkP6gZWlT4MwI7qn1F2d9OwlYTiLRRkO1J7GKn0SWZlnHqcq5rG96P1U7oVwuDHqDceTppuJHY7cZqA+RxsYX2oFSRYP5hvFbKaDnNz95sAwcDztMsuY++1glnKTe98PMe97vohieUoCGeqZuc54RGYbnCmxR4p4lZKWWbd8vk7qENEEcuBLQBhTpmq0+3trSH0gPZGhS5loNKsabdq2e193vvoswpE59yjm3XV52bCRSZE9RpnjYvM1X7gSiv2qp/mxnecz1Jg7wLn6i8Z9fR9KD/FwhWCpZjMegULx/hH3u/+nQqy8+vBPGrbwLJ575f6vkaqEZHtYln5UraNfpOhwiVMZachlmGyDWQSx3aW+hrqS1QzaGg/nzjmObzyrnzHOX8XXsYoxFNM105AZBEu2kEUFgHj4O6DyGikN2LZmw/rHlYW/xWRKUDZUf0z+qLLqdmxKH2Im0LCIGYOpSBiZrHUUdtGxoldxxkY/CShcTypLsURUDGi+ibSeCdZejTl+NfUbR1qJXGhhOAxBKUFp8isz+6kWiwSZYH+4zLKRy9i5KQJrFwlHkjxpRqjdwzExYGwRiycK6LPcuoeAbYiSHCSw6BgtlQk0kOY21iO1jvWzFK3XereAiULp7u7jm1Ni9mywNYhyLMxtc6pQ8tBNvV8g2fW4bR3xO4miJgTZ1pTp78y85/LlItXHFXbP1lJue7NdwP/t4fheTf1xqPRMIzwOSR8ieDGMc0N/pEWZjmAFfxtWNwFX31Dz0dry6im/wo6P+tX7v8KmaWQVWjUX5sLf/mrmKwhcjuJ4t1oKDFSr4MJqRQQV2VfZQblLe3jFJIfEckEYqvIKJNRxrv9+KyfBqswN0kiv6EWtmLZmynyCQBq/MkhCTKkiFTZUX0TCTvAxQSXgsaYLcLcNGYRYgWc34+Te+hzo4zXnwnA0NCH0JnzyBgkiCF+FAuDiC7CF7eQ1QeIpI7FozSyDRQ0QFhOXQrkuGZvkZsiFN+Cznxxfmiy7nbCtkvwPJPAGnmVfdDu+69j2Pnz5SWvxRPw9QvVhWdhnGJG0iFdPQW5u65rmGieGz5AZnlhQe4UZkFFugS3JySu/XPgbTq3BNbD62geSdtBtyAojryWb7npFiqoXUVa/XiW1X/UlyytV8Ikt314HxADz2sK8keo63o0O52Cu5y0sR8Kn6EY38nMlBxxQXa/PyUbA7KDnFJJmXVDtfLCZrnQo6E4WzNtHsvQLiEGqDeexJKlH0XTlZCtJbYG9fqj8WYUZRuxbSZqjD/4u7DBtouYsoNgD1Bga/4nc5iVgSIRVTCHhhPQaKb7Lp0RdIRIAxL6KLKfyGp47kf8DJV0BCzBwioS+R59yTsIOoDqgEWFn+LkR/iZM3pe33rbSbmwkcTvxbPDPisvk588+fH4sq+K6PVPfc87341GzzTjTzC5GKK9Ys6JRWIHkBZr/TcHpXVo9U3rEuB2UovupFlPN53eMJLuH5nzu/X4mf1sHka0POscfNb8UbCiiDxBksK/FYqLPmSZndB/6lZOetti4LnA/XNChQpam0b0eKj9Be1w/aELcdetH4pr/T+hzDQboxY+mceo9df1fH+o7xOAkc08CpOjETdGoe8LuPpxOKlzRe2POEO+RsXf37bIIkJS7GOi+rJDsMj5a2ftlcAXgFdTjn5Bmj0cyMhEEFelYHsJtgwTxfVdQn3q2W2LbPWNNKSPKES4bICb9AweLpdSL+1Co8D01OmYnUJc/hnFym8wlLT4cFQXY4yRNc4l5iOkvGnBay3535CFk3F4AiDln5FWPgZ8hqf85DJqmwfZf9eiPldwp2LheWY80yTbIPnetm63dG6VSA64s7ot8nzklvXOo1t37bmjHjVr3WZrqnKgPa4HfI4qLYOQX4czbZ8xDxeasYSKOQt3BV//TNDsC96Vx2amJ9n8iT/AuQiHkGUxCR8h5Y04/ovS4JOPlEUWFoBoPlhBlv9Jgt525bkOiQpoWEdx4MP4xvrcYqd1QlBmyBVBUT5LsZQRu81Uas/CMqhw7iGe5afN/38CHsO5fQQbwLkxgq7AW97FZOUrsfpphGw5Q0MfgvqxzCz+LoXRFzKjJ7Ai3UywBI2mqcRGtXpB+/EM8BEApjqENm7+7UCCnD+4n2EEorifLH0EI6XPM11/DOVjNzB4wT0sHhiHxJPZVud16fGm8oeCvgiRo2dF0rUzvrlrbTmq7EBx6jxB7viXsBByrAt0LTbHGzDrynXPcaWlt9LoKpp1JPC6t35Hjgq1Tp1lYMGZSF1Nvq+avnPN8KpbfvK2TRRcSvAxWSok/CMAjR6x9O9Dsut/lNVes+wWprKMyYkNoAPkwPlpJCoSshhn4F2dEG8l1E6gTAX1jnooUIjuRdx+hvkuO/XvKdrdVMPGvGyVfAoTTy06BdEcIikSEUjJdIqi30RaL+IwdN0F2NbL8SgNVwA1vN+F+oDWVwB7EATvIsxGiKhglFA3AVIHiTAFDSki4H0ZtTKxvwWXOSr6COL4V3gDTQqIM+rTZ1IYuIGQZojMoI0xQng2rvQrChLjQoKFKSrZo5qm+mYcE2h1nCUXbOfYfWWyp6+H2DOzy7t4ID2JSF8pyEvQZERA1bQVH4uJkaO6D5w9lp6WsKNpqrc1ngSmnUhJjAEzS/I3tcO65S3QC7vw2nFd7chSnMghfX5uJ1hHskwwvcUF+9tdD4x+f9dXnp1Ffoygw7+T/S0P0dI21Z9DnJoZlMufozL9Rw/povqLV9OICzToAxmFZV/BjT8LrW8CDTiZBJcijb0sKmyn4baSsRTCJlKrQH0pSXEG9+gxanduoiQr6F8+zP6rLqXBuUBxwXMf/aYvMXbZ6az7zru4fe3XaQCQCdSbn8js1Vf/iJsuWsVMZZJqaYzMCYNn1Rl+XJnJLYK5QP3OfpK9Qhi9n5vf9zrynuG8Eu6BkAfNrb81N0ftgNc2+2o0N1iRYMIZ//ZLqvcZabXCukeMcNSTVnDfF2tU0nHqu2D1URFDj9rLyMrV3PH/Jhnd7hl84hn84rVfAVaz4S/PZ+KKcXTzN0nS+9i/1BFue2f7bOvO+zt2Xv4qznjv3WjawKpxrE6eaFZ4k5idq2QFRdQkYKLiTHB5637PHTZPxDsy0AsUSlsLNQZc50SuEWRbMB0SdeuR7KiArRVxK8VsCCUBxHKIqmG+iS5ZUJA7AazS3axh3bF6M60mNldZGBhOQ9ijLvuAr7tPu0Vh5sb/94QmU8QMziLi6Hb6UyOTiGr8GRrptzDbfVB3/6EI8mF937sz6ZP3Wt/nt1B728NppA3SitG/aQu6pEDfosWsXFWjLI57f3YnU1M3sPqYFzB17H5CeZAkXY1L9xASZbEVKJY9fStnmNkfUZ2IiYeMeFEFihnpdELICtQrDtTjVPABvCpOPIpRxzCUwkBKaUmFFINyoDiY4bRAVvcIAWpgmWAWE9IiWVUwUxxFCksauGKDEBRCIAQjmylT21tAAnjnEVck6fcUhwIJgcFBh1nK6N6MyRlPlhWJ+1JKQzDQH+f9sPEUGu8hXl3jqFOX8Wl5JLBPIGXJOUr/UQ2p6KiUCgVKhX4zMty0JxkbpFYNuOCZnPH2wC6F3YswW2zPfcf32dM3zEQ8ilYjvFNiPJFXrOxICgVmZoR6JcY7I45SCsN1JE5JJxLSfX2oxBgOF8CpIl4J+xIW3343k8sWcddNq6nftYYGw/zBt7/E+C9PHHFOnxd89vqGyYlGZo4ufHdePurycw0nne6eoM0yV9em6raQ1tEeZQKjGJeCfh6TK+vB6llkiwq+sEos26DKSbFyMmTHIfEa8Isgi/OKmub+f5c6mdvo0Ky+LYS8yLXEHMusrQt1IBVMPqGWvmvo+PGpX73yGYibwiwiLlzG0bUL2eF+QyhsI9htaCGhPvHmh+TUykONdc2MVwM72MmOL3yPmdtXEFEE5/DiEYsQMiIKVKIChuILHrMU0kB/KLOuWqC6/Dp+8NbPUXzly92JtlIiV3aZpATNxEpCJubxiUNwqqmTJBID50CcOOcR7wLOOxEFaqhTCV7AxxJH6nGB1IMlTqNEMe/NiTNQUxEvHoc3U0GciHiHihMsNrHYVH0LM2yIk/xpJ4bFIB5wHokFIjCnZtbqUzWLxIkTEXG5IhfzziEaokyzxJDEENf0Sb2pxqBxnndxwbu4hWEwM1DUggVzXhQz9S7JgCyYZCqaRubUOUwJiKHOqAvUglEz52qCzIi4KtAw07oYFTE3JSJ1UxqG1OIg6VA5ZLvLM5aEEVxaJwhk0mDF6VO8/Olv5VJ7Ndf/tB93xeknpdnMWx3h2eD68hpUMxHVzP1K0+s1LO/Oaie28pZN5oJHOnNVrXT4rMUWMcSw8UzcZZG6rzrzP0lL2b64lHLihf/Fbf/8lIJGfpGL+9aLb5yqlj7MJJzmTI82ZNhEomZHmOYrOs9jlkMQZNoBtJnMIsQExBoE3q+pvefWjzymIZLhzYj9DsvivbhQxjNDtvx7uOk11MZfg3MOVf3dW+TSo54sazc9dZh4pD+N+y1yxCKUvBbKRFJw4hIxCkooRVIopIkvONHEzCIczgUXC1o2deXUoliiWhKcFPvUF724RNHIDNfkuYnMNBZxXpzzwRHlPhPeIU6Cxg6JBETNXIY58c47cGI4FXKPD6KmL+ucOERNUEMdrtnpJ3kXrW91yYugTloA37bKs3bVwloUPNYqtaooSmg9awWHx4nL92SznIGBKiLm8r+60IzAmumWvHRpIr75sILkfkae3BERc9LsMwYLOUsA0vybmLXiUUPEMjFFnOb9jZIhmolpcEoKUjHxVUMqzhh3ImNgY2rsisRGjTCeEe/JfGMsSgujcZierKibmd56Yn3FI6/Xxo7+kivKCw3epmbHdHYUzhILKCo0BbmDMKGJnmwhtfKF7YB8mrQsMipzACG5Qq1idq0KXwz4H93694/c/tgv/ojFp+6h8sByQq3Btm+f6qN1O4YLmh5t3j8M7NFY9AhDVyOWWKtVUrSrG4MFoOEO37zm2esV64ih80c4GUj/fM+WPf+2/2vPsRhPJDWz0qXUWERsNaR8HYRBspk3gAWyLPvdC3L8sCfI0Wf84WPi0qrXZlF0kokVhRA780XDx+J8JGIO1IszF1zBeRAxyVv41OEsOMVJJsE8YE7ENR97y9tytNa46XGJYM2umhbyB7VOTG3+wJ3gW3+VBQCszc9bs2RiraylOWu/3wES6Oy2kTZ8V6yFdpUcliGta2tDAy0XrXz/6izi0XKbkJ93Nm6ebfbvbAPQ/HAyW24Rcc31EVR0NgcrgpiJ2GxtNKfCkyb1XL5KDiPvZBYJzYprS4nkWGannqAqhIBviIRaFGzCWX1UfbxbibarZQ943ANO3Q5DjzXsDcBx1mS+k46bzTd+Z2XXup1Tsdl67izCyloIs641nS09Se5JRXXEbhXlu2buW+l04fblj7sz/OJ5LwSQ79gJ9o///EGyIWPiqqUFCnq0OR4uTh6F2cORcJyZ9TUdeD2QrIj4Tk6yWSSY0Zk9F9Vsq4XsxZte0vjl905/kkSYSenHVAan6N93IlE4ifHkn3D2HUR/QQjhoReVDzf7XHzOaynFp7q1SzdsSJPwPBP/UmCjc96BNxMnzrWTCdKxTWZz+TLroufbqZ1r6OnqS5eLI12lCmk2oVtHwNWZjbRedzpLOdNR+hC6BNV6f79HuqPlLHZsuLlN800N3lmNbbmWHX08XeWVXv0M7VZB6b4g6yy/zKaOXFvxWVMbzS5vS9CsXXtpOokt3h96tCF1HLtp9TPybN2EmRUNhjtRVbPLMZeYwJrKT2aVkMmBEl7t/dKjqUmaWt7AbQN+gKtd5GvF37z9Q38z82L/ZWnYIswiQHj+3R+2HT8+im13n+JG+vcuE8nOsjR6QubC+c5sI0hfryyU5cQNbU3jzLrgqCYd8bOZw/i+mb78lvc/ZhTGgWH6+76CZqtx2RKmo0vAPQffWP/fI8gAQ3/yfo4unsIf/8NT+Mc3XLyR2P9v8dGLBb8udxqbBqIDkys9BLklTE4OBqbrePxdqUbr7CU/EEqtV8lMWhnWOYqhGRbnO2vB3jJrUVV1+Iqd29y62C9EutTFQnDBWRnu+F3m1EjnJG2sp7prW+im+6FN0TlU+CIHYm60+Xspb/
+dbUCeVRQmnR6rzC4d0lQ00sEgZh2ZG5mj81raTc3mFoGb+L48eDEX9oJd7lJ5300f7L9O5HggFjGXd8qhdsp7rqO/PE3cX2PLd89xpVNuW1lQznUizzfkXINlTZffxHJcu0h3OG+ms6q86/mAGHXg1Te999wvrcLYgdBf/D5oHyz6CTp+LhW5F+oPvs78kAV51ap/Y2p0MU+rTnLjny9hajK48tLimbFGr0L0WZgsBTFzbWKZNipnLrKlZZEPTvXhujphXEe/64OLFrpxvQ/upRwaiHC2Va8tCAeoxtsCCCA5aLVwNvToFFbXdKgfct2yQweLdHdNmCnaJch5FK+iMoud7nDiF+it0t7ORlctWq3bGEgrp5YDryyPqc1F6t5Ri+w9W/9uHQ0/KMEGmpkNNSWAJrmqLghvqJ1pv/zyX5PdtLKceU5vSOM5OP/0ROVYLM+PtumEup6/m3uNbapQM/tx1qg///YPR5PwWIajSzHJyJJRJF3OVONxD+l5POQnOllZSxL/Bj32pdz2z89ixYUz6styrZsKf2rqXizGxUBNECeHAg1dALbWhcnpxOf9NmppD0knyqGfx9rpnNn/RA56Ta6l8Lp+mPe7yz2c9jGPMBWIHPhNkU6sph3I0vfAcNvcDyzwsEUWWnnrUvxBZI1VCtKgHyXKi76keGqCRdJmQ6orH5dr5LqXXsDIubVKNGRX7Rv3b4ky/wyH/L05ubsZc7k5xeaO/g2ZCyGzyNyZhbh8UvzndzYRg/czfsazj+jDeMhsH8N9eUP92MyrKJVvpT9LWP66fUhZyKr1RXEheppI9McgjwBLrGk+O6kTD8WhbmVkOy/fHQZedR5f1BwEkbX2HtLLzT0kh7+3Ay4HcEntoEs+tx3QyUMTybkWee7az71nZwuv44E7mXqtu3XGwLaQfrPu3zquUdptjbPRxRxPxMRalWHLiY6cmbukYdGz73zvw6e834VRwJEx6G5mInsYwTkRLSDSIKFizo+yuHwlNT2ZE26+j5n/WMaeGwbc0NFTx0YmzzflD0GOp90a1eFa5SedtwwOeWPNso/X6inxR7ZRTRqMx4uOiEVeyIQ8JLjlouh6xrMz2fTKK5ChCqFYpqzpMif+BYb8MXBiMPXW4Q8friAvzDRx6ILsrNdnXBcY4fCB7QvRt/a6ZjukpT5SgjyLZT40QV5ojQ+mEOefb36ScK4gW3eiet5WlK7Y+kCCnJcWtJs3XozoAaV4YZzWbr7pQxtRHcC5OmW5j1p2IlnfTUjtKESmKQ69Apv4V0rFu1DrI62sYnDZL9i5+4U85fbPsv2EC+Gt9x8nzv0h8GKQYzoIvntCMiTfbt+pafqmk45dtvXubbvZ9XdL2CenHlH36MHMKJofL3ewY7Rf73kNFx71aPbtXM3gqjKj1zeOdl5emoq91ISjTe1QEy5HxBodXNiPvCB3b7yDxdQLCnI75nRzPGXtvkjptWZt2h1pB59Gzxj34Jb2UAW5TcMzdz06stKd0MzOP87zpEW6stzdKUmZLdg3z6g2t64gBvy17Uve11ie2p1/98jZ9em7DrUi1NfhqFNwW6mmZ3edf2TgMqZmTqShI/KUzZ+1vd88Bq991Mc5GeRP1dkLwBZBPvCq17YxCAG7Q7EvEWpfHuzr3zlTnebWz18Lu/7qiMU5D9oy9wOpH2RJ8m6MrFuQgRWLf810SHjURfcw9stl3HHbXXL0puNPdkH/OBNeILDsUM7Xgu7J/zRBtg6YE3Q23x3a0bo6ewQ3h4ja7ECPrRUj53Vma5fEFrbITW9FeiWZDleQe69Hb0HuApEcqiB3ldKsOdtJWlR/nVU/B3aHj9zzap5bb/vbRx3mc30LT926gls++Pho8VD96aqZBJFbcW5bSUsh9bVnq4V3G3qsM1OzhciMzBmWGemvzML7xbIfCcWssWMvd3/p+Q86bXVkZGJTRPHufgYLbyCyQXZU/3zeRwYGrydNi6TFq3j8N49h+mZh7821uLi8/5GRhf9jJhcajCzgm7Yt8ZGOF+cLshyAgL3HpdkcnLB0VkOss8VubiTTgqG09YZ1Kw/rnZdsW+R5md3chzTyXG3n95prJ0qrjtZZ327HGHPAFtJznywYOtic96W9ntaRtWLuCJlmbfug0d6CZS96UwRJp1Jqdxdn3n09i+RPkorsv/H9jwD2UnDTJK5GqssJOk3KunnnPPltv+KWm5Zw5qn7nmOOj6uFQRP2YNyJcJ2pXYewAngtcKJY7zVry7epA9uP8S9pmn20UOjbdeN7HvmgRfKISIFzIHiS+NGo+yfq1dNYynvaN+ELy9uf3V9KKNQejqqj0jiO87/3AyZ+VipaMTlP1V4HcoE4axbiZwOj37Ygd/fCCguXnedMSLAe27rDejR7dRdKr7WTpXYg+o0O1gzpuGcDaxHutVFFqiCKa9ttJ52up0p7OhNOXd5EjxBIm5lun1thswXW96ApQ7r73dvEA12u/Kwg65zk1uEKsvWIqucLcqu5UcUFddmnXJb8Ta3gJxavqHD169ZTclUyWwp2LylnUmQzKZM0Voxy4itLDI8kjO+v/kFk/tOxumMazrQ1HrOpymsGO7xRNziGnPdn7pp1wMByTaomakT/JVn4i/7+wq2j6TR3vfsPDnv/+iMj3D6nEpVjSaITaKQX0cfsxbiob7ZcNfNHLF2xmdRiCmmZey96mOz85XHZyW+8YfPUfeUf4uVuhWUCK0Qknuta2YIu10O1xK2841xBtq5UQts17YBh2RzuxY5aRGsjzyHQ6JxUaG0IZcvEm7XM6GwaPWeX70QjY5qjLoOoZRipijREtabiq+Aq4CqGryA24wgzYNOIVMSoq7PUmaUqroGRiWnIMaDtbJhrJiHnMOfI3J8cMNNVf2kT6HQiKTssUk5ql/N7dbgyuEMu37WI9q1Z0DaRDk5Y6Q6PWtNyxHBmXtSdgUSrMpFb3ISNHf/me7jzonMlQyRjuRgJZ//dbax9ccriDTGVyJxV5ClO+BjYcepaNJxdqfVIjMViLHWom22bbLL042ZduNnYxsAj5jaat7Pq9foNA2lppxzzWqZu+uxDtsiH3QUl+HxTMsJA/8eZmHphl0XOkpPxMsN4+kTMSuDvo1S6jelwEr62RtRKTYHw9ryLv8OtlyxdHsXhGSLyRyBnixG1J3bmkCGZo90fsjWej5Hv5pCa9QQ7aCWZT5fcS7G0ymwt5ENL1F37vE7BMlVtYFY1kYpAFWRSTKYMmUFkSsQmcTalwaYwpsy5ihepJIGqqjYCPsWyRuqlIcSpmmsOSlH1mGGB2JyokCBSJEgkqDgyj/eJOikq2i9GWZA+51wZrGhGGZNFYEOIlYFBQxYJ1gdWNki8SRxoD3Fe0Fw2UUHtJgrp9k0OvdRiHaHL3BjAZA7LR0tDtsnqxZxYKvzGBz6DRT+p1koPHP+S6xqT9/cxtXU5Ua1AY58VLcmOxfMiEV5uIV6JZNaEfs8vK1rLP5l7XdLd49yGcbvWVREkc5G5qzD5o1jrd1a/8gfcu1uppf4hCTIHSKkuKOTic4tWCN8gYoIIYUaewfoVx3D/vsvQsJhgw4jbQhR2o8lq4myITAKBBEJZMqY5/2u/tso9fVSno1VO/UvEwitwthHnZG41Y25WwR0CW2LvhGKuJ103Grw5Z+iwkn+9dmRqYvVMZNrBBGZ7vIX9sUW71Pu9dUv3CW6fWbrPZzIWJJ5EwowEqSbqG6nGaaM+nCW3HKOfukz0DV+9CtlfxzUCsVOKkUJfIPR5jBqNSqCxbzEhKyClBnGhRqSBxkSMCwUyBS0mxF6IFyk06jR2e6CAuhQnRnAecRnDVuTa+wdkk464rG9npIXp2AgFJe5PIhlIs8YgnsGixYsbmq1E3FpENmCcaKbrrcPra3o9c9g4D2Uq0YGqADYbhVkHtZ7Qqxbe/l/NCQYcUMfcFsOuF+x2EfabmRosEZHTBR5msCYvH4m1iAm6j689pmIsTKc1Fw8hJmYEMBHD/Vga4bXaF7bc857HUMuiI5K1PqwsdnMYIEm4Fc8NeDmZlJUEypgEESui5s2kARaxZP1RTG+7jUyEgcL3qYZjiOJbmHrYH8PPA6+wv+Lf5Lmc9Nbp40T8i524FzuRo5veaB4SzlGNBxPk3lQtnQZ1jiDPzmCw7m1nzZEETU8p70utYzZjwiiwA+MBEdlm2GYTtqdku4R4f0oyWajG1T2u0jhqMLbUGVprACkECBpDDC4oRSf4pQnRusVEuyP+4LX389dyHnvtHXyIZ/I+mQTWEPkRhAwLBQxP2Phs2PwZKB/DwOSPSOknfsYmpn8qDAwL5ZnbyQox47snyRgA/pQVb/wAg3E/jbFhBrbuJ1sRU19eoxTHFOsjZPEEaVQjsYCLHMVSQm00LoQoHdGodoxTOwnzJxlsciKbzGyFdaRhW+Nd5gvy7COUeQ0qhyLIByfvc3OU8Wyupdma1oRs5GwThsvHk7SSicp8o9+t7ueOrOy8A+m50eZkGXI/Q01F1f5dUvmTmz987uTheClHSpBFBHOykqL9Pxz9ZHI+DV0qgbjpSkq7qhjJuJVLP2Gy8r8A6Et+hRJDtB0X7SZUnoOFROo2wLPv/rT94g3nuLWnVE7yzl5lxvNVWI60S6gLutodFth6lZN6k7TNM7CdAa6qWFXRiUj9PjO/w+PvF7KtTtisqtuUsCsNsj+bWVT57id/mr7qMyeSiWGLpimvTZkeG8FuXkMtpOza/gD168qMPHE9o7+8nyjMsPzMdWz72JeorH8S1A0/XsQwoqSP0Ggg1RmwflxxEGMcdUNofRUSErACMI5yOcoSSn41EfdjeGrhYWTkGr5QuArkemisRenDJwnBJax72noYuJqiDuKWDmFSwVxEOVbGpvtiSerDZW2sTbw/KRNOQ2yTGRsUWykwIIifXfru/DmdbTPSLR/SUojz3VLo0S0ltrADZD2Ep7cgd1jzVt+mzMl+dszx6AqKu/3AjoadTu+g6YX06Jpr9RxI1z2IZaKiolUJ+rpb3/vYLxzJOvKhEOxJy+WPWEwkn7DMLsBsgGBxc3WUTiLzKHrAioWrmJ55Qc8DFqL9ONtGw45FLRGzhKf94tu2/aIVcbYoPAqxVzuTJwPD1i5wWAtbLB2lHOsRr3Y+gmbCJJ8w3AIUiAhmVhNkSpAJkB3OyZ0Cd2XY7XVhm8/YR91PVncM10545v4wtTfCFcdYdeFtXLT2Dc11qeGIQTKwKYQpc34SP3AHMi5U6b7/ofgXgDKlJ6Fh6bwljorXUHTb8TLNxMz/7l6z5MZ8yzV+RmApygbgYPXSb/Dcfz+Lb754P2Znc8Zbf41EiiRQ2VVwbmhykTi3QcQegXGOISdFxhpvLDJH0myLtLyWJj3aQ+Zl9WdnkjPbMTTbRDFLN2+ygCDbHEDIQxXkudiRNsikiw5I5sX6c2rjs4JsOYe5LHwt8wU55zhTUVNRp6JXhHr92Xd94In7fmeAkNkCJ8SyCnFfoJH9wZw76OhfRXF+vxX6LqUy+cIFD1h099GIHM6NoroMH4Q0LOdh7/851T1WFl96rHPR/1HqT4AwAGiraUBV6QFYmvf0vQnBWWa4qlM/Hlz6gEp0t8PdrWZ3SND7vMR7TGUsmhycLm3aFWr1mJSAN+XkN03y5cL5wB5gmgTDcXw+UaJwH3HpbmZGX9QqBGHyH5gMQHhKz3teFP+c9eVXcEf1s9QbTwAgjiZx8VY0JBQGL0Mm+5ja8Gzkzph8GET3K+ajPQXZl6/H15eT0c/QWVuJV4yydGM/hZLgixF90VLG9+zqt6ixXpycjcjDVMPpJnqMiC3FzHcW3qy5/bogGnMdmPngDukc9dK2hB2OlTQzzAvkKQ5e25/TltJRvrT5tf0DiYXMq4sfagWEDu+zl7rpXW2RZjLXREUqSUP/sFrd9r07P/7ig54z4si9mhp5LyFcj9jjZf7EgNnLjZmhMvUC4sIJpPXTZlFi5W+T6TKiaAvT0+shVMBijD5S7cf3T/Prt17NqX91TsVJenFmfZfB1AWi8mpw54L1qbVcbodIkwADbblvGVDBGDVheybRHU6T68X0HkW3B4v2pCGeWLbUZ1MzM+CNyDlUjYFj93HZq1bzmK9McdPnF1O/W7j57xJEHM47CnENTSMkGJkNYRShupFSElCMRuMykEXNWU0L1OStyl1TPye1pe0FS7PYfpb+mn+eXMkLB5VvTk1x9MCH+X/+LYdFvhgqnoABgxz1tFEcfVz3N2dz5l/8erFm9ZMmbfujNZJzkXCKCCtAEsmNk2FzMCttm/sgkqOykNAsZDseVINpV/dRN/7ADlKoORIlzQMRAvcafNNWGq0l71Ovj3Vi3wdsBGP/Aa4r4sHjrOeVqcwcgRST34hIRpN2uAdMzUk9rDMX7UGjMahDhIHfz0D5A4xNPy2Pm8ufZqZSRpukCUPR7YRagbpfxc5vePbedSz/au+Z/vz3nvTtyuWLf5H5cKGhrxLkHCSKBVc3yaYUv0u83OeC3hWZu0tx95Jxf2ayZ3pmaGr5yvGsnuXek4jhnbF78zT3fnINOfXseyktexM6ldGXTHHV/1aybH23kGRQmUu3VJ0lwc1XLGt6aE3DNvwT1v3hAEP1MXwUMZospjAUuPtd6zATe/aejzF2w1IqY8M8Szaw4nXD0W2F4SRzDX91tVCNSrUsnYHB6Gd5jT7LO2hS3tg+5aoXXk6o7Wf4+CUsOn4Hlmxm9F/GJKv6Zd5x8mlvv/ZxZvIYQ09U0mFrQ7PFQDUflUJ7MluLIKALpGKSq8zeO+cAUuHopqdtWmhZUATmSMB8utqFLHan26/meuRKunZorxLswYYZdrscPZNcdpDDztInOFNUwilZtKgMzIwBBYz6QlzhR1KQca22zheDflbMSizUXSwoIoHI7bFGWMvS1UuY3HUTPr4BL3XUTyNaoVqZIvAXPY+yYcnXuX/fUzFK8tgvXmI7tvbjq40VYvI8XLTKq79V0bsbYg/Q6BuzT5xaXfrJH5vORCw5foLvXvAcREaBl3PcS/6d+uR26nvuZ2qqQbj1SWSyH3FTlJKbcK7CxMxLD18xH/UfJIMJmx61mEIppRafRL22HV/IkMhBqOd1Ve8oRXDt3z2Sk950aVGiZNCwxd5FSw13jIfjnQTD6fUh6A2Nqm3b8ulVaa1xHEP+5xgw44qE9BHIyZ/l7BNOp+KK6IYpojgj6S9Q218dsqh8cuTCU4z0AnDHi7lB1yQeUsua+9s1s/8Kok0/2i1seWaJPw5qyrSnrLVwX9pRdZXuqNh6m4TZBHHTIZfWFVnTQW9yruUhQFMTdQpyq2nH5th9adIXdjI9SUeCrisJNo9LbA5mWmwO7nwWZzO3BXM2ylcNt6aNxhPv+vCTdiR+ikYodgPGDtG1PhgwZM57CTltk2IyeIAHPxs/OBNi9Ti/nck9+8kooLoKcbswtwvSA5O1b9n3TOLhT0N9tV3yv6uc/ZrV1Bf7XUt8+vFVG0rceV9Gps1IpRy4vVpHZFnz1voQfkkid9Ow73L3l7t3WJEqzu4jYZLYMg6VSan8zIsZijxrVwwyWSuQrPJENkPDjHSZ0me/ojBeZmb/oLMiZTMZcsJyTNfVVFaf9JdXrBOxDaDrMFuqkg5gpbEg7hJn4RsZ4Zqdv3rM9J6fC6WP35p7A9EUwQqERsy6V3yH8oqV1KI6xT7P1F4tO7GT6pP1J0jsHw+NU01lCXjXzOnb7ESjFoVNhy0xdyjTEw/JF9UemWgz6+h0bFpok2aJt2fY3SMJLtJGlDVRNiKaiUldkNREglMyFRrgGyCZiYZWitlmGdtalSAvpgnmCupcZEhsQiJo4s352eC3TRHWltDercgYs11+0m2uO5VDNw7OiSsncbEMEEIfEcrzuIyv8pjfZozcaAZTIk5nFjDpLWxxHXUVTEtmroLZEJ5AZgUJDFndHHF1Keg2YP8BzlnA7JNo2IF45d5P/xEDr/4eM4PD3HdLYGqHx4WAm4DK3mtx712J+FWU/BiNrErQDCVi5cgl7Ox5mrQ9ZZAe/lNp+Z2c/JRJTEpMlwMuniEqepyvUTOjIFUSm6JaHSgS2aLGnmSFhsJRijtWBtJjTP1RkWWrTVgCMoj4RER8PjdM62B3ifF1H+w/ZkaPuqmw6t6MUKe0/h76V+9B2MuKDXvZteWtPO3Sf2XXD64nFFdx08275aSTFq1ujPFYX4ie6+ARmC7LfSZr45vao1Chx0yI38EEILMep3EH8qWbHKSYmGQIVYRJMRkV2I3IbrDd6mxPINrr0N0xTGKuodAwpabiUzUyFQuCaDPMyUsd4kQzFRHzWJYoWgBXEKSsZsPOR0uchSWmthpkuZksAxsBG1GRAcFKYuI7etLs0HhspFOIZ9kgTWZps5sA029y3oNKdh3OjOQOrrlRrFcWRhQvUyjO8rJPwEmFNKwh2AasWW/W9FhU9lGQOvWDDr4SosUl0j1VxkgZ+8xTDnqhlQ7zmhk9hbhGKRflkH+++KzLWNX3RZYNLyKUT8OXrqV8TIWxexWxKfolYt894zKwemmfwhKB1eA2ZG5oo4uzkwzbEJksR2wIDUWn5kERcQauSeiqDnFVr/6aKMjXaqT/Vdw8cp9/8U5dddwoN/zpddSXrWfsWw4pB1a8eg0rFm9mhXsNm6+5gj7r71NNT950ypKnq/A0ob4xQkuCmDOX42dmncEOa+r4Xbyc0cW1ttDeanLrNXOTgkAmZhMgO8A2m4S71cp3qzS2OmOH02jUfDQVxeXaznBC9sy+P7Lbsgvw04uIBydIG1P4UolFxyckp04xfNxdKFUWMUVgEQ1KTN4eOP/V17I7zsiWH8U9lXU8cMxSJhrr6N/QoB5XkVrKFSe/maN/fr0fZCbOpFp0QfvFsdS8Wx2pHu3FbwoWNhnuaGBFs7DfGRxbj8aTlgKbq9lmVG1mdh6HUSSQHmaMfPgxc7MZwMsrMfsn8hi5s+xkeDdmRXcvQVcibj/mlEY4FiWApHnMmh5PiXEG+BF7WUngsfwuX6e+7BJWlZezo7EVih7p7yfEDm3q78SlTN93vCQrt/VlUl3mhGMiouMD0UYhO05c2IBFSzHpF0eMhbza6lzuy1ret5TrPScqzpnYpIleg5OvhhB9f+ljf7Nn5QVb+Q/3PsHvNPQqSv5Eyosd+/d4XjV1Kdd86lg0NZjpX2HYU6O08Cz1jbPV27LcyVTN6Vq7NbLmhNPSSi55/O90fdsl1/YUiVmG0WaJWAXGzMm9OG4WuFGC3agmm4PEo6MTce1hZ27R6u0VBrbv5VtfexNiJsVdIHdkSKNBtCjghh21vggXO/z+KmGwhN9j8IMMNmeEfogfGcFREbrB0VgekQXD76kiw0WS6YDbWsFtdWRjThpTDm0NGtgWWeMasKvEnvSj9zA2dRyuCLVvnuNt6QP9eLdG4CwjPM7QR4pwlKEFnOhsLC1zSJO6cA7OiVzSqGXPuv0j509HoiJm5hDKAx+nWn8YmSVk2dldXKqHkns/REGGxL2eoO9FrEyQDCwiLwZlJG6X9XE3mSzi6Y8+k69dfSuZrgO/E0IDdAIJj8C7fya4x0BIUTvtt7apFr1iC6UdP2VoeAXV4lqGFtdxpZQMw7sYKxSJR8f8TJL0gS2JxdZEyEYXJyemaieGkG0Q0xUO+nK0ecs3kjZIJW/4mO3IyQuFOCQg2C5Vd0kQ+w9CdEXpnb8eu7b0BproFEQUJIDWzdjOaZ/bge0sw3aLsxHdGCtPxKLnmnC2mBWQYNrRdOR6hq/6oGss1oP7Ww5KktDZeGhdomzNBnAVgjN2Zj66wZu/QrL0l5mXO7NkYOzJd/xLOrV0GZ/7p7fBPyH9pMjSKpVn9+NigdBcJ5fPldKQI6PNWjNCXDvPbhgewWdGiLpbYzrvpHU3hUogeaCCOkEbghYcEkcU704p/
GCaye8USHeXCZW4i1vo6dddxNiWfiYuXhvb4sraOHLnZ5K+UEUeLUi5o3+OXoClfF4tn6qMTv3p5n9+ijoJkjetels69DdMVp5NRkbQV4LddkgPUw7RSreaxazP/QM1Xi6qw3kCTOpm2i8Os4JUqA71sXb6C2COXdFZZGEd+H2gVcQm0ewRFKKPYnIyagNk2TlHRGi9rOMFH/wPdtw7wJ2jRcpLximV9iEuxkdlfBRY9bKjuP+z95YVloNsEO9PdC47xSQ7NoRonZiMCAwgLlLazmpXxqcH55TNduM4hyOIuq3e5Hv49KtWG7pp4PS765e/5LnNvGtoJnsMkSlMi0DBzv3Cj9l180BcdMkZJvZyFzWe7LC1YlFEM2k1v7A8N1V0aMwkBwALdBPtHFSQ508zbpaYXLOdelSNG1H7IbifNGJ/z1CUVvzuKa781FORB0z8lhS3DJKQEZZFWMkRig4Vo68RyLxYMWR4qeBCTJAIlUDDFTFUGt4TWjNHevKTG5EZoZlgUzr73vLMlmlz2ldHJF++dRLNEvy36+iVHt3nqN5VsNLyirilirOIiV/38dSr/s3G71xF7bbycD12zzLkzc7khJyrfw4pgrXNQBB1r5qY3v/5rZ96OuLH8DJNCEtJSr8kpEcjGhOKq7CqO6ggH47b3ez5jCwZ+BnpzEliugiRGj6617L0OMEKlkgNiW/BqTDgbmF34+U9Dxi7j4BtACuT8sQHtekGnn0TI0fdgZ9ZTCrrKZX3ERdSQkGII8H3z1Df6gsujpZ4V1grnuPM2YmgpwgcCyw36EcsElNQQZEckdhqcrUOSOHcSRptyESOThGTTOAeicM3Vf1XZ/bFd6x5ws5w2fOfDShRe+BMaHqcDszbUy79ATu/M9yX9fmzDX2BIE/FWCsut/bOem3RzhGivVozD8cCz0ZhvTPYB2QPnTtL2CHU1PnbTfSHXrP/CsJNX3/X08b/75mf5CXX/x8+bRWubtNCz9LV5zG2tDLdlDO10/dOccWqRQzX6zipkQRHQyIgsL+olDWmIbEE8bRH+sxJ/5SyQN17VIRylpE5oe4cnUUw6So2dTXPUJoxokpgxaLU7krKnPQvW3ngzBFJJkHeOG4Tt/RLaoPszSJ7+c8/z5afnHS2kX1EsUd7U+tUhB28h9tc4Ck3fvC821srNzj4TyD3kaWPI1g/ZiVSy7D6ow9p0PmhY1mkRNE/31J9F8qwmA6ABESqploS8ERSQaL7LSS70IG9sOv5CwpyqmcTUSPjggPUe34OlVGWv+wYLly1hButQmWmilEhLjlEGrjY471y/Ttfxklv/dyAxX6tM78RS09yoXGqEZ3gLF6JY9CcJbSmCsymHmcJ0TuifulITursKK+57ooz0VTE3ebNf0U1fGti2/jmtY9zeuWrLhSRFB/tJUtX2TAw04SgnPreS6AeoRN95cRn5wefvVydOx9hSX6iZqFUpIUjlu5a5txZwEInDvjwBdm1TyI9QQ1z59o053PlCs81F2qfc+4qEfft1HHJzU99+ANP+6sv2Q9+8lIpba9RW1MgCcpwtWbjxZjURRKc6+oIb7u8WbD10xmTvsCayn5mYs9osUAhc2wdKrJxfJpdpQKZb2KzTahFXrSjfuuagM1IjeAcfVnK4nqNyaRAw3lqTojVCE7InO+y1i1L3pc1rBIlUrDM+tNAlOadfdNJLKtr43b2vdfzw+cdQ/zkERm/JCbdHLHpXVdbNpWchdpFidmx0hoc11L8Js5EP5dJ9TV3vOfJKQjloU+BebLptZTivbh4ikb/Nczs+sJBhVUOYn3nk3W4tRTiP7VG44+Bsoh5wKGiZuYlh2NniKsgyRZLopupTL/0ALifn+BgQUFe8+TvkvWvYnFfIFqmEBviGnhLOPpJi7n5u/Vy5KeWOO+PEuePc9iJZuEUM9toIksMLTk1Z8wSb0iHqzMXqm3WRceb8wrM629uzQU2F4TMm9zmTL6UqX7j1r+Pt573n9u5/JnPlSZbRW5HXRW1innXz2nvuAmJFlGd2TXsQ3w+wotF7PGGDueh5HzWyzYUq4lfdr1GNc0B9B8u3PAQeoZt7uebEzAVjbeZt+8K+s0gesOKO/ZPr/2vrXxx/PWSpGBpwIr59JDhat02Tkxwy5LFzESRWHtChlEMmVWiCAwZbtRt3z+8mfVv/Hsm4n42je3ngf4+iqlj48QY9wwP0gyVuXuwSDFA6ryYSE/XeiBtUAjBJuOiZM4xXGvgaVDxRTIn1CLfFTZFajgyc5oriEhDrl1N6At1Rup1MpdxX98iRCIeZtPs+ocGU7eJpNs8J3Mv02fX3uLQd+PMtZAtYiZqfrcSnq+ufsXt730CuSB/GleYJN1zCnXWMdh3LXVXoj71vw5bkO3AUDsTL0/EyWdNdBlCHZGMwADBYkwyQeptRJfTkqVWOqzt9PS/+jl3/up+sqMKxKvWEEmDpJATrsvuktNiYwifrfWWbApwmlM91Zwdo8IKwQ0IEuWAAzNrmtw5JG7tYY+H6pHY7MS4pn4XESQDblbRfxexb99b3LP16OpKnvb3m3ifN0SGMXFEtge1QZE4ItRje+JXvs0DN6wq+Ti9MFj2WgnxOSL056M+u0ewdAPq8pJjbn/nCrKb42oflrPVXAd38FXoAGM3eT5NnW024RtK8pWJaOC2kXQq2EyFOz98PgWMacv7hoe1TlRXlIiBRgaibB8oS5id4pgnS5uutTdjpFazp2zbxqVrVhBImIxjUo8sqTbsUTtH+c3KAkM1T0GNHckwWxa51qDH+W2FTUE2E2biBG/GQKOBEPLWWlHGCknXui2u1QwxkhAxkTipRo4kBIrBzBk8bes9fPfo9czEEcePTSNjCXJ0P2OAXjUmw1+/yyhmJzj0P0Vkfathz8wcyj9B5c23fMhSC09qn7fAxe3z17nwQQFC7OBvO3MMgRUIyd14/wBOR/DpUURuCnXTFnwAi3DxfdjMeQc55UqWP+fvId7A0GKHG3DcjVI6fyO+OMzY3l3eEh2SGb/BOTmdgXAm5k4WiY5WdASzYg6ebiUwJS/GdTJEdnV0dOF85cC2pzvOyg2rORULILcCXxKLv27r7t/mti/mxLGVXPv1W9jysQo+Oh1VxQ8FGPeoluzxn/8J478aLO+9fvGjna+/DHMXOvwwrlX2tQO6viqdzoPrjtA7Rn/25td+aJWkOcgtMRBvsl2cu8h8+MLYSrl91VUVXf7FWxh9x/1MvfL/kqQB1HBxRCFkFBsNZnzCZCFmuN6goDWClJnHl9ZUvOU0cPREhVKWgQT60ho7ywUQY7IQSSWK7eE7ajzQ7xkrltk87BHTdrWnc95WOc1y5J5ANYpZVE+JgzGTKA1XIFElSHdLQhICy2vTTMcxo4kn1mB1Eylq4JjJcbw6frr2KLx5llZzAP6txwzworvu5K7hRew6fZHd/qhzOP6tl93vRO4Gjmo+Zy+kt6rPPn3y63+d3vwPLyNphlq9hPdQBdlYuDVF5mvkQGpfx7lPg5sipJtA+4lxFEo/RiWl0ng4mS4GHc7LBc2j+YGf0z+4hU2PXUa8tELVVhHKnjRWEu9ICgnj+ybiCLeYauO4emPPGYWSnuKDO0FEjgFGjJBIzkmtTaFsDo7TvK1xzjShVsxrMneg4IK7tXtCclNgzMxhoiZ2t5l9RSz79+dcWLvn2z9exPrzZrj45Oe2jzsDDCz+B06oPYqZP1KkDNW9m92+6xefI33htWbuyZiNNE+iBxuVZT1GOs2lnOkE5symjuwwfGo5qFK3FrrTud0i8q2A+7fi6rXXD3z7l+GWHz5Xqq+oM/SJk9gysBTe/bdd3z1x7zYWN6rsjVYCDY6anOG65YMtR7NrrqUBBQ02lNb55YoRqrGSyCgX7NzF3UOPQjCCwGgp8PC9M3x54yYKIdDXSGljDTsnlWBEphRC3hPWcEolEkIcUQ7GonqGITSijGpznHwzz2kAE3HCTBxLSzEEcVSiAjNRwlihgAJec0V6/Ph+7qoLk1FMbClCQqk/qYdKNtp6mqY27vDvGdpyz+1fXfV2QVJrlH4D1YdWWlro/QXJBtbEH0WYZqqUUK0/EdUlJKFAXPohiqMajsVrROyrTFbO5eSnXcL+MMO6h5dxpQGqUwGVmIENZSbvmChnBV0aiz/Wwema6WniOAHjKHOyyNDIabO1VWbHWcoc2pXZulw3kblrAuhnqXwOWJaZF/9hUfO5ZttV7d/F6xemr1h6x9Ln3m9ZMsC9H3NM3nUSFPqg7oAf8P++9VR+MnUr4/fupzjW7yoDlROd+BeLyh8iukbIsByF1eElLIyDtybyyc11fdV6hLedY2v00GR4Fg/d1bMwh07JZU4qXsLFuPjjuqjvl4NfuaVx5TUvZKAR6E8rFEJAvbKtfyQPkbZsphpF7Cv2UYtgeXWancWlxKr0pxk3L+mn4b0oecG9EII1fEwxyxhu1HigPMATt9/Pj9esJQ5QDg1m4pggiDdjqN6wWMGZMl5IKAQjOJiOI+nFWS5mjNRSvCl7SzFBHKWQEsQRae7O173vSEcJpdCwTLykzrdXKglKosEqkRdDKGTKMRM1W1bfzyWr17JxrEoWBSqRsKvUL6d+4mrvdmSfU7OXKjrjTd4Xp8kHr/3QWY2caCVA6SYrx7/GppYhrMU7I5O4WRdPqTYefkiu9UJCa70/nOHM4bSfRHYSfIXUTiOkT8KKYxz34t3c9tkdnP1v6znpL3+GO9tz1MA6SkcPMXnZ1rLE0SrnwknVu7Kzoig5wxOOBV2J2YBI3luVj663VkhIq8/Y5jFHzL3oOfW6OR02zBH0DkVg3aXyZs5Own7Uf8/hPl3dXbxu+eO3hee995u8T95NyrUEHg/AUr2ZqZE7qO2/iq9fdRkkAaeyLi1PvDIK0UtwuqEtlyZz6OdFFlIubf6rOU9I7CANwIdjjNvbfH5lvJWdQeR6Ef7JCtG3hq7YPXn5D58hyetPlMFGsMnE05/mgrCorpTGxnDqKYztZkVlhtFCmSAF7hkcYbhWpxoJQ2mNSjREMeTWFTPWTU9y1+ASFjdqjJUciQauWLFSIlOCd0y6uE28n4kwViiINwhN96Th53J8ybzaeKIBwShngWoEzoQgQuogCSB+dhiuADUfiyO02cYNqHtH6kREc/yPOiWiijPjvJ072Tg5xjc3bESazrKYE0QijIYKnw3GR+MsrTtXEyOPDJP6EuKhH5NOPZeYB5jInglAKbkWIaMvvorIZEGGEHtwAZMxMPQxBsIufGMZ+xrLQc4n2CAXXHUxey9egysb0bIqo/e4ohdZFvuB49X0bA2Nc0Q4CZGVgpTBics5i820lZjSdpuXyewgIz+XM7qDH16tFxuEtNtrOwnkpQekY5Z9tznwAl9TZ5eK6j9q4BfDx4TaFa85H+enUH8rxXgVhVoFAybDCTyVWxlMR9n+yYT926r9EvMkxP8Zqud4E49Du6Zm2ywPc8+2E+kFqOvsUNKmQbY2U4VIF8EbB2YjaBHKS0c2WrpKUebERcpur+7zmrjP9P3dFVuutD8jmc4k9EcYSn8abNPYNNcsXwzAeTu2M5EUMUuYSaASO4bqGXXvyJyyfmYv9/Wt4rjxUTZO7Ocbx2xiPMlpovrTYOunJxjIJrhuySoaLhLtmLwxp+2gzVfSGTKJSdfEnrmqqT9tABGpoym8QuYhE4d0ZBnm5OXROTkJMSGppGSJI8RCf5ra6fv2MZlE7CsMEJwwnTiZjgqc9eFfFsO4/3IQHXVxeOvz//pvRv8u/BfrXr6b/Tv6ZPqWiLAntah4E1n9BMSGyLvZJ8BVUFenKNuPnCCPDF5M1Y7GTb2dBh+iwXpOedP3SeKYwipj8SLHPb+MktJAYbk6d6KYnI1kZ2VxtslRWiXIgFrqpMl00irx+BYtZ7N+qxZmY1ualCRNUr9OUesUQutuZu3O/Aqiph1xc29BFsSBqCG3gn06xO6rcdBRX4Yb37GSwDE4gWJyF7X0WJa6XzCdwdq/WImLJskqBd9fzh6RWf11gewpiFsk7VCr1fTeMQBewBa2xHPFGMR1ZKp1/vDv2Vozkof0B3jGrt3U2EoAWjtLbs5wwSK5XOHvQxL9/GHv+GX2jbHXShiMCPmS4kxZ1MhsMokYqdeJgzKWxIBJXxoMjH2lEpEaiaZsGpti81ARMc9ILXDMxB4uX7Wa6bjQ0rZEpkSaUveeIM0nbtJRazjwtm23abYnoHaXobylOBMaLkLmJgCCotEsRqB3lqEZsplDLBBcDgYtZWprZ2aYiWF/oSSZcygOFbGzPnD5Iqn7/1WX5Ds3v+PsPcWxupT6xF6SJFx9e437vlph9/t3EZuQpceCxTkYTDIEZ5Hsx1NBJDxUgvo+hk45lSUv3sw9b93N4776T0yProfiEvSWnQWz4tI0KmwUJ2c4cWcZcjLi1mP0N31IM/HWnrzQRfTeBDO0uIrbYytzKpQukvqFayItIvGF7ilHD83FHnWPLxNvbrM3+Upd9QvP+8Db7vnWB9/D1G0lNn95MZFCORplJpQoD3+HmbE/QawgHwjvtkvedQ6bK8vXx44/dmYvM8JKbVEOdTbCzqbQ5VBSxLbAR+du5860nMzbnoeWkrbmRRo4Z7bbLPoXLcgnk/smdlz/uQvE9TioJxCroYgtq9eJQ2B7uQ8VpC9NWTMzabcNL8m7ec0YrmdW97lVXDnT4PqlI51zzOeq1geLV2p+vY7DUCkeQiQJLhjReJ10uIC5WXx5KQsEJ1bzrmuO1SxsKL/GWGFJtWblLLCzv0DVx+2MxfGfujIqVhvRDX/2uGr5jhlJjyvTlwU7e3/E/rtqbP3kGGPfHKcvmiRNN6JEBCuLuQyIms3TKRA9VHKi1Zz19n+nf80wt/3DN93iJ505YuXCJu+LD8OFRxQCJ5q4NQYDIuK0WdpvGVOXg1h6EJF1Ep71ghge/HHNWpWDE9b3cFbzGeow4yT6jln0wdrYspuWnHqrXfW6JzN03vOYuPyb3Q/c30zEChphsTz16m/Z3q+tLKUF/+xUeJMYZ+Qd+rNZKOlopc+3q8qhwSelK5d1KGVC13uBmfXk6dR20pmx1rYulV853N+kIbk0npoMd/7jI6XRZIqyXqiC5tF9qnmCxjkKIdjaqTqNKGVb/5C0sM1ejYGsbieP7uPegRFW1Cb5zeLlOT8AR7Iz2mbv+FDmcXdlTqyrUaQQAt7MapEnHGRuUaShCW0T0pyBUWan20JSD4SCxwwiM2v47uRlOfkVaXoCvnA9WXo8+CpOlSyswbtxCgdk8zrE13Ev/eiy0shR51pceow59whwxyFuKMN8ZE3GXzPDNSGM+cMT1zUWSHoIXSsic7O2YU5mZ+GaqJge4tPvFOQm7NKZI6i4a0TcJyz47wo23Wgo9110PFpTGmMjXdfh+AxEp6HZOfzQvsNb/2rFCd7CGw17gYobbIecXXzM7cIN7pDMSysqmzOixnpXyeiCZ3Qat3YpR6xDdXiVIFganFVxNilq+4XC3oDsFZ/dF0S+bDN6hyYx2999NlPSyNldgCAi5VSpxJEFMYlMckw0RryvTjYUE3mjL61bKTMKmrG9b0DSJuxRCBQzYyBtWCEDR2BvqUQr+3sw++tsLn3u4eRvu1e4EAIN5/A1RRoZEnsQoV7qbvUcSOtWygL7iqUm7PNAZ7NmIi21UpYSxDORFNqKrHPn96fBJpPeOehi6RLS+hmsKvwjmY1QypTj9YtcUXj7Q2MI8aUBfOw1OKoaubEY2eNUlqhqIRLKTQoWcbObx+Z6sB0NbXNEU+alY23OsN4jPCc5P4OwVZB/RcK/aag+IHGZm981nxt6sHAtjfpJ1MpTnPH2naA1qqPXl9729hVPdyJ/ZfhTjBREda76n43xZ+nrekQ20nstZIFS7vzCgok0R5tJh42UIFARJ/sR9hnsQmSrClvA7m9EtlMc+yJjNPJxpTaY1O56/UnZo552Me4HF3L0nbdyu3OI1UhdRFlrlFOzM/ZM8NStt/POc86x1BckFU/UMMKiGOccQWAqKcpkkiOctVmXzVW0p+4hdU6s0K5BHPKDU8mFOQnWUSY69IqqdARSpSwjiyPwjsTlQpw1s97WoYyDeBlPIlTkEM4mOBWqPpGai/O5Ch2+TGfY48x40Z33ctHxx8w7Vq2aD0YM9lEcdfZk+9nD8wjF7Q9NkE2D3PG51+978udv/uF5Lzv5h1//v98sSzy4ytATLOEM76KznLoTFbdKjDLSy0c2OaTZP3ZoqCRrjz406zVseq4X1KzBOgj7Vdy3g2SfnNh8zG+Wn3O72cwqKldHwHuBt7W/c3T8ZR736rP58j9O8Ih3XU967dmSrbv3ZJ80Xqdqz/PCYm22lDY7kXtKXQ4kFlugXGS9rrkVWLfr43MSqbPQCUnNkikk7MPJDpOwxZCtov4BcdwnEdvUubEoZmbf8b521vvu0LGRhFDLWPKbnXxr9M9yLHjzuLf+4EJLqilHt/2lIo/fsZPrlg4gCPuLfbztUY8gcxHDDbWpWAQH1qyzqlir1yO3snO8K22VA61X3tXmZZ57WeWVlWnbXyhT85FkTjqqG53HcXO1N6WQ4SxgRHgFb0YWCf1jSpYI+4fjZq3NiBRb1Kixv1AUFZmjXlvZ8h49Vs0JvJFBfxqoR8Fq3kmb1iHniWGkWj/EICFCWJKfQ5OHaNRaaScuxOxizv7rb2JhBMUzPLKWyV03ljLpX6n4E8TZWTg5G9zxGKtE6M8xwobljXjWJOieq28PaIDnCmaLv3h2WLhb6POWJ3CkJsiPAvrJmpUuL/ZN1Vc9415+cfpzqA3eCpPnzjvnheWn8KPKRZz1mavJ7i6WQuRfIfg3GRw9iwE8cpGd677mlk5rF9oMGgJjwA4Rt0XU7lDjDrXCZnxtOwUbm1g5XHnKq7+f3f6Ss0nGa6z58QN8vvbqlhqRiJw6sWuhzYgsoy9r2HhSZt1MnW39pUPRpvRlKbXIt2trrS0eWWaKpxwypqOk7WtEqvSlGcUQEBOmEs9MHBFprgIio1nX9fMSey2V0JemtrieMhnHTMcR5VBnJkpQgSQEUfFkznUpxSQEEs0sSMaa6YyxYoGJJJZUIuIM1BnB5/s8B+vA6soEO/oGJIjDmTWt8uxMsYW8iViVEyb2c395iLFCwtLaDKkkBO+bdYRgx05OcOL+yZ4WufV61n13AnDJ+h8AMMWfP0RBdg7xDudegboPUei7gaXL9nL/beswezjv5QJuuulZ7PrNsfzsfz+RTW/+cdn7wnIHmyLkHMSdrV43gV/pkHJONqjM4osPNpdp/tC2QxdkE0O2IdEnyPRfosHaWFoYYsu/DlG5aw0FnaLG0h5nrHDuD77J6P2LsK2L1zsX3hyJvBzox5zSk6xPHrIgNwXYuZymp2Yme5z6zertZpVwg1NuNnPbJSuO3/TB02uP/uJ3EFei/uu7+PVHXz8/dW8do4QxXAD1sw5fc04esRqP3LXfflEc5pgf3sPe145TySY54d9OIL5wKbU07ciN5RZqrODZUyzgRCiGOg3nJeAYaGS2dmaSo2cm+f6ydbjEtSE9WTMjvKJSRUyoxo7xJOa48Sr7iwmLGzNMJp7RQh+aJ0oFjCCd1s/sZbffy0TB8+2jN1DO6qQuwkRYXKsyXihKlo8MRYFyljFSr9hEXEBdg3WTdXb091OJEkmd64IHOTP6UjWnKauqNbb399HwIl6h5j2RKSPVzPaV4tmwqemOO8tbJmNVllUrDFTqjF89w+iTljBVHOBZ923lO+uPYqCRcvLoKA0XEcSz/y/up3pTneUXrUCWGNFUH3u/Nsb4S9YzszpiyT9uJv76a9l55Y+PXJjZuun+aAt160NtALNI1CKQlOL6+6j5ndg959mzP/wA3/nzNRz3Jz8rJ/2NVV6SE0TiUxE700xPNWw1NFujzM0RyLllKukS5vmC3B1rS85MUTGxH/rMf6g+uurqv//
nF+lzoyskdttM4u3UK7N0o3Hf7Tg89RnhzDdMkpSVPWHcl4vlC0ztHVh4eGzOdzmCZnOwyg+6VcE12xbVhHGFu8XkGkf4lYTkN9rggeoda6cWP/dq1YkBiquNy174hOZ5jUXHj5F8Kmbf4wa6o2vrii/tBV+aZLpcYePVykc+sGreRbz7wtu44uUrEG8kUUwQT5oGAnVw2qQTyil1xEWYSo4B0EZeV244JHM0CrDpjpTRVRH7lxqmHg35UADnwVTBCSqevMfBcC2Fbg48ZJYhwLq76/zrm7sVbUVu51fLl7NzRcZFbyuRFi3PDKvDBVh2v/K5N+0g4gfAyXzg2Ru59CUjmHNo02f3Gjjt5zXe//EVswyWIlyyagsf+OgSLAr4GiTiWfWAcOIvK+xYHXP7WY7qgHWzXVtOqictGLDkXJiiNFFrEKuROaER5RwmjoCYEtQTkRCRUbUGYAQMj5GNG/FYRjqSoFGdqOiOYL5IoBgvxdnfUc9emaOeXd1UGoIVQCO8U/zy3YRkmrBvBJteYS9vvI/tF51KcT3c++1yMSrJajE9Fex0hNOC40QsWe1Uyt1T4Jtr01uQ56CDJXcfyAzczeA+GoxvHvW4+yYvfvIf5iAvSSnKdlsc7kYRdjRZSYoD12Ghj8ffcw8P/NNiyqE4PB3XX5v57E+92nJnuR2eDWylV9PBIQuy5WxdAqEaqd9hYjcDV5jTa0z9HWNbhvZvuPA2ddVFxEvgp899grTYoF9vH+SuG1czef0Qp7ziAb7/18+UybeOUOmPFqRDPe/iSSlPhmLmK5FSlObMj3zUjjMCDSIRfHBEYFGICCKWehPzKUhTBHK4IU5iVJ3lYJ56jghQjzqPuYB4QUKeqXZ4NHP5dA8P2iHINAkMnCioAxzmsWBpizhBVJxrjkJFxMxEcrqekFmc/9oUZEHU5QFJBFmkokFBldg8zpyFnBC7KUjN8CUvvYk2FYkzTMjBF945E3JCxrzrS0GaLaSWV5IFZ7khEszliB+XMy+SpYI4I1KV1IulkeEtz9g7FA0e30iINJVqIUVMCJJhIUjdBFd1RCkaZCJILHpEBTkSh8QnErLP4sOppPThi7dhmkC6isgaZNSAEopHKGFtKNYMj734Stt3eQnnjb6V/UzftrfYWFRa5TTeFJs7FfQMQ08EXQcMdgiyLmCRWxfnML9XfPpFr9mn4z69p+/sffz8qS8Sp03zJXsZGHglpcnXA7QFOfLTZKGPl/3jjdz4QPVU793fZqJPC2RxzrRnWO8Rn4eDlGt9sWbCAyr2M1F3caTxTbW67jjmGduqlVHPpc9tcXopZt4e89GrSCVDspgtF9Vk6WOLfVoKS51kK0Sj+x54xPE7xp82IroAOQ9gT/6P2nIfh/eIqx6jkuSllObQZ68mYo7MNZ+vmgnOMtei29ImcKez/zMfIJO/ApJ3SIvhUAMhw+VRL4LDWSvFpagpJtIcTOqbTM4qYg7EmTmzQLCWYRNzrk3fI2YKljXTWb7ZPROamOYmak/MazMCUETzsooipm1B1rnpRzFx0kK35bbbDDUjpzIWk9Y8jib/SC7IKuasVYTHNYO5ZlOAkokgeHOigqXN3IJIwGE4jfJtqyYqhtMs909cnQZOXD3CTIKTrGZk/yVHwKPuDJHMCfSNwOI9RnUt7NtzD6YFyEaAImINTAImMbH/EWSPJDiIoq2E+qk88rU/Y2asj/raaV76gXdxxdiz2f29UylEgdFfLkl8X7bMCCeIs/Mc7lGKHB8hS00oINqa3ta0yCJYrCZ6pZm832dLfuzj+7OZyRHu+uRpRK5FmwfO7Sfx9zCcTgDwAOdy6h/vZvFzfsX4D49NrJw9R5z8tTg7Ic98hDYuWXsMp++Av/ZmSxQVw8SZrzuJ7stcdiUql5j5X4+FZMvatfvSkWNSLr7wwmbngthTf/AtxrYNUnzqL6h+6ul96nVZQ91ROD1BNZwozh1njqMgDAvuvfG7HvmRa5s9YQtUOO0xX5vo6y/I17zjqeoc6qBVhHdoPjRdZrumcrHxee1W8u6kWQbKTurmjnJNs8Ri5hEzvOTwxbxeoZ35eNrY91Yi1Yx5wxmaI1itWZLsGO+Yw09bEM6Oto8mvUu+T9v9nwKm86A4nbObWnyjbk6hSNvTIOYjzaSLAlHbtqSNUGySPDgTRD1gaN7r1S6xuiZZYBDNOcosNLPTSiZGUEXNEVm2xaWV/31EBFlESJwnDVnuhLgSaauJ8gAJ3MHke0xl5yI4tHQnQoNVg28hG38pDSkxkT4BDX2CDtBq1PoLe4P9+ltP4B+f8wFe9BfvGhDv1kbiTlHhYYKdhXC8GcvMzIPsESv8cyrRJ5Zu2Lpzev9qbnxnjGXHkbj7iQuXseJxr+X+7xuJ3E7drSdQJgvwzHf9nJ31PqaZGfS4N8YheaMJi5AWIWaejzPLp4HYHARar+HWHcAnFWwHcIXhfojEV01Wk/uOfdg96aIL7uIbS98mAH9qL7DrvvQCkixl9Pb1fbG3dSbRieLSswQ9w4iOUbNlZvSZEYkTTFBDxYRv20D8klvf8rDaQl3WSV1Z/oUf2WnLz32LOP9edc0yiR0YDtk9y7jzjdBOrVsTFJIba21ya+cuapvhREJHztnNggpEc/1nXVX35io6WhbfnKLShLyqNHuFtVn+aQJTraUsdDbtYHOApWI2O8bVzcKCm2UzyflOWhyKtCJ3JHf9xVrfc7MhVtOFbq1Jfs8ubzKXDvbRZlYs9x2sCaRxzf9AJcsTwJqfo8WYpmYE0xBC+o6Z0bs+dETmR+aC7EjzBm3DCeLyGcWtZ12Uz1DXjRiPa39xVenDAIy7NTQap2NWpOTvoiQPEFnKvuQ/ySqfBOsXLDKzpAPc4Oykt/wc7yMS8Vz7no9xylteN+idHGNij1Q4XkV+oFPhZ6f/4w3ZV+X14ouj5rmbRnYykdUpJpeTRTvR+mOoh5MpMU1dE9SKnPjun9M303dUw6VvN8JLvEWFWcS9tcss1sESYj0aHDpEwRlad87uUpNvRcF9x9eTOwobx2rLHrWP75z2hwLw9Bv/zabuWMUDPyvGDLklReH4gkaPTp2dK45NhixDtJQbep+7edYaUTabnkFkszh52o3vfMSd9AQk5mbj2O/dbZvcivOcc99tiC3q1Tc5nxt0oW3TTSVkHcim2R0uc1IH1gvs0r1y3QrFWt9vWTDJ63FtvHPTjnfELJ3FaelN+LnAVEdrPfOOI3bPgOw+E520MV1Qvo6eAZgzTKaTibXD8lvuYWiz/a8T4ybmnQUundLpF13xvBV75BCgL3a4brY4R6GYUKvWmt+PGCpk1PQSGrIB0xFinWR58tU8kor3sq/yajJdhXPjJIyx2F3FTrcYS8/CuYyQHt2sdEacdJTnzq11hGtY83/uocYQS1cMURpRNBh9I8bP37lJnv6li+37570KL1UJElsU72bQXcmYnkYxLTCkRzGZ3IRLV1ITj+mABGJOf+JW3JkPnCdE7wnOHgmzQ9Mt5/yaF952Z6vb27cFgxwX5Apn/usijZ/fuDlsf9jpyjVv/QNEjCdf9DOqTPPA1cuL5XK2AXOPdhbOb4ic6rB1sTFkIHl30Wzb4wLwtOYzkEZw+mrvsy/+5m/OlwNMsbenfntsBYm/WOGMVmtUZ8Q0p8R3ZGtrDxaMJBwCVPfInvKQYGJH5vjtZh4zM53TR0+e0B9zaf3ljaTw/Uuf2t+F7Dqci+qVBG2rVlOlVq23ATmOfsuyt2IkiNemDlPGoyECg8RhGWIREdMSuQfMR5shjdHacxC/FSyiXLicSv0xFAu/5N6dV5I1x0tu+Zf85KPLryCbHmHtSVV+fc0ZAPb9815GzChld49N2MNyaheZabpmhnBrTuMlDbARCcR27J9eFeuAvFDFvRN0g7Sx7U2ghx141wQX8hqneTPcDiT8BHNf1UyuGjhz/9TGF1zPlfw15/3tlZz0t5fzyDffEe//zeJjGq7w6FIpfaKZne1E1jh8EgNKsCDdqXrpLcDd5NYmRVV3bhiSr0DvYZItRzZ1fl9EfJ2InpHn72xe99F/t+AeSGn9rk53ZA6jcyx/2yuRBQggxFkb0tsKodXMvjyptZ9c8bRleAuHxBByuH/vdC2ae2pS0vAZ8Ouw9CwgQm25afXRRG43aViDuRrO1FIG0bCBhmxlSH5FRRqk2cb2EPFa/ZE9T1zfnSOwtl4DElUwK+K1ANIgWB+D7jdM1s9kT/PzVWCY2yBdS4N+eZ3+jV361mcUzcmrDP5GkMW5ANgB6TXajqC1ITLBmb/HmXw7w/8HleSW0mPvqf/6mS/I8wJF4/QfXOsGVzTWI/6R4+XJJ8Tqzndma50SW1NbBLQ918UOwa+VniA+PcNN6giwe+GNaAwODGaVmclfiJeXIhLPaYH6vX8d2Q6p35VRN3onkRZu6GiG1M6MazINHxmuUBvQjIq4njMf7YhrrmbWT+R0hA8S9HwgxlEn8dst2CJUAobgpULmHGW24FNPJVpM4ncwU3tCz5MNcTuCUilM4/0+iPaQ2Qjp1DMOeqGLGGNGBuSC6y+y7f++bimR+zMTeY2IDLZsXCu3JbOd/9bZZ9Qco+0wS735O9VnX3cSf71w2cl397/1p3rJhc/kdfb33P3dM9h75br+uDR9Rmb6fFN7omLrVKQAJl5b3lQP/grpQqVJL8s0lw1RxInBKE6fFc7bcMVtF6zo8Jk722cVw9kF3xvbFHt3sYg/ytTaAHhZyC7//wX5MOxf70pkRx96k9OxixSjC/La9vgI01nQV/3LxpGvHn0ilKoTzJQXzbPIdoTuQnrkVRB+g5O3Iu7fMd2ESkxDV4p3e80ooLoMc158dLNJfYQaK/K6sO3OUVaklAq/IPL3M1p5BUV3L04V9aMgNZAG5qcQdRAb5b6PUxl//bwL7Bv4GjNTT2LMFnH6535kO/5j40aX6HvMwtNF8LQySHPva/5YejEkBblR4MsJ9r0d7z73vndc92h77f4r5e2nXMxj7Xa+8TePXx9r9KQoqj1Tg55joiNNnmZ1edbb7NDs36EIcTOfZGawyJSH33TByitKITUTkdCc3SRNjuhmEC8+bWxzvniDmW2QOWMj5PdciH7/rPGBBLnZViGdqUTo1dc9R+KbOXV3UWbV7x51Yv7XenHA4IgOOj+IMOf1AoybQb6MuL/AdAAlwXRl7kGaw6yMDzGZr5PpoFgwGrLKvKtims/0aUVwEQ3qLsH5OtY4jYakuGoRc2MU/E/BTbO2/83cP/0P7UuIi7ch/IbHfOq/OPvPL0eL7kTIPo7IY3NCv+44uAND1qTjcagzMdFUxd8m4r6E6deXLK9tjwarXAPy0/ozOK6G/OBjL9+gMc8Sx0tU9GScxc16hualhlbg0xk/Ldjl1ZP2Vg68jbyIPPrsd175SfdXj6ptmB61ybhM5gLFoJw4to9fLVsrVXHUdo9WBtatuVKQZ+qCPUbzXb2FBqP9/+5LD+Imd3RzHYYybDKm3msa/2NJ4mqsJokGW1Gtcy+/mwnXs4kaUZQU42N4+QKOFCPCLAILGOOITJo3JWRrwVJMzNTVSfxdOKlQyc6kpmspFy7HmWJSQ3URpv1YWCKqZQnZSknTR4hNPYWi7OregC5leupFTKdrCeLPQvmUYucbpu1ykXXP12wVBwycOjNwN4klfxmInrlm8Q0fLizNtp/1p9cxs68ESz5gd/7neSeXll/1dyG274G9F+V0M/XWHE3c4f82kUz58NTc5DfJNJn3M0+Q5FCSkWKnp07WpXFKzXtWzlRIVKl5x2ihiBCsEcPUhkVow65StdFDagbu9ATs99xA/rda4rlutbbq5F0PauH5TPmGCUhqGj49irttx7OWEmVqRRXKjbhpqX8HAjz35XQG1X/Cyx3mRRGpG9yOcRfoPaj1kel+HPcbfi/OTZHZiGRWFNU+LF2HEEj6LqaUXEcS3Q1+P0iaF9wdmMRkLGai3UGbv57+vbtY9Zo9ErbrE/D6LwKPFrrrw02MbVOoPTnpnIk6tjrce8X0OYsH/EcE27azdjbZ3sAH5c+o7UmOPuNVj36rI3zLqfyVmJwomBfR5owonWU5kbz2mZd38g4nadIeSfP91o80f+a6z53cXJ0/HTGWgVvlQ+GMkz9yD/cODZM6R39aJVaj7mO8GeocNzxlOWkW7lL0zib0yTrjtc6fdjl2llLtgM+7pxKyA/wcYsZ69se6f35Hcfn8a5f2z8JV3I7N1bmucyeItcCeImY5HP3SNNS+ULLQ9heDSN588TuyyPNEWwG1eyzwBryMm0kJiBH6wPqopmfipIq4Ot4EameKZsvzOMISqdt6qaVny2T1RThSouLVBD8NmDlJzcSZOWfmlLqtbp/+hLfcyAP/OeJHBu98iQr/oo7TWnWbfITbnDZXwfJpku4+b9GHMfeM1VMP/xtxbN43BUVKjF5yJprKCae9/ap3pV7/M8Dfq8lxwQXLm5Y6gAqWQ+ttVobnmN0OsIQc2OzaHIVjC0iSGEWDR8V9fQ7ghmWLmYrLqMDqmXFSF0mOjhbZ7xrjzsmVHUkAO8ijtAWkd6HLmRUAFv45mDro/r7N+fnt+wSdCmf+j3Ryui5g1w7y0DpDY0FMsvtNKu8aHFq+9xfP6OcmEaqFiPHEc9tI4bAFeSEvQOb4EXJwec4rlcGuxPQ04P+gnMoifsYAlwGQ2VkkhW2gfahFgG86uA7Uo1oi1SUyml1AJTsVo4S6hLOGXtgxbXD2ck57/U+p2YirJYU/FAn/YKLrTNCWGyvzYVniVCZBv+Sw57vJJW8l5uYdhc12/bv3EdsUDfr80MN+9UIR9y3U3o7pJkxFmqAKFRUVy9GDs094Hk7pt5HomRUYA9KzGntHB1vvbRsYZHv/IGPFmGqUx+oBKEReLchlIDPAwTlmD6PO2mnBjoQAzXdfD2nrHRkrfCCl2nPCjj7oUypkabDPTNvNv7zm8i89uMU/hO/YwfMtC56rc342sRP6s49hbCF1r0STLRSzMjPhLAk2mE9xzGdZdM3rdX7CfHIbK/UalIh96fMpJjcwXnty+zQn/vmVJNPTUVjc/zIx3m1myy1vyml2wHW5rM6ggUZXOnMfi4h+MvKoLZWfPPM5DEY3MJmdyYl/9UuGdMqlMvBihQ8E0RWdQ5bEcrSzijZdY9fBmd2zNnjEXy6n7EIQMfH78OFpM485/pq7Hj+Mb878tT9/N4Pv+0tm4qiNHn/i96fWRMLFAqcslLmRQytHtWlQjUN3mTsFo5cQPdjvH6E17Z3ekvmfU5nrmMgBqw0m0is1IWC/qDfCC7Swa/clTz1hwWuLHoIRkMMQ4gNmtSVvBsQlA6TZy5smMkV9AM3MpIpZBbE6IiNiljQ3VIZ3ewk+hXw+LTVdTq02e6Iz3vFjajODEUPFVzjT96i4xa3eO+l+GJKT87IZ49MZ9sXy8NTuq9/6B4gL4lwDnLOz3nIt467uZ6z0wpjsA0a0vKllWmRF7b3ucPMeTmfwaUekRNtjioZ1xsliAotVePj6P3jZNbvtOyS1OtOFhP73/xWZdOkxmSqkuxen8bWondK+uI6hMbNoaDkgyq2TcFY6yqEL1aXNumdSz5223Kq1Cr3S9Ye2iGa9E0yGHPQQc5XIgVjITRYqO80RUehgpOx+35tJEBk144NR36LdP3zS8IGVzG8hqSUH+Zz1+KuIPp2p8ARqtoaKHUujcTYNXYMv3kIhuRuzJciybzQRGnmUDRn4cXT6MWzjdWwPryBxo8T+fgBOfcsVWDUuxkn6Zzh5H8KINNHvMlsSNvKm0glw/6zYczd9tf7BtS/YsvvXf/l4cWKSl808q94IPkTxQMarHe4jKixXF6zt8bVb0VtMeNI1EaGXK21HbPmNXlsiiBJc8Jg8ftf7/7Y0jWOsWJS691KNnDR8N7Hf0r2SirnLEEnzWT3NBFf+j9a/DwpVnXdZdoD7nVPu63noNhbHms7P4fGidQMs6OKokIPcy0K1+oXyA3ZA1787slfmUaCamVkQM0S/WhN+sn/ndQe9v+gImoKFDM8hOevKFoGbULvQwAhhlYhNWBzfRwjriEvXEzKPl72YJBYo46gZ6RqSaCsuy8BKODeORfs57s+vwgXvQ5L9sRH+BqRPrNnz1qVlzQT5teE/4NP4+1qYqe/645grz/4DRBrND8WYeqto5JNk8qVi9m6HDdPscuvkErA5KrdFbWkcyiyJI68/pZ125ixfqW0YwW7b56TrAbb+PzKhmgyTZJVriGyHoetyurkHF4DZIbrT2jE75ODu88IFG+viPl84lJFDWlN3CJ8/UNnpwUWwmmewHap3qNU/jis0rnn52Qd3+3/LRbQFcwbzle1tmH4dk0YzMdQw3AzB1/Dly2hUz8KN/imBMipRTspig2Q6LGm2Ruq6Xhq2TOp6lLyhuh3JnA9x9eWG/LXhys3iXWfSxQFj4D5m8L8mB/Z9ww+G+s3v3sAV7yw13ZvE4mSrvT28087483v9oqj6YnP2bvW6SKXVcy6zSRybrQ2bzJLRiXF49ZkHn4qZt/7NazOCLkM5+bgP3YGo9XSPROGBk4NoGrYa3Ig4oUfn0yFkqlstyaZyYNvdrJzPWjg5lMC7d4LLZivx866wV6LKDhhP62HE9XbQox2Kx9CiclazalA+Vt1Zu+OXT+47pO8faWSXPXibo0RyK4EqSmqS3IPUj8YP/pwsmYYJSBEIV+JkiILsJo3WQ7oW8HkjOwYW29f+dqnrK2d/SODvxRjJ01mtHlbngAbGFQIf0Xrxx+UNexs3/V/lvqLHcR9aPzfPNUY1TnnDPv7rrU/wrrDnRc7kPZmxLKdPo6u41FN72ZwYS34bwnvQD5jkgUjBW3yOS+JvqLTp4Npc0QZkDu453jNzw32VUwrrLzPhqR1M2R2h6mEOCZB5Az16RNSzDd2ygPDPZoWle9Rij/xArz3ZWQu0jkinO3knPWLiOVVemW9xH2zvbzsH0WRCcYKIyMUNuOiyV6+3xY06lf8GQT6Yiy0LqeWcbmU3nh3mfBGJ7yRmF2HPKygwTYN/bX740SyRVzNjzwRmaIhaXkDJmR1OeM0tvhCGXhKk8T4Tv7QJlWoSQ4mD6H6wj5q6L408Ytfenz3n6cTR3UQEstoJKHDUsTex9Z5TOPmt1xJSic351xjZX5vISPOpNsvOzBvGspBrKB1byn43QjxfVKz+iKn9+xabHLuvGILM44mWnCB7dTpIKunPvbld4FaK9JpT2ZM/pOeznhNSWIdW62AJagJfWgmpeXM2mj18cqA0gyxsYETmfrhHPm0hBTUXeS/zxHh+MswOLevbmW8QHKLbRO0DZQoTQ1nGYANGgadtvqv9nR8cvfG36lo/pJ1nTS4okQIu2kGf7QUdQHUx2ZzJeTM8CWMZPz77NBLGcKRgsIQt5hZNPNOU94v55U1qNxERMSRg/BT0pfHywkdKy6p7f/acx4tP7mXVxo1kdKf2H/7/rqYSZc7/f7o773jJ6vL+v5/v95ypt+7d3hsdpINUQRF7EAySqLE3NBYwtmgiig3EHpMoGmMSew1YiYCooNI7LLDL9r57+7Rzvt/n98eZmTszd27bXQR/h9cBdmfm1O/Tn+fzsfHLIvEfiUXm+HrOSto7eDo+y9P8f37qJNETkPyqvmgvXg5yzh604MZ1dIpod6WkgY/
H2Y9bXrWE2Pk1HnO7IjFIjJgYjEMkBo1AI02oACPFRIpW1GjkDZGIRKAVTb4XG+9jvI9UfaSqsXrvxDsn3jkldnh1ojhUnGJixcZecIBHjVc1DnAq3qHJd5P3KQ7UgTqFWNEY1VhUnILzCV2PI6HJcQkMknpHFXCsqo+1fc6ppXQ03pWXNspbZYyOb8Y+qaqTWK5OFTtuv+a8HF9du7E94NufySJPVVuWiVKDIvNBnIg3GrMIfC6ZJ7ZjzkWP+SPOHo53D3DunzbgtBevGT3tF1cxfOMZZznRT3iJ5hoVLwleowHdisq/xj791XSuuKNzzii/f/0STHirauZs+rd/FPhg/Rzpi4owkLe92eLfeuzHFd+tKr5W6xsbc/CImvZMODXlJI1/arQD8gQKchv9KYo3fpYad5JcUP5DR79l1nCRQq8lNraJ2whEtq/MFhZsiD5qkG97NQZiY6ugXlZQb1SdoYaFkygLQT2oeCXGiRNrQotYJ3jvVX2gXny1EoDx4iQST8oHWDUJeqaiXiA2TlKuRqljVfEaJ3hJErix2Fqq/NKKV1HUKuIRUUn6DYw3dfhBYzw+AcE0qDHGiFXcchV9IzBr4mdopl2SqkfJOuMXZpz635dxX+0KIg8BFx6yogra9+QI8j7Q4dX6jyPwGaxkUBvTnbmWQXciEmynAkiwmazew4hbQ0kPwftuUYRTP32zDt5w+vFios/g/WrEejVI4nDL71G5LByt3OhzoV/+ioAfr56DTeURQqT8TYaGxoT4lEtv4nENTC43eqEoV6LMSxBPG/LSjdBSMlktVZu6Xqq4WpM/sAS1rcFllxlq9/FNBb4G+SHWWjhz9qV7vjIIxc0dWamYdIOTUfXvFHYtTuuLv1+8fffS9O3WGWKJiFNVV9AnIPHGGUIX4FGKmQjfYciMGAIfJnjPcUQYQiaGwaww1GOIY6FrMCYTKcZHRNZjciHFjoBNq6HYIeRHLOnNnt4ghXF5ZASkOMBgl6PSk2LbCovpL9M1qpBxyNw0OiBEcYFUNoUJsmS3RGT7y2SLadQpxhrKOUUKDi8wMlvIxPlUQQofQ31XcxZjes9cG3hoxyOuT0+Ia+iVXqTfK1f12GD7j16cTxwNsQdM6PalpDRVa197hAuDGnm9WP9hnHSpihLKVrqDW9hZeg0iJVQzhDIEGIk1g1rhpWt+q2u+mjraq/yrqj8lqWYY6yz9cWC/Fjj7hayNNs09Ywu/ePYH6Ou9hj39h7a9sCPf93t6h0pBYVbnq53q5d65eeBVDNNoGZgkZJi460OlBYRNx6B2JBF6w0zRx1sLRn6sS0VEZINYnnvXZaesycdFKUu6mmWfqAepvZ0yQDr2QEW9hBiEKul3wsPkPKPGiK/ZVIQeQc8FfhDFVALblFfKVoT5OxQbKeUM9PcJ5XRt8qcKHwt0jRrmbPa4UBnoM8SBkI6FWLSK1Jkk8Lx4BrpNnc8qjKtsjWHyPs77zQiubF7hvf+iet+VAOpMySbYXlPqGLX5TF2nmo41Xr7gRuP3bg5GKvdetHTG6yyY6YkPYBlq/E352erIoD4vXoSIZYwqmkrfSVw5jEBGcJqXhJok4rztl+vdV5y9Ii3u84o5tTqlYI3oGtR+xGnh+2nTERVGM/zi2c8EmFCIT3r3DWwxHZLpsReK+k+oMlvxPul7mnn/1ZhbPWF9V2nbNzyV7pR9edwNRkMXBGqPOfmqm9fcaVJjfcKT/Lr1M6NK4KGn7HVbvtYHD6EDZ8CJMmQN+chpMTQiePpKRf3UDbv5j6OzyPy+Omth7bilFDy+RJryXxkXq3WWlJaJjKVkAxnMw8AhVW6NhuszDQjZTXXg6jfiwOOCRB1882+26DdfkVtlkXepSDcifoZyIO0s85ThY7s3phiH3umc+zwZW7n3JUv3xV484Vnr6Wi2qhADcjXWnE/sj1EwqHgpsIAg8qimJaq3ZHnUp/T+j53RGaTCDzjkDECtSKzINQ7/0SUnPHTPzmgu2966hB17LgLunPCCDn//n+gb3S2xGTjfBeEnUdMHzhvj2dd2dBWZ6K1qm+x2g8RKy4I5IILcUKskHaMn9oTR9yIxE3LaSpt6cWPFJ+WcHtJfZOWA5ebFyUxs1PDd0ClZF1OxKZwYhsOUfOzUXj10b5Gn79yOWuH3cxc28QtLg0cResfCwhBbs73gYDgMCbxXVMSQAFd1Vyq6J5Otk9O1qxHX0qihE5as8xirfOvCXErUvMGhR1bpIfYFeHJfPVxtGD8VETfqHZ/71QW962U/+nWfDEGe0MKLdOPdCJgdWOuxjKrTbpx2jb2UJE/CEe/+QyAm90Yv8tLkXZltqvrFrMqXix1R/45dK9j1gU5iV5lUiI957x3skD2S6sifJ+o/o16XJBViHWvJ2uebkgQtQCYumFQR1x8DNgicVcdnFtkX4zCtLVZ/9JahTB4YGRtdlwSooY6/nDAXpZynGJiW4ovDElEKC/xx/vy255hfGmVvKpOEBaIUgoDtuRzLhpJG+A25DvJxzGgQaso5YiO1kEDUKH2lsh65a5i1q/ooAqHzzCkPsyPToUaRjPM6nArJRU5DjSlbIxUTNHgXzQpi1l7llJtFsntFd61KPzcifiX7Nv23j6u90WSPZUE8/G/sR358ynf37tfhD3T5aTJskyndc+/XIZIB8oAQRL1Yl07GEqvejwIrL75F1MpFXoJ3K5JVkT94Y149MKBX2o64//4PHcU9bz6Lik9PerGL3vNbbNRt5vuelyr2C17M0iq/SKPtlJkIcb2ri3pHrUwyOC9qdLsaeS/CfwgS1UAEpIkUrrn0MTbkX1sfMxnjU7z4Q4ns8oA4YUtUIeWd9pVHtCsqacZVQL0uHS7QFVWqox9juxODk4COuDLhWbIuIu/KpNWpVdW0cyp4uqMSuSgmNoa+UoUL1j3CgsIoS0cHuPTeP5JzZU05T0cUE3rHuZvWAXD07j10lcpV0AUlMsl1zyo5DhoYpqccay52atTRMliHQVi00fPfr7F++6HFI9T6y0TMPKnRuOhE3ksLmML+CEFyHFXvSUDavEH9WlF7pTF25I9/s/opJci6rzF2QIJ6F+tpqO/DRctQSThxAoW03aHJ1Kxod654jqXyccH1GjHfVvV/l05l/2/hqcbffvkhSZmKz7O7/yj2DBzR9nxPu/Qmjk3No5Ledo6Kv0phCS1IIUxrtnrcyHhTfVEmPI4CMmS8fCjDyE+M535gj+pYEaj9fOu+1JQbL03UKPOyXk846u231HvBnUlGuPpTOTrios4uj3L29oeptSo2cxsJkREe6plDX3GUE3bs4qWPrWlJsAmFwBIbIec8z928nv50GlHl58uWc+q27fSUS+zK5kADAmf43cKFLB0eZulQSZcNxmzryJCPIp69aSMlG7Aj1514FGKJTCAKdEejlAKlJFn+ds2jhN6r0WbuB0WwGvLinxZ6LP4DTuJjdFpzPjO3YhM3BUlznVklUse/FSp77r3n3O79PvefFyFkEtPh23TwejuMkiYWEN3DGZ+4UQ977+9XOZv5mKh0BbgrAxe+w2ZYd89HXsWdFxeJFz4OzGaAd45XFmYYUA591/10Lz2UdW7wTBU+rVJejDrvVafVJtQY7GoL5M10IWu8mMgJX/A+/Y1bNz1bnTdbgU00gIV49qcLrDbQ3q7v2ITW6NODgzusq37LqGFXtpuXr1nPkpFRsq7MXX0LKNugIeuedF51xBWNjZEdOUPKx9g2Fuuxzh56ysr569bzovXreayzj5ev2YBieMGG9VSsYF2a/lQnnfEofaUSs0eF1UN76YhHWd/reWBWF3fPnk1khD3ZkDnFCunYE3hP6B0qKnsyIfnI89yNW7l9fl81PGioAJB0lszdMSCgr4zUv9hpQz/oAQQkaAROaD/SUVfQRlVuNOXUf130tVENvf+LEuRJR0JMNePQmf05vR1fHvuKlBHbz1+P/JrhXVEmMKlLNch3Kuat5eHRy8+9YrB/zUe7yaf+CxP1kt/UllSBLrs2YRdUIRs+wPCOx54eavQvxssRJD0EjTXeaffKt4eo0ZZ0y9gYnRfFieAx3/POfvaeT5xQzg0OopEMqdiHnFQRVFTbwNiMwdlM7EzrlMnTqm04Vgcqs5LozVdLPBAbIRMZxFvypQzGS1OzoYowGlhxQMo5iWyKkVT7eufmfBYvStkKoVc2dYV4QkTBiWVOsUTFWApBWKuyk/YVysagKLEx7Mh2sC3XybxigcUjRQ7fW+SgwUGdVzMVb4sAAEThSURBVBzW3lJZA3UMhSGxiVk4UiQbJ7E+DVnxV31jr1oNDvOqb/Wq6ZnX5vfBnW7lt6vRXguiolvBfcykc7ved+0qKtb8xVnktvdvQoAUag4DcXiJx0oIwTAaC/e980grtvtlRl2P8/qK+644/VsPf+mU6AuZVZLyIEQE6ur4IXUrnLkdsreTNUNEvshrP3ELngWniMqXUI5MZEyojyvNQD2PA2AbJ8R1ZCutMeglGIryU+eDf0x32X4jTvT+FAO/W15xXu4C4oTp1yfxVJUFsHGv8QE28AI25stpHcdr0zmsqqyWkjls0b//CTAJQXiDZQm8knMVnGksoSdt0qYIubjCotERPXxvkZ5ys/I8b+3DnLf24SbXxXrF+rEikSLMLpborRSZP1ph7kiRqLKBSELumT2L0Bs6K46yDdmSz/N4ZzePd2U4edfDLBkeZf3Lr2B7Ls9hu0r0lMp4E9NViVk5WKQjLmrKJ1gyCjow23Yq/lKPrm5A25qUQUQaQA9lAiCExn1cPnOc2UqOYxCHN18eoHjzz86DJYN7eM7jm5/SgjxtMCUTgjedqLwGH80nVelJShiBJS6vIvume6XSI8eK1dm4yj+EXcHtJExSmou2akEXT/JKlDCaz87oMI794FpuG9BjveqXvPfHjTNd+gThPkm9s8uouvu9qXzAp9j80AcWEqDEm0OkMyLE3BOoDjUUU9u68o1/9tIan00LuU9VfW9EdGahMCgwRk3+3YOX0zdcZvWeQTZ2Wiq2xX45kHVlUpFnUSGmtzzC/EJlglcP3195ELg0x+wc4aVrdgLCT1es4KcrVlAIA16ybg2/WziXWEKCcDnfX3U4EJFynrnFErPKJQRPb7nMnGKJczbsobtc5qKrXs/Td2xnbU+uHrcr8Kf5vUQmU6Ush7N/uM3EyiscXHTgnekZhzvGKn+wJa4+96cDTvCUrOWeuX37feRgPwX1gHgorgzCUlH/LCp+Jalgj6ayv6US5cnmdzKHvR3luAcJ/L//85XloVfKycxLv5N8+QT2ykH0hHcxUHnWBHGsB3mIk66KGd06d7UJKp9G7THUwOjxT+yrq2lvjDhjt4B+4KFtO+8/YngOabubyPcSl9JsvH4xc0/Z/Jh3biPILJWmemOzkqp3ejd7Bu2cvIlJulREOHn5UG/2bigoypLCNrKlLu6VmL3pFKMpK7G1zfY+UOLDspTUaSZyRFWEkR+uOKTh2LblXIaBdIoblsxp+vsfHrSA4NHHuPCxdZRlbCmuGIrZm86ScRFeIO08C0eH6SuVuWXBPCrVa/rj/AUArK3+7pChbVgt113qN31hs25b2nVijFyiItmEXfkAZrdmLi+Din7GSbjtk185nL6iZ13vwgNy8CcKIaS1yKkNgj/O6VCHiulE6EAJKOsiwuwPscVDcT1FMcPFcmVw5O51t5zkXvmtWYIZ0HLllVSwDLhj2nINJrDv23HFNMd96H6KO7uWhDb+tIqe2ewIybiVP5NMcdv2jIakWVIhMiLihgU+XE7P+RlfPYOLToaPut2oiZSE91lc2ezG2ocQPabZckjjVC3a1vbVHubYyF2VDWaCxIyoFXOYc5VFCo9mNZKU83pwf8x9sy2FlBVnTIvTVi3rGMGryB/nz9ZzNu/kka5uzt60gxuXzKt+rzVmro5KajzuOr570Piyy8EDI4yGlr2ZNPnIV+vLARBx5fHHtb2f43Zv487O+XRGEaMB4sXqphVdcwT5oPGsdImBTijIniDAw8kTo05U+UGF8q+uv/Bulg4fx4r+NDcdoOObP6M2mlATiiBChJgKTtIUdTWFwUsYkVlSGJjHhusujLb//MUu2HUYbvM8XDBCUffQzzFTnNZzzD/di6vYxSLxZ7xxL/BGE7j5pDG32s/ciKU0Pv6ZdG8TO/lqtir5ighIwSNXwuB/PfbPh3orXj5y2zDejlDNsgFw16dOqjiRO1TE1a9JG7F0pemVtR+jqw5NyoQTsVXWD9SJLoytPf7kt/wMo0JB8vxqeZ692TTeWAKVOqSuqNeUc2RdTMbFhN5pxcAds3twhraZ64my/FNtXeWYlYOj9JVGyboSBw8MYF0RtDThb/JxhYyLKForXgzP+kUpVGMuRjhXk6GXusb+MwtxQpUnsiYyxc91BrZ4MP1seP872JU7cOJnpimE+wkeLJOeKkkEbUd1BNUQ1UDU50XUQJzG7e5Gh+bhimmUAONSU16G4rnw8ZuIK5m56s1VoBeo+EZuBNEDMeSvOgG+XH3ZeBX5CpL9zAUf/WDZiIpXg/Md4t1CUZ+vOyuLnlXGqN7BWJysjVjmCW6gH1erbhaUMQUwFTqVh6woZ47MD21sQh1MdYoTIyOBFS/orFJJUz4mF5dZPjJANhLtqlS0pzKqi4YjFhSKhFQQHKbB2l6zagXXrFpR//MPDp7PDw6eTzFVoZiq8KL1m3jR+k0TXltkDMVAmFOImF0ss64rrI4iTryG1udnAYg3hpf9JNJUpKeINxeDpsAbmWTtTlT/rTeU6EzltpkDT5WCRObTawbXPfCTHSWEAi+89B95cE7qzyrI+5yBn4kwG1mN0QXV27d1BtParxSfkJJj8JrGTHG6Yz9yPWuuXt0RiH5A0JeMce74ptqvl/1rvGi24I1ZYgHUiOj1qvYqMXHxE+kfMBYHCKrhWO1RYMv1aURknTV2e0IWUnXN67hWvmodx4O9j00vSXXRS1ss7daMu/F6dBDlusqAQdVUccc8hvPXP0BfqagdFadzC2UGMrYKlBcymDZUbMDedIqKVTZ3TI4tlXRoJc9/qkX3k9WLUfGEzrB8AAJv8WIoBBNHglvzeSomwIPulWgW6i4BnT8tOL8W5ojp1YUnE+Kx3Iuqiqr/mSuXv/uMWyvKa5ewRl7Bz1YdfEDNvvnzCLFipQehc4IHaVBzCo5FVXhSQbDJ0kJVzLAiBRWJMVQIZARjMhOe65D330h50KS8r7wN4bVJ1l/ax8Q0cyhN6pNM40VWsaSrQuzvMsp7O+YNbL3/8pPImI2EdodaYg2kqNbsVmMH1UgFW1vkcXaXwKMtlWAd61LS9uB3OkElWcehhUhD+URVdRneLJl7xzDP8LvJxk4zzuncYoF7Zi3n8D2jLBwtEUuKszbv5kVrtyIKofcYVURTZCPLnGI06ZMpBpahtDCUFgbS1FtuJ5eupKFlTtGzK59lS0dX26+GUQFXbY19wQ93GYx/lRjOFfAzQmSZjMZF9+WnatTrZu/8ZztGZeibnz37CfPfzfSFcULBlalyP0kTvkeZKMZJA8sB2yQzHsCUMOn7CMOHCWSPps0mJdhDJWzfR33Ee2/EqaRsKnMxyD94fNYnkwuJYhCZtoyqAKaFTG0C4R3re641V8rDir9kYJm7+96PLEsetssSpv9AaHaTN/fQae8mnbuRwG7UwAwplCjvXFgS5X5p6CYxWocPHOdNNFaqGoHpfUIZh6qfwEpUq8nKHKyctODaO9li86weLHPG1h2sHhpgc2ea6z71ZtJ+lNjGmIasYiG0/PUj23ja7n7mFUp0ViJO3bqBxcN7WD60i9O3NrNgDqQyjAYphlMp9qbNdHQ/3zl4GXvzI4wGKdKxoa9crn+8eLjI8sERVg3upqNUwOB5088H1aXyp4nwDtRnVF0jBPeEJ0xaJqsqsqFe35gL8Uzee+3VJ30CmiCuVz2zCORfw1L21h+9pk+eSJAnM4XtmWpka5ozdYr3g0w4rSMBSJZW0BxQrBlk5bzTCPK/w/uF2Nmfx6YeI2rTTHTwW66nMkyQk9SbROQyoIdx3FQ6DZ06kxC5qbNaQYwiGxH79hMHnnXT+jefRbD3dYkyi1P40kEoIYrFa5au3LUsOvIgjM8AOWy6pI7oPkEr4zyGcS+nHc2IthaZJn2doqTSzj4jW+kK7w47uWtuntB6+kYDluS7WPax71GwebxYblg8j705w+bOPH+1dgufPu4QVgwNcN3S+QjKqv5EKKx61nXnecljj7NkZA+nbN+MJ4MaJR/FBM5y7bLJ525/sHo1z930KCmv5OIKfUXHkuHhsXKLH9tHcl046WK9uHlGog9ar8uaIFYOAJ/HTKOtKgrRTcbK1emR2KXi+Ak9qdlfZ3L67rYnmVht7mZOjN1hoEdT6w1uFCfv5rB2fZFw8EyCzG/Qwsmgpp6A6JANwDAnveVWHvnXn5HuCF6s6j6I0q1Siy9r4WKjZfKMn7Yd+zuVZi/P6ASQ59KUJhEDBQOfHMr1/Pr2WQ+Smf0dJPuWpF5OB95ncVKkRDeD8RmMFs9i19pvUNQccAf3fGU5JasPOWP21BNyDYBuUiWnMmrqJOm+IdZP3N1qLqDa9pi85mYrWIvBQYk0PrrE6FwAY5Q/vGAW930szea/+w0MDNOfCdnY0c2qocH6E/v6Eas5b/3j7MrmuPCxtaQjx64cZJwyHGbJ1RZu1RvqikrMH4aFo0XumjN/+lLhOpldHmZ9fjblhpp2V1QgH5fpz6SIjJHn/3RzEHh7MWLO9kZ8DVdWjEH2U45naElFwcRGB9X7z5uOzt23vsJzxJ5+fTIEeX+Edwoy0NYfGIx5GejB436aKLVYkDKYUaJ4Fep6MXE3Yelg0mYnI5pj1YdvZ9fBAUe//4LTxchHgTnUWCBmWgVux009yW9qBZqER9l4L+YbauW/c1FR7/3Y4ZT3/C3DxZdV3a9dxLKrCRZmeOhVDA+9qvqnE4DPkqZjU0C4niYYZh0DZ26aqWrTACJtP5ooflDQpZj40Ke9/rd4jwzck2Lzf2ToPQpWlLeS7S/S+/goHZX2Yxzfr9aC85ESS0jJhuQiR9p5+lM5dmWzhL6CopQlxYsf3TatxfSrJQcjUkERjul/nB+tOqj+2RnbNnLP7Fl4MTzv+4OqPjjDqbwZJZD9szgzL5m1ksQIiup3Ix//+hdnxcTeMZxKPaGOgZkob/7nq7AtAX8WeNMGl9SrmH7FjDDgzySOlwCedPBotRTjgA7edpLSvb1yZhCbL4pyUBIGJnFgc4a30TqZ6kNv6Kk17cjFq3ip1X28hUvKIiLgjVwTGf+RXGdp9KGPHD/udks8DuqwfnSShxKQKoWDSnRnImaeBMlOtbH9coyZoYVKS0z9HgwJjmg7kzFWT1b14jtRe1I4WEzuRzwpsz2hisCwftn17Dr9PhaVS/z2nQMcec9g2yvfmysjqswtVLjslg186+CVjAQZNuU7ub9vFkPpFANhL6mGBp4LH1nHS9esnfHS+fHKJWQqFU77WYSGzDee94rKPKFhnrxJuGTCfbyA1Twa30iy2X4Je98YM2t1wdwlpdJVak0pr45lwwUem9XzhIpSsA+iN2OlNtF3jAjIM9X7BZIkZVqaHaSEyTwKxUNZEn4erxn6/cEMlv8GLzlR38G5j/5Kv/b1nmeodf+m3h6mqK+5yNIyDtxes7bUcCZJEeh40Mxaz4VR8b/1kX/3ojO3bb/xxc9t+lKKx/HBVmy8HK8lLBvxTNSalyJKOQfcZEReq0imlgmvsc9JA0peKyPCPm0+NIo/dWR1kAMKKjGnnrycX78PFn/oC9CVJhrewS8Wr2HpZc8gyCcu7v+uWDkW0x6yjJc/fDfZaCfLBof4/qE99ScYGZGiDbi3r0f7ioo38bgy2DM3b6KnXCIKkuz3tcsOT86xMjnHUbsHOGr3APfN7gEdxBYiSqkQazSFsZd49FkJ1XOCVbp/
TR9j8JjKjHCARJBBp/7jq0+e9+i/LBV6XInRIHzCbaKZqqL9xIQRNY8kBEKMrNUg2KQSDlQ5HJKIMrA76Y23EPu5VSe8RKl0Bs71iSfglGv+VzdcnT3Sa/wZfHyYN5Wkny8xmKJmfJ118gSXtNS8ZZwSUGm5Z1ED/oGAzHvmnlJee8OLzhdDsZUxN4FNCB/HynaUDGV3yARP5U3c87HjiIWHEPbUrb8IvooDVgPaGi/E+9Y7rnhV4YiAzJJEKyG/+8MAAOXyBXSMrCajeeb35ChvLFOWiYJDYSRMs6ujl9h4nr59L2kXA0ZLNkUhSMuubCgjaXjtfRvqz7Mc2rFHOYHY5KKYVz+4iXxUAUbYnAt44dUbKYh9toq8Ro03XtwB6dryInhJZstmBueFoPp9J/HPHrhxY5KttxnumzPvzyLI06FBnY5w60wTZyqdIIeS9deSyfyOIHgEoYxICWv2qpoiXsfqxXsrT0sYElHO+s63tf+W3sUmsFeoyLEyUWGyoaov09LEk1jklv9VwXiCHWjwj3d+/Pg/3XTBOWKAoKU+4dmLcyPEdjtpcwslTpnySixs856NqmpaXQBtqCaLzrCk3/4ZKehcK3rEynfeiPoskSY1/9DeikgRcd1AieJ3HmTz0dczL/31cYf5n8OO5reLl1VbPizFwLKwMEzKxzXeWSrWaMk0lw5/sjIpz1VS/RjKXLv0MJYOD/Lcjet48br19JZK7M5m+eyxKwm9Iszj4+8OMQvmLMeYf/TC7Po0qu4zcvGEi1jaQwElNLN1AAgVDI+qcV8IJCzd+Kplf9Yo1exHXDyd8tMUW1kD+wCaPY3h+Gwk6iCUPZq269T6kPlyLR0kmE2byu+gHJ6GJ5TnP3Kl7vnj4sVGM5+2GpwbqNEkTjX13su6b5UMcyOi1dCxMT4yLTFza66uKjJtuJ1EVbzokDPuo65gfiaygZBhQtmrgXms6S5jNuC1QlyajdfpwbqIY9AjD2jNadIa5aZH1ZP801jfnB5t8UQSr5CLjX96qeKlsf9K8WgwgObuoeiGMV5IxSPTFol1nbPGlA6+2nfm6IyiaqJsJYcOJMBzpdDz64WryEWOQB1X3fYtOioxmdizNZ9iez4jQ6lQFMtNZ1TSXt0lFk4OVL1REalSP7bDmJ4Kg6sx89824eV9044qXlV9vefelGOiL84iff/wi9by596Cmb7w/f7uGPGeCvNR3kLkFXGdxLafIH03Gd9P3t4Amq07ivnu7zA6ZLno1i/r3V89ZqHN6GeNyvnS3pmaQCvvv9/lBTU4ETVlA5+KAn+1Db0Dw0L7DQ3terb7l7T8qmaBigz7N07rPMWg7FJx7i6FSFDbROgy5ePXafxtQzBYw+30wUl9uUz3VmRgDA83TSk1jNUA4w2lytPJ2PsRs5Ge9DUMlP+q6YDnPfY4DvjR6iSTfUT/DrblsgyGFleN8bfkc9w9J+DQ/j0cNLSba3v7eBjoKY8SSxpvRHZlcjzv3Es1G5cYTRkq1kgttHjOf++Cns5nxxL9nUGNUdEkxyJyoN7zdPLU1SYSFcGA+z/j3P+Mmlh5ErY/Y691PYOF2IymRDFyL3HlCCrlYxAXom4uZXcozs+qakJhh38BpLeDGk77yk947JuHzEqR+ZjA+Ugkvs6JWzfE9dpr8ockWFbMAYqfECfqvYn/W1zwecGW7//M0+GcJezwK9kQHcFIfGrLr57XsE9ve+TyZ+KM3ouJBxvIRKtxZKMH4Vv2lhc8BYbYmGuIGjUHS6grOpYN1cV+m39R1bvxjMoCnEDBHcNe99wE3XSK7YHeefSVygReVKtxfiFIyV3zUlhVgga8qhN3DNFVcRhVKiakq1JiJAyomMRLsiqovFWZlZ3viS7x6nqVOGG5FWQmjuH+oGR6GctpKyqqbHPOXRWI9P/4r3r4vZzwlBPk/cv9CZhGPKL6SNyrcBqhPgANBVEJpITBE7KXQnw8uyqvYGv576lIkv1c/aa5DD7aly0F6fdC+DKpgk5LK2nnBFdfNTD7XWKzXkR99leFOHuZhPHw4x/+afLBr4WyFom0cODUvpQfU4nWV+tO08AvkeklLmSiZIKZDe6ko99wb8I9VN1Ghl/N0PCb8ZTwwX2YYDOB2cVQZQMvfWhL4to5R1elyKqBIboqFZaMDHDajiThUwo8QlxHGomNULIp2ZvOUgoMJ+1I6sqhU1YMDTG/UNS+UllnlSKevmMnnVEJq46UU8795qdDjfUtqJ6e6CB54oumOg6XvEbZREIxpl+Nvbn52vPm8WRt5gAIsUz8gZBOpRvKdAajxyH6VvGEooRSiwG9psS52UK8AGP6cdoJUkHinFCehyuStt6/TSwXYwgaplJkonohNU4jabZOtXFkMwnSZYOmbkprC+bu0Gfel00Xtm66/Nb9fPwVoDxhjJkqxnuthvfTwOo4ccPumNOt1Za2pC4vYxNeTRpWwCSAcCYh2EbEhWI4pdAfhO2iLsGCzsL5Xpzv4cKHz0OAF61fT6BKLo74ytMO50erV2BUWVhIMt9Fm2FBcZR8FGmtnh8bw55MRv40Z+nYLLPAaBgylArZms9SMYnol1Tp3gvLQlHJ+Oeq6BsFH9TmKrRGXnUgZbcxJm4R5IYiqVGCW5zXL598QzpO+dKTKsjClDPHwnjUh2m4ICjlUqmBdrMTK5fh9Ihm1HoNiMmhWGK3QKJ4pXiMqKZENaPL3/3z0Gbt3yPBBxDJHyCPYUaZeFHEiDwqou8on1q5b83lG4mwVPh4YqkzjxGmUgTWTlP7DQMhMPFM6r3veCRWNbcpCReZaNsekOm5kZPcW02pIR5Fn+ZSMg5EqjN4gN64wlx7N32pX9KX+hmzD0mTXVzBq9IRRQymspSsoRQEMhymWdcxn67KCLGkGUhlePq2QTqjKBlIIJk7HglTsjuTZ2X/MIEr80BfD72VEiuHB9mVT/HjVaspptO84x27dNGPh1erif5ZiOaOVQ5kKjD1eh5whlWYSRaNIFgRYaeoXJ43u7dc/dlRZkWDT0mL3LDo0oik9+muEwo0UUmlVez5OP9MtN1pqyZD1Saz4NWHtujVP7c5Sb8qDtw/RlY6nngvqiF28jpGWuDMThPL+4577JTfPnxeB7lUiuEW7GwxhnQ4/eK/mEHEbp8gC/l7TnzVSai6+4ChA5nBaYAvqY3q1DLyCixD/EHd5/wWgC65jZ701WRkT0Io37D9Z8cabv92zMauLiomkJK14oyIF2EwlZEHe3qT9gxNqH5uWDqL2FKFxatm9I1hSz5H4D2LRgpc9OgjrOvqqe/JdzL85iX5dIC/xMJxogkp11h3W1uprCfxa33qvs2uM1DutXN5I4gEWOx3CPp/M+uOQ3jGbZsZCdJPGUFuq62UCqqlidaSTpnfUhXjniWib8WRn8TGjxGleATVXTqrr+u8kPTlgvQY0TEHqgoSvL9h/IThacMgBEhBjX6y2N/zv/O/+whd83+GSP94DyQWSuXpNWQEZiPWbEbS7UsVob2T2248HlGzVmAzzLRvfPyyTihLVCfxTRToVrUnXvI/HQAMcQLG9jOkiyj5RaTMDrYV/x4TFwkosyPTybqOThkOg6al4EUoB1aKQUaGUikZSCXpzZINmqB3FSgFRnbmU3z34OUsHhlhXmGIbFxkzkjiqp77y1GM0WcDfyPVltjJUdIbIDrGN/K0+2ILrMcEEEk1JCi8KNEjqPl3NB19/SNXcv+qPkZtz5MmyMEUXkQLXuNMY+TqE5T5GL2AWI+qDotLvUFgvNQnMd4hj16rR72n5xkmkE+AzBc1TuviK/VShLSxqK0xcxvDP3F+SaT+MkVEUInw+i82Cr4svSX3efkT0rOIofLfthXk6XoMTheBFkGH2n6eyTiKoyVcJbXH5qI14v3TpHnhSbMubg81INrgWicNE03PRCWpT0u9piIWcSd//9OjKaBiGWGk9HIcnYwCQ8Wngwyxc+7f0XHCbliSppCyDYu/cRRVcBJMqfcVw2A6LV2VSG+Zv4BVQ4Pc0zcLL5Zn/2iAMHLzvZFLVXWWgtOGufBqt7vK2LC4Nva3TRGGaG11q/pWoZ1odEaMUoxd9Pl7H3/s4a2XJj31j/BensztCQXfE0DMfLDvJdaXghrE7lQre9WYoTq7QWPeFA8vuebjGl7dewZGv6TCQV7GioSNUz0zvPgZM3GJgQD7beP9J9RSuPcKBwijA+OF2JVWz4i/wGsP3i3AF09t+3l3UMLSL5u2dZYVvd/4MVnRtkj4olPd62RVljExVKzXo6xNzwdwZCXWWaI+I84tEOPTYrKhdL81I5m/XyCF5akG/kMzTf+ofY1/JAzl9rlz5Z6+PsrWyt5cIDEuVYJ3KpxuEmzjJjesiQZgRv0w086hNM3dasKJ8pPQ2P9ZOHvuuNOF3ErINYT8b9Pfd3R+lXzHfyVDQk+CIO9XckAlSyCvRdwbQbMYM6w5ez/O9xGE96uYQv21mmoX1XN+e7eu++3xx4vGnxfP4Y1+TmM8NF2HugHSpi0K5iRLzQj+BqPmQz4TD95z5dMBKPDmCX8T8wI8bzwgLyab/g1KpB35GBObO71Q8CaBD5yJslKZ2ctTUCe6ODLusMUXPQpqUc0kiTnN4AnIdinMDeg/czbF5Vlo6EmW/cgtekmy2YUgLWEU8oYvDWtoU88J1L4OFdv23hrmtf1+82VNqX6MVR5Xz1W5ogxvv6i3jUDNrdr4sfJdJ/9V9YbSoE+M+x1MoCr361kknpsBcxyO16GaBSK8ZqVcOUmzfZ+iOPhuUjygsawW1RRKUU/7zJ08/tPy4Wmb+hc8xyT05xNycTNNfOKpGCLH3XPywoK7QN8155CRDb96zQn0zLqLaNThubUKeWsSyhYreO/wzmNtiDFa5zESE+JVMN2e3oPmsOeOLeCScc3k4uPEhEhQHxjoOmg23UcvoLBL8b/eQ+nGg9EL73rQG90qykGi6BR4V/u7jlWFPGJOKgx1/qp5UVR9DmeJ5xsqwRiSWOPZ29NKT85nIHUQBDDeUEi/Rp99zb8tSXn/HkX7aiCEU73EA0eb0HaLRP2/a8nd/eOLuqWvVNTxyvxuhAGEAulgDWgHJlyHK6/BS4bA7CH2T7wgHwiBrsaZJ4nlE8R+eXUJWFQtnjSlPe9mCaew1b4bI314N4fDPnA7gzvSC62RKzycLMZ5o81QNZL4pPV3p2NaY39dqLp1TkRM1qvIJRUdvKeQG+CEf/sNpS29Y6mQqn5JmvQ9xgjG2KoWljGIXF+qIloq3g/QeYZURzcNqr6eQ/BaIUGyAK9DED5KeKTn8DMNViyjw51bMil92DoOat9JPFV2fGbPSBRjVU9Ycsjjub2/mFeoymY9H5Y+uKJpjWXYpSCQOuZr2nkq1lQBexuO5xWcgzCYcCjBoNXssmC953n/+8W0Vf92RU9G6ohaE77CRv6ldkpkMpSQ8d7Z2Cx6cuxEuatyXaESff3Gi2b7UJ2g48XHyXqgRDZ9It4lCl/jQUzcTTb/fsrhMHH5z5vsmo5+a/vZ4U9bw5oH1uPcickDkvrDQMULMqqb/B+ZGygDlTTPv+ur+si3D5+XEn8V8DxJZlhkCiHVaaRrZ6yIfOLh/dJJXBCfffqeu3IJeYOXKn59YhJFBFU1qiIqRnzSRiiNHOfqk5ZEUVVVW02piIqIehWMiAUR9eoRcUniyVqNjIhKAjEvVnJSFuPMqPhk1FYnsHkH0IVUQY7y6XgZ8FBdc0oFxVBeayW9R9GqghCF3nJZO6KIndksFWvFtyTUasqk3YKyquQip6F6CqHl+O8OoN3BOah5rSJ23I+mQO0Yf46ZBGNUIT4kMRpST0Bsc859cmFu9i6Lw8aqBTu+ByAIPCk5DjED2GgeseugYufj5SEy8RGkAqFQfmB/ZG6fBHmfBOSRRzbgzTI1rgJixRM0yZ3RELHbGHQ7uaD/W3r35Uf02lAvR+ILTbUGpWLGHubU1yKNNdKm9MRMrVHyn5eq6ktExuokYhuzslI9jY4RQIi2Kn0Ro1iq89FqtNYpJgJVMm4Dig0S3FdVxRoxyVhr0lGU5OdF1GmIiJcn2Hesl/NhAYEeffhbbn7owX89DVACs0u975UwHxH1JNlvrSZa8nHMGx5Yx9VHLmdLvqs5ASwCTY0ySW05rDo21ieonLFYzrlmEN+ZnuOVd4r6WYL3Ui0G+moDl7Sx6E3lJt039dU0AVljWUzeko/FfUNL0c3X7f0JjhfhgoBsGx+5I+eISwHOH0xohlEtE/sFwAaGynfSHeg0lt+Bt8gTnaTJ9RYRAr0+CSJ4JkQdZIOfEpijKLlDtEIeJCuqmVpXDNZu49D3F3ng4yfkM2H0QSf+VWPJt+ry0MbIaZoKRicT8/ZuVYsEClrLSAgyEQajBzOWK5Q2NcdJ3bmq7R7z52mskNfIUxvR0VtZpQ6Q9Z1wJIq0EY6PCvK9ag4Ma/bgXA8jg5bcwam6VXQCW/J5rjz+ULwY8W2Kuo1/Y1TpKRd1bjGmFMCedJpKEEq2IqQrsSmG8loVOV2kfd2zLYEYzfjk+4I9W/dzageohux4uRmvX0pnUvGul58Pb0i+X5zoQLYfXxmhlN6NxgW0sgCVryOsZXD0AFZWDmT5qbZYDVsIqGahJSZyx6PuWJwuZVb6Y+TNYyqmqIjDqcj7yz8iHgrSavSSGL1YaTTbps45ZFp7p1vyn+q1aW8b//hJdm35r2/q6Jq8PDV2bdoAwNMe2rzqXtbKnQ2kLlpnNm80DA33neAlJzge3qvUrneydzIVt28NgHlcFn+s00s8/rj0fNcJqJghFRWCfEzvGWUkqw0ZYsGLyEiYkkIQtri942tlVlXzseeh3m7O3vowo0FIX7+wcnCPRun8MwKRNwuE0tClUnPVx9iNk3lyqWKUaYNimqkQ149VU6dSRepKitP9Hj41b1Zl881HTu/AvnIqLrZURpdi45Mw5q2IrE/625/EOvJknDnVfI2CWUlE4lKVK2dQrpzFoM4hQijGJ1N2B5GWHRh1KIF+423PDH0werGT+N2xCTJJn5eRCS6pkcVs2u1cMp3Pqw0T7MvLN2P7NIaEp3q+U95TU1JmfwyzTnFxNeOPPcxJdrUYBZ8TjXtJL4DwfTlGF4dtfja9SnpkRHZmc8wvFHmgdylWkJ29Ruf9rnOxwj8pulTqUzHjXSKZ1mPdv2ejKLF69c5/Z9Tv/eW3n7GA4YM7p/z5wOC7kfi+qtdQouQ6gd4pQfyeoGSXmVbdL5E5xerFhEEBwYxLrc/jNtQpu8QR+7l4zbD6bTfZbDr9KkQ/6FU7JUFpSYLHZtg0bZfVkgMhwE9Ynqi9yIi2r6Y+EdcynfnayWD6q6BzCjJbg+j4p/3D9Xfcf+WJaDhM58kBpTmC2mx1ucs+pJWEihXpT6cJfZeGeH3m//aH3qQvRvW06rBXE1OmyBP30Bq7/Wr/jQ1iYn0gdvLFubtdOfSO7kqJ3dM43ijnNpek3I94ojczef7ITBVfqSEkY08GPxt0Xsvr8uzgBDL0I5TxmmHp638lqYz8reI/Ksoso5KA4KpMmI6cQKXI1F+ZmVDLPsvrPgm8HAhNcYAMUNtYIPSEaeXpLhcGnXKb9iy/jtUvK2qmT9Q6DxNYYJ3GXShCZIRiynLqz0Jismeo6GvBWaE5vyCyv4905k8t5WTUiny6/OD2h3998XKWjIxw+rYnb0xxPwRZp3r/6hW8jwnlflKyG0s47vEZPDv0FPHaK6mX3Cr5WfnzxJgrEeYi6uuhpXhBfcOsQsOYXYJFofUsdMMubXam+A6mOdZuCz6m7WJlqV7JzOkbtSEobrgWGXd9bVbt2MxwU4ydxLM6RV5gmta5FUtUaqjOXo8NosxcIQUuT2Gr4ejdQ3RWypp2noxzja9MxyOetVl0DSd684s2EJrR7kCCt4mY+SJjMKi15anaMq+kWs3q+2ofeWt00opfLk2YZsmRxv4Z/wzFBN5eG5TlB6ll3TqKZV1XN6OhPGUFeV8sQ9uVkUJJyaOM6MHMyXwNxNNfeTbOzxPVgFf98X790w8Hz7Im+KrAKlS9oNUEgI6NPU2eEJjIdZWZZv4a4+LJEATrQ1b12kYj7Ijfn+c++fVqs4ssbbKzY5LR4t76luaGFnWtU5T06iW7RGkMibF/3bM1df1NXzuOWeVhztxY5MFZabwRimHIrmxKQu805WIqNpCytYROVQUp1xFimq8xXfas3KTMvXWrTed6LhUJLlOJ03V/QITJghGVZrUjOn3nPtHBvq1NU8WIsla8eamgd/7i/E7+ErYDhWtNBWFED244hMdpDlXhBT/+nt72w8HjrZjPiLIKxSf4Tc1VI98mC92aYX4ivM9pN5TXICnqlJ8H1KOdlqadGUhm1Rp5Js3sT3HuzhCO//DX7qgLwXUrcgSqnLltGxlXJh9XdNHoCEfv2UsmQgOn2lUp01cqqtH2zveiLUp53Xa1nZ2nq/B2xWUmxFEch3Ta+ig90+sPGp/ZbqUlt95UrNovDQ1suHvbizv4S9nMNNb3uPTxZKgWY9GxoESc87Wf6frfzz/YiHxW4JiaKmxILiTEdZOjEUubgEzbvaA/z6YH6iAzEmidsSDv/+0p2Fj0xIs/eFIGoOhTEsaWU3ZuZX13CBLRFY3QHY2ytqsTk2Bl0p/JsCOXa3B7mw+/dqXVg8qZ2aGk3mNFFopRL0YnLJk9YZmEhijJqzdOK7+Lo9L/3Pya6/zewR1/Md5zMHPrMFtEXqfWPgfjMpS1GWx9Tvh/VCpzGfQ/4th/foidD/QtM4H9tMJpiHqRxCkyVT1SS0yODZNOMUDqdZwkSWN2u06l2dBDrfv22NouKGXKGu4ByUhVn0mtu2gyh7G9lfUNz7PZITciE4cSNPWfoKDe+SOzbngB8HglCOkoJ0mfGxauYHapwGiYYihwnL1lO1vzeYbDgLXdnYTeE1tPhdS4tOILrynaSFOvVuPOtqJ+xk3zLeGDNt5JawTU+s4aCHZbuEF3RqqfWjh71i6r72TO4G7+UrYZNoTkCe0ryJlXYiU9TgfMWvgd0mYr4Djyfc8iGrVz1ARXKPr8Mes7brXSMruyX95v8xvdd+M5EVWITnl6nZm0TtE0bKYkHJuZiZ2R11JjmFW/2Fl/1IkfXk9glO4o6fo/bHA7hdBStka8GHZnsvzhg68iqyOsGtrDUXv20FUpaU3MxDlQz19/paQl4pMV3oYn7VVkZhelkxoqndYSoXU0KDZGvlzx5oYH7nwQq3D4xjVPJVmddO1PR5BVjKiYNNa8EtV3UNLZRH4JsS5o+mIc5dnjz+EF7pe42HeLtR/yRl7SWMKfrPthpujibY/1JCcWhel0FzVkv6cRx7VmvVujw0nP1NgRpdNfLY2JeS8mr+RODMIu6dJYDx/YzoO9vVWOpEQbFwIra3q6OfyK71GQNNtzOTbnu+kPu+twG5n1MSpGd86ynYK+A4mXGnE6QSdm07zxeH0u42Lmxu9O2r1WT1/X/98Y5++04r9iYxfd/a4jEJQbjzrtL8YiB9PKDIti5EzEvxnnl6ESJ2TjDQpiRfd/MBCUOWLHN7njrWdk6fDvdWpfL3hbo9Suj0BNPySckb0Z537qk6M3ZzabJI1DmW0FulXe96ehZMYtcVrrGNWjS6VHs7vNSYWt+R68UeaOCFuyouUE3LkKDAA7ct2MhoaBlCVp84nIlywn3waLrlzPthd2n4ea5wnOi9r6kKROgMtdr2u0DWn2YeJWa00gCipilGFBP/fzF75w86ziTUny1hj+krZpZa0tKxB9K7EehjejCamX6ScOBkkHd9OVvS1xrV/ay4bLj02ZfHSx9e7vhUooyaBftdPOjIvjWvudx13MJIgeyviOHPXN2nYqL6Dd8m2rvau7aMvxlDHNXq07+8a+5Tad1wlWcnXHjw84Wi1xo/XwOrFHI2O16Mb/NzJxDV0nij99w/
WrKlo5RONogemv2kIFg2NesUBnVNKsi9Wg9GcMpSBAEDIuIvCgWLoG4aNfT+um5/ccBPJOgQ4Ikim32tggdRqW+tS1ND0T08adTu6i9oy0wdpOtm5qzxY1GC/fjUYL16A3kauU+UvcpgXCnJWP4fUF4jWjJtxIZ/enCO0GypkBbNyFFSG4FOxwNgjzmTch9rJAXZepN7UzFgvLxAI0Hc6P8bOCSSApSMMw8L7kLqvrRZvrmDMGIGlNkgmTx7VtkmozYQZoSiEZGf9BNWnWGGfrdI2xr+MZJwkSkTsX3rLhvnVHpzimVELUMLdURoB5hQKrB4cYSqUYDUM6oogj9+5lVzZHxVoJjOHRnqFUYKJ/RDgPLIhpGOBvEbBG5aTTfzrTfnYCTsSIdw8JXLJ8A9vuPjkjc0eL7P3UFX8x2eoZJbvUHgsyqkYKOJtisPhKhvzTyQ+vhmilDJeOY8v6frFdxfMDrfyzVd+DGG3uRFBUfGuUI22s5YxB8hputylE1ZkdobZwEoWgWp9JnWyfDsT9VL9vnT7aH16iJ3C1ZMWYZ7gwZ9+0dHUyihiNMGrmsGAkZsWA0ldIllRvucKi0SKhlkEqgOPV1wwo1pwlEr5MqogEE3FRteYbphLXmQLL1dSdhRLIv2zbeufDV//DXBEJ2N2Z57k7/sQJ2/UpIcQ2sIg1TEXUPD1BDrdBsJdecyurop8QhA9j4zQlv1Qi7eHju+HIBfOeIya4QtA5gvOISfCHGxMSopOZs30D+PN1cL2xUcAJNYK2yZO1dTWlqT4x2T5loN9ynNZieAMPguiTE9ZPKwEm4IiPUkrdVdeFyATk3CBGlYGMZ1u+g9lFx2F7B7hvVid7M3nykUdlk67JBwtQfb/zZo6q1emeeDrmaLLX0XauNAnlBOd/WnGVb9/7lmepAs4IzhjW5I7GqH9KPPogCBL+tCkGy6YlyHnZRk94I+Xc42xNr4C4AxMtQX03J37vS/qNT9x0ssdcFXi73GK9qbpMSWK2RsstVYC5BilSGoVwRiiX7bLEiRm2qPhqP5M4L+IU4wXnVZwXvLfqvUG9qPHWW4+IQ3BgnKh48XhR8aLWi5oqQKOvNoOrR2KPOEUiL+I8om1IDHytn0qdOA/Oi/cO752q9Z5AqzSCHnFqcBr4BH5RwSnqFHUJj4tJjmN8ta91Amuqk/Ret8T9rc+43YJPxjPrON8KulycX/7TX36bX606DICfrViI2lGet/V2bl7YyarBfm5YvAAIuK93Dj03rueF/zfbetHXefxpHu8RHY833nLt9c6rmaOfjoVGLaW7Wp+6IiZWedyrXpHNpAfycSQZVyYbV+gpV1g2vIcFpcefEkq0XCqri+Ipq5rTQgiZXakAsD4Xgsak2UlBRf56/ff03i+sPlGM/IvHHG4RNWMNGe3qeTpViLkvgW2zZxztVM+/CLI58d8d1Boq1SQTW2rwgni8GJzi1KsKCbiQF/HaMPqsUO1WigScBREx1aRT8i9RrIL1STpMRdSLERG14I3DexBvE/KUBPzHaxU9QVBvkqBDvFevPsHZFFRtFUxIxaOiUq1bKc8TkfNobaKZZpfidGFFG4+VJHq1z3o9PnfVS+7MPNfxg1WHArAzm+HKpz2T7nLEXXP6yMae2KhYhWXBIeoKhZM9vFElaUDScYnxievc+wfn2nA/OpbHU69lNfL53WboznhrzIrBWA2GnnLM3EIBJCKyT5GsdWjGEo/7K8gPR5cmQZL7NVHpLMquwgmfu17v+mLfQcbq5yz+BMH6uhvfJlFUm3Gi0f/dB3ylOo5SG78coWLUf7ZYCa/s7VTN9A7h02WMGNQbKoU0FAKoCCZQMmGElA1q0ogo6iziJSlzaIMgS23wLiRWm8BMiqCmjDcKahJBVpBAUBGcAY0t6sEag0iEdQn2Mj4kcBlEPBqUSHUPEFgwsVCspNCy1JmPFUFNGjWOILeHaDCLcanNXsy54HLtKl3j2Db2M3ZOhEEUbEqtnFo4547/VE6sE0FFksJ6cMaxJZ9JBiXEE2E0Kg/0iPJuUVlihDob8mRWVYUJBbv183bS3ki02zjvogixqBHjf+1i/e9smPJ/fMNKDj9/N14MkTEMpwLSXhGeNNe6eXlH06QgmuzDNOVqYtsimd9jNI2nJM/56Q91/e/mzzUhHxUfnALGS51nIGnCbEvnQrWxum20OMOgjfE4Tar6vUqkX1732dPUSEmSsnU6EcKwhI8zCBFp2akFvwgwBOzlUHsTD2aXY30Z6z3iEx9XBVzu+wT9n0dlB7H24Skwix7ia1/H0Iu+Bqwnm9mECETOoiaLaAhO6DzoEXJH7aRSKjJ4wzGIS6NSoOfsHyEroWK62Pv5t2MRlFx96WTT91LRQZwrEWbSRKMOkSJWT2fRm39KNr/yEQl0uzesmpaXcyBWVuJqUFGeZsq2D0ydfe6+WXN5xtbN9GdSpFJetwU58Qhn/8qJ+MzfeKLnWPw+ScZM8bfasWWr1kcqxQpbRbmyLNm9f390H38EHpw9m7/0LWh+YZ8BHJng2US6AOOSlo+SAKXTCYPtvGT0n/W+97xwVpiyl3vjz1dsAq1edTHHacJWt2k/s7AT9U2A/6Vz8T898ulnDdjPqngyiChGFcQR5kcpjYaosygBHeYxRvxKPHn2dN2N778ADy18g5CPtuFlgIicKAGBMVpiE3r+ewkZImYvxdKZbS9q70PJ3rrt+Fny32W59zHCtSgn4M1cLB6VkFh7SVFGRSmNngnh/6GMYGPY8O8vZPY7bttuwuAR1K5qxfauo/RMWnqRKb2e1lqN1KQBlrtKdMjgVddvB3jepk38UfsZsnO5d1aKpcMjKIbXfXCPbjwxcwTI21CfSSKKKg/zPgjzVKWkJgCgdi3ySZjlRaOvu5K5JRX0Azn+f9lMsza7BOUfKMZHAxFlU6JS/YpIxBm/vp67339WV5DmQ2BebXxoDaaKq6SMoZdNUheoTZvvQ456gvhJgJu9yqWLnu83hCvWJrXghC4Kj8FrQGmwF40DwOHDQQq6rPrjEgPD8yYJUR4mHdyFlYJacYqGRCZDRechKMEEN5EN7sHajSB7Jzz2hsInEXpRArzvwnZ/HxtsIPAVrO8gZ4KmGy1rJ8Jatj8sBU94G7RPfB2YNHXzXvWm1EB3KPakyj9cV30nQq6UZV2vpTOOZXc+K7EYffCEbN55fRfqDk2G4WSCNoID5DVIKytUgzXWqg4Re7Pxwb+G6TC+8cLFvGLFUw4oYJ8BjVoi+l8C67HEqJsr4nPiEUFVVEM2X7MsHQRd70KCN6kQagNwpNb7MCe9FJ1M606keSfuExaDyDqjvCczp/zwb845XeL1KxP+ZREEXx2PVEQtSZapqMYM4Kt8Rqnwm5PD5WJRTaPiyIQ3k0rfgun5JM9y3VR6bsGPs+H1CiCqwZTKqsxziVmRZM3KK/FujkTah5ryGMld/GyIzqcncx2QJtcnqvjbvKHgTfMz9LLvK2h6KBNivZETj/rohenknMpAKmQ4ZaQQ2KS1Uf6JUMsvVCMXxJIgbE5HZ08feGXGlGRikL0oV8Sl0a2/uqDnL8XQTvu1NLnWljReegEnouAI6o2uT3vTtSa2Pa8RCd6pkKr5WtLEECiT9TpPLsTTUEMtuTFBdFCFy+2u3X+861PnyzgqJ3FqtYISSjUPrYZdUN5UP4jPVi1o9BsAipzVdM7BuMFtlkeBUUzhOVzX9TtweRzNY5zZ1E1V4SsQSEwss6fE2A+5IXn+saDeqaeT0cqx4743UHoOAI9+aztHv+/RhxXZAayojRcdiNC4Le1Ky0s1sR4uXuYAm7d2VXBVVz0hjDR65g8vWYiJ367iu+t0uNMM3v2UK3dm8IVSDfCdj74bVfz1vbMWPJUFd8LU0owscmAdRsogJRVT0JpP1XPRw8TdvS8SkQ8AnfUOhjGfpk4BXUWhUPXjisPjYrdGDSxtasKTTOyIiqko9nNx2Xzn4HftUkNZDapiiogpqJURXeCvJR2sTe5HvCIlnI+QBv3l08k+He2e1V2k4hD8WGyVyv6mvs+X6+pcVeJHCN1eevRX03h7yT/lqBujW0lz/xSCb4mHZZsgj1QdDm3sC28dzm9nv5r7xVvqtDU/tYYjxlgTZfImo4We0ZVH/992lrlHEe/qxz71O9tMWs0rAk2dIN74+niCaNM0U7u9IbFG69Jpb6SmFnlRjMKDcVz+QioMytc8N3yqW+H2AelMBNnaHIEUwXeTMRsxGPqOvZqFS3a+AOSziCxsEuIGI1wv1jTI71jT/fS8oKn8rwbSFm/U/mfZu8/azqB87QmH4EnjMZBer0H6QfLmXramTqdilN55f4UGFdQM4aW5KT7a9VaiXW8lMJbATN56PuhOZcQfQal0BgydCcPPoN7/IRFeewk99f5hxVLioBavooyh1PISkoy/V6ESLKLoT5zCBY3Zft9gQbzeIXUhZnI0wckz0k2xcL3nrUEhjH1PVTFdVjIn2HPmcXPPWQQ+gY9/5Rf7tTvIn2xF3ixKIPtAcipNsW1N9+u+epyiwoioXHnvPeWHr7+gj/9fN9P6gKzdjuUPlOPZvEF/ovOevepZxurnRPyKZMH6BnM5AXD9NGdfp2F5G9xkj+CxKkZEriOufDiwZnD7F4c4dPleQOjLX434MocceyIj/lgMMZ4c/YMfQ7Hg54E6Cv6CcWd4xzFH8I5jjpjxA0xF3YRRNybuIqKHwHVx4WxPgbMp8AwKnDmDUOhYNJo/DfWrkutLKWpuFy9Faex5kOmdaVqVqsb53iZjYawnPNVfeX9mQNKUjcUjumVe0OXFXKrGLEtG3p78Be7Q71fU/+CQxamnmuztMyTyVFkycqmbif1srNvM4Zf1snd419EZE35DRI4WGYc2V52rMa2lizrA4YGgG9N6N7Svko+H9ziRvzNSue++T+zl73gJ9x30Xe5+9KKWlMwINtyEmN2oBlh1WNNPaLYxONJMRp7mk9XE0/tmfH1p9oIdBLsDdRZDTKwlYn92g7a8rir1glbOrELNZvb5mVgZxGkHT3v3nw4VMb/0Jl5ad0AbpqnaQQC1onEqNHUNacPva9NU6rWhIx0wxogNH5FU+Px7Pnjc2nB3RU795VrSmYWvx8hnMJKttuZKrdw1IwyQVgRRYUY4XlV33FjkYeP9X/uUecC8oItfiDyVhHgyp3OcgzIji1yo5In9MlZdJpSGikszNv1JRZ6WjC3VxotqjqBJ+I5aYuAp3eOppolahBiqmVjxBsNWb9z7VuVX3OfXJwiH/w3c/ehFpKjUl2YgBUJ2ELIFMTvw0thyeWC3M8zLKcsynBtF5UYq+ie0ga0+n8shMsbcJeFt+3W+Fx8Bzm5MnPSK3+IkepRGFmmtS4KM68Fu6a2um4VaTNwKfNcQc9PEvyXqvFsYV0qHLfnUTZTnbFaT7jnUm/jtKpqjCr04lQPc5JE1jK5NJNgT7+OEWFApei+f37199MH+Fzzl0DB1mvnpadvBuiBnuBUIOOS9t1IeKCxS665CzDmmPo4oSJ1FdIy6rCUG1qmvYl/GiUSMpAaN2stKZb1u1wsW8MC3TwRekggLShjeQj54gLTZQSi78EYo6wKcW4VZ+maMD1B/4F/or/3PCXUnQeZZ2NSHSIVfpHXMO5N9XYMpLO7X+VICgRkAyrJ9QzBixN0pzaHt+Hcx1SNuU4OtHWcMSKEKrZOMpqqiefAnqCKn/XdPqDZ8oxM5rEGsZCohbkyzSEPNQya00u33uuNf/7OII/p55Irfyndb3UnxqWSN23t2xtagKPctRu6SreTtNiDmqHc9QDSqc1JB15UWe4H1Sc7SNMewMoEe2e/qR10v1GOzhIFCcJEn/tyADH8jDPB/OO7C+m8Wp75CV/gTyvFRFN3BUtHZUtL54uIFaLRcNFpMat1XCTiMYumGJ8RLitx80CwqRUQc3re2c5UgkIYSS3u3ehZfYBZfmPRs37tf8fFqICTT4VW93qpQmsHlTkuFNn3WOjlVuw2RaHDbn8h2BKcbG14kY/icMv2kZg0jvBWfet8cVp9YmA1i9YoMHUO/efkCRoifqtnp+sMyY9MpMwC1aag4DWUWkCvvYvk/lCgP0mk7osvQ1IUqNaRpncCxP/AT72NgFLXzVXF0hP8pOz73oSteUHl95q429noQTxZPWH0SXtGUoAbxoVib0VHtQcQzODL+vPsSG7dfoFnU7EB5y7jPfPTs/T5+F0eRTv8He6LnCwI7/ucUFrz75gcVdnt08XSkQJlZgDF+UglE1CByP9jvHn/aW3tE40tEdb6MlYGnFOJ6jC5jq3fmVzf+2FaJA8+XgwHu2NKTKNTd0vOUrzcVXTy+ODMTixy69Yy6ubiSC4Nsz98b8a9RvK3hSYnShLnRND88DuZGx+FzzGS+uNGdS2rS3qB6vaq/rGvV8MAbZERUHfCDcblJCBDxKnZETfA4SFHFjCCyUSv2PwlTAU8kxGapUKzvjdtoocBooTADozJ5nbNSmYvRTILCCRCHW0TlMVE/Lcg/0XaYZL7a0jq1RUyoBLQihq9qaNam8X8jIs+qNnBNkJRqiNGr+FraUB9CpSHNklhmI1rfhcn3sdN4Y7y/uYz7j6AY+3svOOGpLL8yRew8o9Y1E1WWc9CrfhGE6eC1GqYuRYJ08jhr9dGWADhJc07ljI0vUE7jmkSbEPCMKg/Gcfn9WZPZdO+bTiODarrSO+53kXjSOkSowxizHTf7OxhzC4H9uprgXHzwdVK5LH8J2x4unvwZyTaMlFVMDFKS7CY77F18VxKXS9vEInXhaUer5sfeTYMwTayAVYzIH1Jh+J2Fhx1yhAbyNqNkx4D5zXiMshl1VNaSpvVdpxJkqaUIjOzy4q/IDUc7bn9L11NVcGWSbPS+x8g9z/yITc9O/a0xwUfEyCwR0URNOsCRWEClbTq5NT3S1KozPZei3ftVceJwW9Xz3vdfdeQda0sbGsKHdNMxNlfeyK7yG+gy11GRbtAM9L+IjtRHCfknAr+BqO8Uosj92fCv9nXby9unjoUym5KmEtuvJtymwaxQK1K+wytRkqiuKd2GfxqQKf3YoHU1SVzHOGXCwm+jHjd2r0c+m186Z8QYfRfqD63CgrbEu9OpXjR7AY3vp9UkTLGOxHjv8fFXh2P364HF86pQEE9JIZ46g70PW7D4yKOep8a/x+MyqA7XWu+TlPRY7kKkBgPcOMMijYnHxv4QHYun2mobbde8IGMgxkUVuXzX0PDPN/IW+j/z08TyTnIjBT2WTh5mODos+WL2ORSjQQJr6dh2EyPxKH/pm+X1xIVgjH1RhN995WgOe9d198aBbrDoglq9V0SqcK+iaqpasCqrMvakpeZltXZBylhTZk2HekEEa34Qpez/5TKZs62R50RoGRCT1KnG5qTaUwBJHcmzbul94mCLqQI/jSHP1+vhqtrOZa+X0lTFq96pWvr3kDDuzd3MTjn9qRYGyzQFeJ8Sx4E3uhfvP+SJ1dSQR9UZFW9FrEnwtxLQCwTBq02QcJJiVFVWJVkMWkdbFyEWAe9r9MZN5QY1Vryi1c8RY4wXQUVFnPohKtFvdl99ng/MncBPp7yRYT2s6c+DxV+RsUm8+f+DEI89u5ic/zH9/h31v8uMyqNRj75BVfvU+1ARixXRJInrqr6nSd6juERLq4EEdbwKEK9j2Lk1xMRkiEPAG4y3VvAidwadeyqxn79b4APea1p8bL1IA/ZZTZAVI+IkMdNGwRoMRgSPlyrhkwONUe+SHhINgFAF69UbUVExRkVEkpJ2tY8fPN5XnQ1FsQ986NmLNp7eLfzVH37/VM1pyQHKQY7b/h8oeQ/1yVX93gAAAABJRU5ErkJggg=='))
try {
    $origemLogo = [System.Drawing.Image]::FromStream($memoriaLogo)
    try { $logo.Image = [System.Drawing.Bitmap]::new($origemLogo) }
    finally { $origemLogo.Dispose() }
}
finally {
    $memoriaLogo.Dispose()
}

$rotuloProduto = Novo-Controle Label $cabecalho 'ALPHA7  /  INSTALAÇÃO' 125 14 544 22
$rotuloProduto.Font = $fonteSecao
$rotuloProduto.ForeColor = $destaque
$titulo = Novo-Controle Label $cabecalho 'Instalador A7 Pharma' 123 34 551 42
$titulo.Font = [System.Drawing.Font]::new('Segoe UI', 23, [System.Drawing.FontStyle]::Bold)
$subtitulo = Novo-Controle Label $cabecalho 'Escolha os programas para esta estação.' 125 78 549 21
$subtitulo.ForeColor = $cinza

$rotuloSenha = Novo-Controle Label $conteudoJanela 'Senha de autorização' 24 14 310 23
$rotuloSenha.Font = $fonteSecao
$senha = Novo-Controle TextBox $conteudoJanela '' 24 39 310 28
$senha.AccessibleName = 'Senha de autorização'
$senha.BorderStyle = 'FixedSingle'
$senha.PasswordChar = [char]'*'
$permissao = Novo-Controle Label $conteudoJanela '' 380 38 296 28
$permissao.Font = $fonteAuxiliar
$permissao.TextAlign = 'MiddleCenter'
$permissao.BackColor = $azulClaro
$permissao.ForeColor = $azul
if ($administrador) {
    $permissao.Text = 'Executando como administrador'
}
else {
    $permissao.Text = 'Sem administrador · Somente simulação'
    $permissao.BackColor = [System.Drawing.Color]::FromArgb(255, 241, 229)
    $permissao.ForeColor = $alerta
}

$escolhas = Novo-Controle Panel $conteudoJanela '' 24 79 652 163
$escolhas.BackColor = $branco
$escolhas.AccessibleName = 'Programas'
$rotuloProgramas = Novo-Controle Label $escolhas 'O que você quer instalar?' 11 10 390 24
$rotuloProgramas.Font = $fonteSecao
$contador = Novo-Controle Label $escolhas 'Nenhum selecionado' 432 10 205 24
$contador.ForeColor = $cinza
$contador.TextAlign = 'MiddleRight'
$contador.Font = $fonteAuxiliar
$opcoesPrograma = @{}
$linhaPrograma = 42
foreach ($definicao in @(
    @{ Id = 'PDV'; Nome = 'A7 PDV' },
    @{ Id = 'Retaguarda'; Nome = 'A7 Retaguarda' },
    @{ Id = 'Notepad'; Nome = 'Notepad++' }
)) {
    $opcao = Novo-Controle RadioButton $escolhas "Instalar $($definicao.Nome)" 12 $linhaPrograma 628 32
    # Cada botão alterna sozinho, sem desmarcar os outros programas.
    $opcao.AutoCheck = $false
    $opcao.Checked = $false
    $opcao.TabStop = $true
    $opcao.Padding = [System.Windows.Forms.Padding]::new(10, 0, 0, 0)
    $opcao.BackColor = $fundo
    $opcao.Add_Click({
        param($botao, $evento)
        $botao.Checked = -not $botao.Checked
    })
    $opcoesPrograma[$definicao.Id] = $opcao
    $linhaPrograma += 37
}

$painelPDV = Novo-Controle Panel $conteudoJanela '' 24 252 652 57
$painelPDV.BackColor = $branco
$configurarPDV = Novo-Controle CheckBox $painelPDV 'Configurar o PDV agora' 12 5 628 27
$configurarPDV.Font = $fonteSecao
$configurarPDV.Enabled = $opcoesPrograma['PDV'].Checked
$campos = Novo-Controle Panel $painelPDV '' 12 37 628 112
$null = Novo-Controle Label $campos 'IP do servidor (ex.: 192.168.0.10)' 0 0 306 22
$servidor = Novo-Controle TextBox $campos '' 0 24 306 26
$null = Novo-Controle Label $campos 'Número do caixa (ex.: 01)' 324 0 304 22
$caixa = Novo-Controle TextBox $campos '' 324 24 304 26
$null = Novo-Controle Label $campos 'IP ou nome do computador da impressora' 0 55 306 22
$impressora = Novo-Controle TextBox $campos '' 0 79 306 26
$null = Novo-Controle Label $campos 'Compartilhamento da impressora (ex.: epson)' 324 55 304 22
$compartilhamento = Novo-Controle TextBox $campos '' 324 79 304 26
$campos.Visible = $false
$dica = Novo-Controle Label $painelPDV 'Marque Instalar A7 PDV para habilitar a configuração do caixa.' 13 31 625 21
$dica.ForeColor = $cinza
$dica.Font = $fonteAuxiliar

$areaExecucao = Novo-Controle Panel $conteudoJanela '' 24 320 652 216
$areaExecucao.BackColor = $branco
$rotuloExecucao = Novo-Controle Label $areaExecucao 'Progresso da execução' 12 9 610 21
$rotuloExecucao.Font = $fonteSecao
$status = Novo-Controle Label $areaExecucao 'Aguardando para iniciar.' 12 32 573 20
$status.Font = $fonteAuxiliar
$percentualExecucao = Novo-Controle Label $areaExecucao '0%' 587 31 53 21
$percentualExecucao.TextAlign = 'MiddleRight'
$percentualExecucao.ForeColor = $destaque
$percentualExecucao.Font = $fonteSecao
$trilhoProgresso = Novo-Controle Panel $areaExecucao '' 12 57 628 7
$trilhoProgresso.BackColor = $linhaSuave
$preenchimento = Novo-Controle Panel $trilhoProgresso '' 0 0 0 7
$preenchimento.BackColor = $destaque
$preenchimento.Anchor = 'Top, Bottom, Left'
$rotuloRegistro = Novo-Controle Label $areaExecucao 'Registro da execução' 12 74 628 20
$rotuloRegistro.Font = $fonteAuxiliar
$rotuloRegistro.ForeColor = $cinza
$registro = Novo-Controle TextBox $areaExecucao '' 12 97 628 65
$registro.Multiline = $true
$registro.Size = [System.Drawing.Size]::new(628, 65)
$registro.ReadOnly = $true
$registro.ScrollBars = 'Vertical'
$registro.BackColor = $fundo
$registro.BorderStyle = 'None'
$registro.AccessibleName = 'Registro da execução'
$registro.Font = $fonteAuxiliar

$fechar = Novo-Controle Button $areaExecucao 'Fechar' 12 171 104 35
$simular = Novo-Controle Button $areaExecucao 'Simular' 346 171 121 35
$instalar = Novo-Controle Button $areaExecucao 'Iniciar instalação' 478 171 162 35
foreach ($botaoAcao in @($fechar, $simular, $instalar)) {
    $botaoAcao.FlatStyle = 'Flat'
    $botaoAcao.UseVisualStyleBackColor = $false
    $botaoAcao.FlatAppearance.BorderColor = $linhaSuave
    $botaoAcao.FlatAppearance.MouseOverBackColor = $azulClaro
}
$simular.ForeColor = $destaque
$simular.BackColor = $azulClaro
$simular.Font = $fonteSecao
$instalar.Font = $fonteSecao
$instalar.Enabled = $administrador

$estado = @{ Motor = $null; Execucao = $null; Eventos = $null; Percentual = 0; CamposAbertos = $false }
$timer = [System.Windows.Forms.Timer]::new()
$timer.Interval = 120

function Estilizar-BotaoInstalar {
    $instalar.BackColor = if ($instalar.Enabled) { $destaque } else { $fundo }
    $instalar.ForeColor = if ($instalar.Enabled) { $branco } else { $cinza }
    $instalar.FlatAppearance.BorderColor = if ($instalar.Enabled) { $destaque } else { $linhaSuave }
    $instalar.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(15, 72, 165)
}
Estilizar-BotaoInstalar

function Atualizar-Progresso([int]$valor) {
    $estado.Percentual = $valor
    $percentualExecucao.Text = "$valor%"
    $preenchimento.Width = [int][Math]::Round($trilhoProgresso.ClientSize.Width * $valor / 100)
}
$trilhoProgresso.Add_SizeChanged({ Atualizar-Progresso $estado.Percentual })

function Atualizar-Selecao {
    $qtd = 0
    foreach ($seletor in $opcoesPrograma.Values) {
        if ($seletor.Checked) { $qtd++ }
        $seletor.BackColor = if ($seletor.Checked) { $azulClaro } else { $fundo }
    }
    $contador.Text = switch ($qtd) {
        0 { 'Nenhum selecionado' }
        1 { '1 selecionado' }
        default { "$qtd selecionados" }
    }
}
foreach ($seletor in $opcoesPrograma.Values) { $seletor.Add_CheckedChanged({ Atualizar-Selecao }) }

function Mostrar-Registro($mensagem) {
    $registro.AppendText(('[{0:HH:mm:ss}] {1}' -f (Get-Date), $mensagem) + [Environment]::NewLine)
}

function Ler-Eventos {
    [object]$evento = $null
    while ($estado.Eventos.TryDequeue([ref]$evento)) {
        if ($evento.Tipo -eq 'Etapa') {
            $status.Text = $evento.Mensagem
            Atualizar-Progresso $evento.Percentual
        }
        if ($evento.Tipo -eq 'Aviso') {
            Mostrar-Registro ('AVISO: ' + $evento.Mensagem)
        }
        else {
            Mostrar-Registro $evento.Mensagem
        }
    }
}

function Ativar-Campos([bool]$livre) {
    $senha.Enabled = $livre
    $escolhas.Enabled = $livre
    $configurarPDV.Enabled = $livre -and $opcoesPrograma['PDV'].Checked
    $campos.Enabled = $livre
    $simular.Enabled = $livre
    $instalar.Enabled = $livre -and $administrador
    Estilizar-BotaoInstalar
    $fechar.Enabled = $livre
}

function Iniciar-Fluxo([bool]$teste) {
    if ($null -ne $estado.Motor -or (-not $teste -and -not $administrador)) {
        return
    }
    $status.ForeColor = $alerta
    $programasEscolhidos = @($opcoesPrograma.Keys | Where-Object { $opcoesPrograma[$_].Checked })
    if ($programasEscolhidos.Count -eq 0) {
        $status.Text = 'Selecione pelo menos um programa para instalar.'
        return
    }
    $senhaCorreta = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('c3VwZXJ0dXg='))
    if ($senha.Text -cne $senhaCorreta) {
        $status.Text = 'Senha de autorização incorreta.'
        $senha.Clear()
        $senha.Focus() | Out-Null
        return
    }
    $opcoes = @{
        Simular = $teste
        Programas = $programasEscolhidos
        ConfigurarPDV = $configurarPDV.Checked -and $opcoesPrograma['PDV'].Checked
        Servidor = $servidor.Text.Trim()
        Caixa = $caixa.Text.Trim()
        Impressora = $impressora.Text.Trim()
        Compartilhamento = $compartilhamento.Text.Trim()
    }
    if ($opcoes.ConfigurarPDV) {
        foreach ($campo in @($servidor, $caixa, $impressora, $compartilhamento)) {
            if ([string]::IsNullOrWhiteSpace($campo.Text)) {
                $status.Text = 'Preencha os quatro campos do PDV ou desmarque a opção.'
                $campo.Focus() | Out-Null
                return
            }
        }
    }
    $senha.Clear()
    Ativar-Campos $false
    $registro.Clear()
    Atualizar-Progresso 0
    $status.ForeColor = $azul
    if ($teste) {
        $status.Text = 'Simulação: nenhum instalador ou arquivo será alterado.'
    }
    else {
        $status.Text = 'Iniciando instalação...'
    }
    Mostrar-Registro $status.Text

    try {
        $estado.Eventos = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
        $estado.Motor = [System.Management.Automation.PowerShell]::Create()
        $null = $estado.Motor.AddScript($motorInstalacao.ToString()).AddArgument($opcoes).AddArgument($estado.Eventos)
        $estado.Execucao = $estado.Motor.BeginInvoke()
        $timer.Start()
    }
    catch {
        if ($null -ne $estado.Motor) { $estado.Motor.Dispose() }
        $estado.Motor = $null
        $estado.Execucao = $null
        $status.ForeColor = $alerta
        $status.Text = 'Não foi possível iniciar.'
        Mostrar-Registro $_.Exception.Message
        Ativar-Campos $true
    }
}

$timer.Add_Tick({
    Ler-Eventos
    if (-not $estado.Execucao.IsCompleted) { return }
    $timer.Stop()
    try {
        $resultado = @($estado.Motor.EndInvoke($estado.Execucao))
        Ler-Eventos
        Atualizar-Progresso 100
        switch ($resultado[-1]) {
            'Simulado' { $status.Text = 'Simulação concluída. Nada foi instalado ou alterado.' }
            'Avisos' {
                $status.ForeColor = $alerta
                $status.Text = 'Instalação concluída com avisos. Confira o registro.'
            }
            'Concluido' { $status.Text = 'Instalação concluída.' }
            default { throw 'A execução terminou sem um resultado reconhecido.' }
        }
        Mostrar-Registro $status.Text
    }
    catch {
        Ler-Eventos
        $status.ForeColor = $alerta
        $status.Text = 'Execução interrompida. Confira o erro no registro.'
        Mostrar-Registro ('ERRO: ' + $_.Exception.GetBaseException().Message)
    }
    finally {
        $estado.Motor.Dispose()
        $estado.Motor = $null
        $estado.Execucao = $null
        Ativar-Campos $true
    }
})

$configurarPDV.Add_CheckedChanged({
    $aberto = $configurarPDV.Checked
    if ($aberto -ne $estado.CamposAbertos) {
        $deslocamento = if ($aberto) { $campos.Height } else { -$campos.Height }
        $conteudoJanela.SuspendLayout()
        $areaExecucao.Top += $deslocamento
        $painelPDV.Height += $deslocamento
        $campos.Visible = $aberto
        $dica.Visible = -not $aberto
        $estado.CamposAbertos = $aberto
        $conteudoJanela.ResumeLayout()
    }
})
$opcoesPrograma['PDV'].Add_CheckedChanged({
    $vaiInstalarPDV = $opcoesPrograma['PDV'].Checked
    $configurarPDV.Enabled = $vaiInstalarPDV
    if (-not $vaiInstalarPDV) { $configurarPDV.Checked = $false }
    $dica.Text = if ($vaiInstalarPDV) {
        'Se deixar desmarcado, o pdv.properties não será alterado.'
    } else {
        'Marque Instalar A7 PDV para habilitar a configuração do caixa.'
    }
})
$simular.Add_Click({ Iniciar-Fluxo $true })
$instalar.Add_Click({ Iniciar-Fluxo $false })
$fechar.Add_Click({ $janela.Close() })
$janela.Add_FormClosing({
    param($origem, $fechamento)
    if ($null -ne $estado.Motor) { $fechamento.Cancel = $true }
})
$janela.Add_Shown({
    $areaUtil = [System.Windows.Forms.Screen]::FromControl($janela).WorkingArea
    if ($janela.Height -gt $areaUtil.Height - 12) { $janela.Height = $areaUtil.Height - 12 }
    if ($janela.Width -gt $areaUtil.Width - 12) { $janela.Width = $areaUtil.Width - 12 }
    $senha.Focus() | Out-Null
})
$janela.ResumeLayout($false)

try {
    [System.Windows.Forms.Application]::Run($janela)
}
finally {
    $timer.Dispose()
    $logo.Image.Dispose()
    $janela.Dispose()
    $fonteSecao.Dispose()
    $fonteAuxiliar.Dispose()
}
