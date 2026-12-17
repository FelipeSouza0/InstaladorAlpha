# Forca o uso do TLS 1.2 nos downloads realizados pelo instalador
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

Clear-Host
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "        INSTALADOR AUTOMATICO - A7 PHARMA         " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""

# ----------------------------------------------------------------
# 0. VERIFICACAO DE ADMINISTRADOR
# ----------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    Write-Host "[-] ERRO: O PowerShell NAO esta executando como Administrador!" -ForegroundColor Red
    Write-Host "[!] Feche esta janela, clique com o botao direito no PowerShell e escolha 'Executar como Administrador'." -ForegroundColor Yellow
    Write-Host ""
    Start-Sleep -Seconds 5
    exit
}

# ----------------------------------------------------------------
# FUNCAO INTERNA DE SEGURANCA
# ----------------------------------------------------------------
function Get-DecodedString ($b64) {
    return [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($b64))
}

# ----------------------------------------------------------------
# 1. CONTROLE DE ACESSO POR SENHA
# ----------------------------------------------------------------
$senhaOculta = "c3VwZXJ0dXg="
$senhaCorreta = Get-DecodedString $senhaOculta

# A senha digitada sera exibida com asteriscos
$senhaSegura = Read-Host "Por favor, digite a senha de autorizacao" -AsSecureString
$ponteiroSenha = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($senhaSegura)
$senhaDigitada = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ponteiroSenha)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ponteiroSenha)

if ($senhaDigitada -cne $senhaCorreta) {
    Write-Host ""
    Write-Host "[-] ACESSO NEGADO: Senha incorreta!" -ForegroundColor Red
    Write-Host "[!] A instalacao foi cancelada pelo sistema." -ForegroundColor Yellow
    Start-Sleep -Seconds 3
    exit
}

Write-Host ""
Write-Host "[+] Senha aceita com sucesso!" -ForegroundColor Green
Write-Host "[+] Iniciando a preparacao do ambiente..." -ForegroundColor Cyan

# Cria uma pasta temporaria no disco C:
$tempDir = "C:\TempInstaladores"
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

# ----------------------------------------------------------------
# 2. LINKS DE DOWNLOAD DIRETO (OFUSCADOS EM BASE64)
# ----------------------------------------------------------------
$urlA7PDV = Get-DecodedString "aHR0cHM6Ly93d3cuZHJvcGJveC5jb20vc2NsL2ZpLzRhbzRpazR3aWZ1enk0Z3lmYmM5Yy9BN1BoYXJtYS1QRFYtMy4xMDQuMTEuMC5leGU/cmxrZXk9enV1Mzk4cjIxbXZ6amxlOTl1cGlseTRwaiZzdD1iZ252eDl5NSZkbD0x"

$urlA7Retag = Get-DecodedString "aHR0cHM6Ly9kb3dubG9hZC5hNy5uZXQuYnIvYXJxdWl2b3MvSW5zdGFsYWRvcl9BN1BoYXJtYS5leGU="

$urlNotepad = Get-DecodedString "aHR0cHM6Ly93d3cuZHJvcGJveC5jb20vc2NsL2ZpL3dvdm5jZHZiMnA4cnA5Mmw2anVkMC9ucHAuOC45LjYuMi5JbnN0YWxsZXIueDY0LmV4ZT9ybGtleT1zdjR1ejFoMmt0MWthcTlhcWY4enN1dHpjJnN0PXVpZDV3MHUwJmRsPTE="

# ----------------------------------------------------------------
# 3. BAIXANDO OS ARQUIVOS
# ----------------------------------------------------------------
Write-Host ""
Write-Host "=> Baixando instaladores..." -ForegroundColor Yellow
Write-Host "[i] A barra de progresso foi desativada propositalmente para evitar lentidao." -ForegroundColor Gray
Write-Host ""

$webClient = New-Object System.Net.WebClient

