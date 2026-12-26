<a id="42f64340-0001"></a>

<a id="frontendwebsite"></a>

# Interface do site

A interface do site exibe as páginas Home e Privacy do exemplo de site do Yuruna.
Abra o PowerShell em `example/website/components/frontend/website`.

<a id="client-side-libraries-libman"></a>

<a id="42f64340-0002"></a>

## Bibliotecas do lado do cliente (LibMan)

O Git ignora `wwwroot/lib/*`. A compilação restaura as bibliotecas de `libman.json`.
O Dockerfile instala `Microsoft.Web.LibraryManager.Cli` e executa `libman restore` antes de `dotnet publish --no-restore`.
Para usar `dotnet run` localmente fora do Docker, execute estes comandos uma vez.

```powershell
dotnet tool install -g Microsoft.Web.LibraryManager.Cli
libman restore
```

Para executar sem um contêiner, use `dotnet run`.

<a id="development-certificate"></a>

<a id="42f64340-0003"></a>

## Certificado de desenvolvimento

Para HTTPS, prepare o [certificado e a senha](read.more.md#certificate).

<a id="where-the-certificate-goes"></a>

<a id="42f64340-0004"></a>

### Destino do certificado

[Montagens e Secrets do Kubernetes](read.more.md#mounts)

<a id="checking-an-image-and-a-deployment"></a>

<a id="42f64340-0005"></a>

### Verificação de uma imagem e de uma implantação

[Testes da imagem, do HTTPS e das sondas](read.more.md#tests)

<a id="regenerating-and-modifying-the-website-project"></a>

<a id="42f64340-0006"></a>

## Regeneração e modificação do projeto do site

[Procedimento no Visual Studio](read.more.md#visual-studio)

<a id="running-the-docker-image-locally"></a>

<a id="42f64340-0007"></a>

## Execução local da imagem Docker

Use o Docker ou o Kubernetes.

<a id="42f64340-0008"></a>

### Docker

Execute `pwsh ./Start-WebsiteFrontendContainer.ps1`.
Abra <http://localhost:8000/> ou <https://localhost:8001/>.
Veja as [outras opções do Docker](read.more.md#docker-options).

<a id="kubernetes-docker-desktop-cluster"></a>

<a id="42f64340-0009"></a>

### Kubernetes (cluster docker-desktop)

[Publique a imagem](../../../README.md#42916cfc-0002). Em seguida, [inicie o pod e o serviço](read.more.md#pod).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [Exemplo de site](../../../../../../../example/website/README.md) - [yuruna-project](../../../../../../../README.md) - [Yuruna](https://yuruna.com)