Write-Host " -> Baixando A7 PDV (Aguarde alguns segundos)..." -ForegroundColor Cyan
$webClient.DownloadFile($urlA7PDV, "$tempDir\a7pdv.exe")

Write-Host " -> Baixando A7 Retaguarda (Aguarde alguns segundos)..." -ForegroundColor Cyan
$webClient.DownloadFile($urlA7Retag, "$tempDir\a7retag.exe")

Write-Host " -> Baixando Notepad++..." -ForegroundColor Cyan
$webClient.DownloadFile($urlNotepad, "$tempDir\npp.exe")

$webClient.Dispose()

# ----------------------------------------------------------------
# 4. EXECUTANDO AS INSTALACOES
# ----------------------------------------------------------------
Write-Host ""
Write-Host "=> Instalando A7 PDV" -ForegroundColor Yellow

$argumentosA7 = "-q"

Start-Process -FilePath "$tempDir\a7pdv.exe" -ArgumentList $argumentosA7 -Wait -NoNewWindow

Write-Host "=> Instalando A7 Retaguarda" -ForegroundColor Yellow

Start-Process -FilePath "$tempDir\a7retag.exe" -ArgumentList $argumentosA7 -Wait -NoNewWindow

Write-Host "=> Instalando Notepad++" -ForegroundColor Yellow

Start-Process -FilePath "$tempDir\npp.exe" -ArgumentList "/S" -Wait -NoNewWindow

# ----------------------------------------------------------------
# 5. CONFIGURANDO OS ARQUIVOS .JVMARGS
# ----------------------------------------------------------------
Write-Host ""
Write-Host "=> Configurando os arquivos .jvmargs..." -ForegroundColor Yellow

$argumentosJvm = @(
    "-DdesabilitaAlertaLogsDeEventosNaoLidos"
    "-DdesabilitaAlertaNFCeRejeitada"
    "-DdesabilitaAlertaSincronizacaoParada"
)

$arquivosJvmArgs = Get-ChildItem -Path "C:\Alpha7" -Filter "*.jvmargs" -Recurse -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer }

if ($arquivosJvmArgs) {
    foreach ($arquivoJvmArgs in $arquivosJvmArgs) {
        $conteudoJvmArgs = @(Get-Content -LiteralPath $arquivoJvmArgs.FullName -ErrorAction SilentlyContinue)

        $argumentosFaltantes = @(
            $argumentosJvm | Where-Object {
                $argumentoVerificado = $_
                -not ($conteudoJvmArgs | Where-Object { $_.Trim() -eq $argumentoVerificado })
            }
        )

        if ($argumentosFaltantes.Count -gt 0) {
            # Garante que o primeiro argumento novo comece em uma nova linha
            $conteudoBrutoJvmArgs = [System.IO.File]::ReadAllText($arquivoJvmArgs.FullName)

            if ($conteudoBrutoJvmArgs.Length -gt 0 -and
                -not $conteudoBrutoJvmArgs.EndsWith("`r`n") -and
                -not $conteudoBrutoJvmArgs.EndsWith("`n")) {
                [System.IO.File]::AppendAllText($arquivoJvmArgs.FullName, [Environment]::NewLine)
            }

            foreach ($argumentoJvm in $argumentosFaltantes) {
                Add-Content -LiteralPath $arquivoJvmArgs.FullName -Value $argumentoJvm
            }
        }

        Write-Host "[+] Arquivo configurado: $($arquivoJvmArgs.FullName)" -ForegroundColor Green
    }
}
else {
    Write-Host "[!] Nenhum arquivo .jvmargs foi encontrado em C:\Alpha7." -ForegroundColor Yellow
}

# ----------------------------------------------------------------
# 6. CONFIGURANDO O ARQUIVO PDV.PROPERTIES
# ----------------------------------------------------------------
Write-Host ""
Write-Host "==================================================" -ForegroundColor Cyan

$desejaConfigurar = Read-Host "Deseja configurar o arquivo pdv.properties neste momento? (S/N)"

if ($desejaConfigurar -match "^[sS]$") {
    Write-Host ""
    Write-Host "=> Iniciando configuracao do PDV..." -ForegroundColor Cyan

    $ipDigitado = Read-Host "Digite APENAS o IP do Servidor (ex: 192.168.0.10)"
    $caixaDigitado = Read-Host "Digite o Numero do Caixa (ex: 1,2,3)"
    $ipImpressora = Read-Host "Digite o IP do comp. da impressora (ex: localhost)"
    $compImpressora = Read-Host "Digite o Compartilhamento da impressora (ex: epson)"

    $caminhoProperties = "C:\Alpha7\A7Pharma-PDV\pdv.properties"

    if (Test-Path $caminhoProperties) {
        Write-Host "Injetando informacoes e descomentando campos especificos..." -ForegroundColor Yellow

        $conteudo = Get-Content $caminhoProperties

        # Altera o endereco do servidor e numero do caixa
        $conteudo = $conteudo -replace "^servidor\.webServicesURL=.*", "servidor.webServicesURL=http://${ipDigitado}:8080/chinchila-chinchila-ejb-core/PDVWebServices?wsdl"
        $conteudo = $conteudo -replace "^servidor\.numeroCaixa=.*", "servidor.numeroCaixa=$caixaDigitado"

        # Descomenta as configuracoes da NFC-e e impressora Epson
        $conteudo = $conteudo -replace "^#\s*pdv\.tipoDocumentoFiscal=NFCE", "pdv.tipoDocumentoFiscal=NFCE"
        $conteudo = $conteudo -replace "^#\s*impressora\.modelo=epson", "impressora.modelo=epson"

        # Configura o endereco da impressora
        $conteudo = $conteudo -replace "^#\s*impressora\.endereco=.*ENDERECO_IP_MAQUINA.*", "impressora.endereco=\\\\${ipImpressora}\\${compImpressora}"

        Set-Content -Path $caminhoProperties -Value $conteudo

        Write-Host "[+] Arquivo pdv.properties configurado com precisao!" -ForegroundColor Green
    }
    else {
        Write-Host "[-] ERRO: Arquivo pdv.properties nao encontrado no caminho: $caminhoProperties" -ForegroundColor Red
    }
}
else {
    Write-Host ""
    Write-Host "[i] Configuracao ignorada. O arquivo pdv.properties foi mantido no padrao." -ForegroundColor Gray
}

# ----------------------------------------------------------------
# 7. CRIANDO ATALHOS NA AREA DE TRABALHO
# ----------------------------------------------------------------
Write-Host ""
Write-Host "=> Criando atalhos na Area de Trabalho..." -ForegroundColor Yellow

$desktop = [Environment]::GetFolderPath("Desktop")
$pastaIcones = "C:\ProgramData\A7Pharma\Icones"

New-Item -ItemType Directory -Force -Path $pastaIcones | Out-Null

$suporteIco = "$pastaIcones\Suporte_48.ico"
$kbIco = "$pastaIcones\BaseConhecimento_48.ico"
$aprendaIco = "$pastaIcones\Aprenda7.ico"

# Icones incorporados em Base64 para preservar a transparencia
$suporteIconeBase64 = "AAABAAEAMDAAAAAAIABPEAAAFgAAAIlQTkcNChoKAAAADUlIRFIAAAAwAAAAMAgGAAAAVwL5hwAAAYRpQ0NQSUNDIFByb2ZpbGUAAHicfZE9SMNAHMVfU6VFKlLsoOKQoTq1i4o4lioWwUJpK7TqYHLpFzRpSFJcHAXXgoMfi1UHF2ddHVwFQfADxF1wUnSREv+XFlrEeHDcj3f3HnfvAKFZZarZFwNUzTLSibiYy6+Kvlf4MYogIghKzNSTmcUsXMfXPTx8vYvyLPdzf45BpWAywCMSx5huWMQbxLObls55nzjEypJCfE4cMeiCxI9cl9v8xrnksMAzQ0Y2PU8cIhZLPSz3MCsbKvEMcVhRNcoXcm1WOG9xVqt11rknf2GgoK1kuE5zHAksIYkURMioo4IqLERp1Ugxkab9uIt/zPGnyCWTqwJGjgXUoEJy/OB/8Ltbszg91U4KxIH+F9v+mAB8u0CrYdvfx7bdOgG8z8CV1vXXmsDcJ+mNrhY+Aoa2gYvrribvAZc7wMiTLhmSI3lpCsUi8H5G35QHhm+BgbV2b519nD4AWepq+QY4OAQmS5S97vJuf29v/57p9PcD1ehyztaZgkAAAA6GSURBVHicrZp7lF1Vfcc/v733OfcxzySGJCQEJIAkQRIgBIJBiCB0UVpFO4NordYuwaqUAgWBsjoMLLRAtVUXXVq6QGCJmilUizxaeQgCJSAJhSYQQEh4hrxn7jzuvefs/esf587k3nkL/a111j1zzj57f7+//dvf336M8PtaR4elZ4lCdwBYu3ZtfP2P3lnRV05WJ0lyXAh6uIYwLyitQdUKIEYSEfqMmHesNZudc0+15qPHfnD1R55esWJFklXcZehYKvR0+t8Hjky/aJfJfruDAEef+Z2je/uTc5KqPyMNYbFKJKgSggcNgI5qSRCxgMEYAU3UObspcvbe9tbcT575jws26Kh2/v8IdKy1w55ZdvoNJ/cN+kuSNJwRJEZ9FQ0poF5EQBEEAQRtaEEBRTNmClaMQ2yM0SpxZO9pLeZvePb+Cx4Z3eb7I1Cr6KRP/ONBb+5JvllJwjleBfVlBEkRDGAaYMqo+0Yi9RZQgoIzNocRJRfbOxa0u7995BcXbqm1PU53TouAClwl0B2WnPYPn+sfSL+bBjsrpENBUK3Fw8SgRxOAycmoegVjXFGcCbta8nLRxgcvvS0LqasUZFwSExDIwBvpDotOvu7bQ1VzUZpUEA0pgpuY9CSmgNSzmbBcqmKccznyOf3eq49844IQVGoVjPl4HAIZ+K4uuO2h/I+rIf6Mrw6kImprCN6bNXh+SiKqirdxk8u79M5LP9t+znnnve3H6wkz6kOho8cYc3W47cH8HRUffcYn/YkI7n2BH8bcwGbCl4CICM4n/clQYj99/R17fqZ6lUKnGV24kcBJXZaeTr/oxGv/qaq5s0M6mAgSNbQz4VVzTsPf491P531Wl4hEIR1Iyml01mFrrrsRejwnde0bew1samqzeM11ny9VzG1pOpQIZOBFIRjEj+6w8X0q9Q9l9LidcBTX6tj3ToafBRJbLEStxeRLmx647JZ6ia2Vzkb6qk/duPCNd/qeT702CT7zh4CUHVpI8G3lfYGkw+MyA6STqc8kJvWgdSxFVRAJKgOFEIXc0LwFxSOf6vmrLXR1Cd3dIVOUjk0iPRK2bb/2e4GoRXTII2IQkIqjvPwt+v7sKXxLZRwEE6Gs10ydODdoY9l9vBVUEBOQciyzrj4Nv6epefv20ncF/li7N5nsy1p3fPj060/dXdJf+aTspabxasAMROy85l6qK7fA7iKY0YDrRH50ZCiZqIXapTV4Zpxv67trWG69gZYyrf/yEZrvWUpoqnhn83ZmW3TKc/dd9BAda62jZ6OKQKm/elUIruaDOudapen+xWhTFTWKqNQ1pWMDfuQvBatolKL5FC0kEHtIDJSjWuX1jEex9wZaKuR+cwjN9y5Bm6qICkGht2/w70R4SHs2qgAsO+3bK3eVquvSNAkiY6cFUnF4l6KRHyFQHxH1jjNGMMaAKF4D6lK0mOBnDJIctJvysVupLn4Xyo4xI1xrDgkCscfsKTL7yj/ElPLgQhZVSnBRZObMzB3zzC8vWu8ASuXkiwGHkAS0RkD2VezjKvk4wuAmHZepDwwNJgyVqwjQ0pTDmTyhN497s53cswtovnsp/X+0kb7P/hYSW+eF4RFca9Qq7Tcfj93ZRGipIn5kuIdAZPaWKl8A1su55/6weN//7tiUenMgmgbADHvFGEOpv8yaVYu48eqzUBRTL0PDDGs/1apn995BXt6yk4effIW7H3yRciUhn3eEoIhRNAi2t8CuK35F+bgtMBg3CoEXaCvT9Isjab/5OHxLBQkN4RUQZ6wJvzvltPlHuHVb+1aGIAsJiSJi6gEZgUo15WMnLGL+3DaC1hMY3w5aMJOjj1jA2Wcu5y8/9zZf/Juf8cY7veRih3oFG8AFotdmUT7h1cYQCgLFhGjzHFp/djShKRkNHsAQUlUxB29Yt2uFGaqkH1VxAjJmAZH6QHtrgU98fGmN0NSzCR8U7wPVxLNs8f5cf9kZVKu+Ln8IqkJoGkeSbUAqjvabTkAqFsyEa5qARDJUTj7qqj4cOxJ3dSY1ME3FiB/8+EmclVpSqdOpus8KuYhTVh/KymULUc0GcwjKMR9ewNzZzewtlYmcyTwepSQH7smUZoS5QGuFlptXEb80m9A21Ph+FDhVJfV6rAteD1H1ZKrfmPCNEQaHEr5/6xOIQAhK6gPBK0F1xKsiQpp49vvR4zx7z18zb79WQtBs6VirZ4RwxZHOLZEs2gkVl+WVkIHPrfsgzfcsyeJ+GPz4Mw+jGgg+HOZQnaOqyATh4ZylkI+oVBKaizHtrQWam2IiZwmqIw14H4gjOwJWa3OLbTtK7OkbwlmDimIqlv7jt6CtZejLZeBij9nZTPvNx6EuNOKdKGrVE5Q5LiitNf0dU1RE2NM7yFFL5vMnZ3yYVUcdyIJ5bTQXcziXhdSwAgZV4siSz0UjjgN4fvM2Sv1VZs0o4hMlnTXI4CkvQdnuS2ZRoO2W47DbWwjNNdWZeBkKIKqKqrS5oNjxnG9EKA1UuOwra7j0K2uIIzu20CQ2XOWTG17PbqxiemNKZz2Hn9cLffnseWuZ4j1HUHz8YEJLeZ/qTKEXWUjjnEiWAOvNGsOe3iG+8qfHceX5p6IKaRpwzrB77yAbX9pGaaDSUFmSeFYuX8jc2a2oKtYavA/89rk3yOUtOmipHryLgTM2ZdoPUEhwL+9H2x3HEIpVxhOTyXpCBJwRhrxKQUaSiZCkng/MLHLJuScTguJDIHKWex9+gQuvuZtdewfxvlHi0jTwxJ1fY+7sVrxXnBNe2bqTl7fuIp9zaBl6P/80WqzCQJxJZtXSftMqpOwIhVGaPwx8AvCqgrEMGUF21vKXQqYYQ+WEIw+fx5wPtGTzm1p+++fbn+ClTW+TpoHUZ1dQpTRQ5UOLZrPksDkNvbluw+v0Dg4RDxbpP3Mj1WNez8Cj0FSl5acriF+cgxbHSViTh5CKGERkhzNWthLMAQSvSKaM3isz24uoZrnA1pTlmov/gCM+NDebFgxP82tSe+yRC7DGZPJaU8DHN7yGHcxROfZdSmevz8Ar0Fol98TBNN+zBG0pZzlglOOnMEWMWBNedc6YZ6vGrNaQSZGqkostL722I4sxa/BBIQSOWjqfo5bOn7DW1IcRBOVKwob/2UY8Q9n95cfQyMNgBLkU+24L7TcfD27sxts0wIOiYgzG6AYT5+yjQmB41yGoUihEbHp5Oxdfezc7dw9gjWDtxOvhYXPW4JzBWcMb7+5hy8slKueuJ/ngjgy8zdYIbf+6CrurCc358Qfu1GZEArGzj7q5s2Y82lfatgcxMyAoICEoTcWYm36yjnsffpFli+dxwLx2mgrxlC4KQbGxsHl9L6VTX6By6uYsYQE0V2i+czmFpw7M1tf+PYFXjBUh3blozn6PCcAHT7z2rkoafVLTsq/febPWUKmmlMsJqc/2ZqeoOvPyYIwcvpfydQ8SxGfz/qYq8YtzmXXN6dmM9L2akoor2JxNel577IqzHUA+jm5NvJyVovVTNbzP5DPX4qa3rSWAN+islB2XPEWIqzAUQ+yRgRxtN52AeJONh7HT5OkyECNIUz66DbLltXSuPug+q5XfiYkMSoN7VLM8MCybU11+0LDzzx+nsnBHLWEp5FLabl9JvGVmtjYOU4+nCSxgImOksvn8jtb/AhXDSV22u7uzWizkvmVsJDomL0/TLzZgSjlKn3yO8kdfgVIum+u0VCj8+lCKDxxKGJHM99QEqqrWRlLMx98877zzEk66yhoe6fbQZTpPXHGrpfycmJwlm19P34xiS3mGVrxO6ZxnoL82Vcin2Ddn0HbryvejODX0eDE5a6W6/uzVA3dAl+GRbm8ApWOTdHevSdtamr5uLWi2+TM9N4kilYhk/172fvUxCGQhYgAV2m86AdOXh8hP3/Fjy6kiai06c0bx693d3Skdm4RsEQP09Hg61trn//Oi3+SicL2NCk7RdHqNCWo9e899gjBjIFukKNBapvnflpN7dj6hqdqQbSetTht/s3tNbVR0hZjrNvzywv/ONuN6PNTvTvd0BjrW2m997fIrYlP9tZhCpGEUiTG74opUHMnCPVSXvQVDUebpDwyQf/QQWu5ahjZXGhVnHIAjz+v2yaT2TIOmxhai2FQevvar37iy7tiJRgKg9GzUzk4JCw+Y1ZFz/kVxeYfWkRizdSho7HHvtJJ7eiG4gClHNN21nBk3npiRkVGbcBNN90fPPDMGqbi8i5zfvPCAWZ2dnRJYsrEhvMf2a1eXobs7rPnUDQe+ut0/UE3lEEI5of6cYHTbPlsupvv3IgM53LstmVwaZUSU6zd0J7PhLXnVRGw+ip2+fPB+zR9/+K6vbx3GNpr3WKtt+H6s49vzX92W/HuSumN9OjjlMZNUHWoCGvuxc/vpklBVRbxxRRe79OmD50ZnPdRz8VvZAXvPGHUcP6P0dHo6OuxDPRe/tXqlXVOI/W0uKjjFCkrK6NEwHNe5JFuU++GF/XgsJ4NOqmLFRkWXj9LbV6+0ayYDP3l1MBJOAiw+5YYvlIbSv/e4uSEpI2jKVAd/Yzw/XhJTRcUrOOMKWOPfbSnYy1944JJbtA7DRE1MZ+0g2eFajz/9c9+Z97u3kssr1fAXgagY0gpo6jM5YvgAbtQwHdMN2QGYalBURJwVl8OSlPO56OYD5+SufeCn578NHRbWhklOUKZLoGZ151KrP/n9w7b3Vs4tV6tnB3ULgppMrEJK9n8SjHe6LtnGngjiEOMwAkLyTj5ya2fOaPrhup9/7YXRbU1lv2duV6GjxwxX/qVLft7y22dfPXmwmpxeSfwq1XCIqrQi+87CtRY/WUMeNPRba15z1j5ZKMT3HzKXh35x64V7s9JrLXRM6fX3QaBmXV2GX2N4pHskRxgDqz79w4X9A+VFlUp1Yer9HGdcC6KS+lCKjNmZy0WvtzQXX3l07Ze3itRtJp/U5TiZMFmsT2T/B83RHxDkwSzmAAAAAElFTkSuQmCC"
$kbIconeBase64 = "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"
$aprendaIconeBase64 = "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"

[System.IO.File]::WriteAllBytes(
    $suporteIco,
    [System.Convert]::FromBase64String($suporteIconeBase64)
)

[System.IO.File]::WriteAllBytes(
    $kbIco,
    [System.Convert]::FromBase64String($kbIconeBase64)
)

[System.IO.File]::WriteAllBytes(
    $aprendaIco,
    [System.Convert]::FromBase64String($aprendaIconeBase64)
)

$atalhos = @(
    @{
        Nome = "Alpha7 Suporte"
        Url = "https://chat.a7.net.br/"
        Icone = $suporteIco
    },
    @{
        Nome = "Base de Conhecimento"
        Url = "https://kb.a7.net.br/P%C3%A1gina_principal"
        Icone = $kbIco
    },
    @{
        Nome = "Aprenda7"
        Url = "https://aprenda.a7.net.br/login/index.php"
        Icone = $aprendaIco
    }
)

foreach ($atalho in $atalhos) {
    $caminhoAtalho = "$desktop\$($atalho.Nome).url"

    # Remove o atalho antigo para evitar o cache anterior
    if (Test-Path $caminhoAtalho) {
        Remove-Item $caminhoAtalho -Force
    }

    $conteudoAtalho = @"
[InternetShortcut]
URL=$($atalho.Url)
IconFile=$($atalho.Icone)
IconIndex=0
"@

    Set-Content `
        -Path $caminhoAtalho `
        -Value $conteudoAtalho `
        -Encoding ASCII

    Write-Host "[+] Atalho criado: $($atalho.Nome)" -ForegroundColor Green
}

# Limpa e atualiza o cache de icones do Windows
Start-Process `
    -FilePath "$env:SystemRoot\System32\ie4uinit.exe" `
    -ArgumentList "-ClearIconCache" `
    -WindowStyle Hidden `
    -Wait `
    -ErrorAction SilentlyContinue

Start-Process `
    -FilePath "$env:SystemRoot\System32\ie4uinit.exe" `
    -ArgumentList "-show" `
    -WindowStyle Hidden `
    -ErrorAction SilentlyContinue

# ----------------------------------------------------------------
# 8. LIMPEZA DOS ARQUIVOS TEMPORARIOS
# ----------------------------------------------------------------
Write-Host ""
Write-Host "=> Finalizando e limpando arquivos temporarios..." -ForegroundColor Gray

Remove-Item -Path $tempDir -Recurse -Force

Write-Host ""
Write-Host "==================================================" -ForegroundColor Green
Write-Host "     [OK] TODOS OS PROGRAMAS FORAM INSTALADOS!    " -ForegroundColor Green
Write-Host "==================================================" -ForegroundColor Green
Write-Host ""
