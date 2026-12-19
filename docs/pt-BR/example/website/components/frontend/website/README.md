<a id="42f64340-0001"></a>

<a id="frontendwebsite"></a>

# Interface do site

A interface do site exibe as páginas Home e Privacy do exemplo de site do Yuruna.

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

<a id="development-certificate"></a>

<a id="42f64340-0003"></a>

## Certificado de desenvolvimento

Um contêiner de software executa o site com o Kestrel.
A imagem do contêiner contém o aplicativo e suas dependências, sem certificado nem senha.
O Kestrel lê o arquivo PFX montado e obtém a senha de uma variável de ambiente.
O repositório, as camadas da imagem e os manifestos de implantação não contêm chave nem senha.

O exemplo procura a senha do PFX nesta ordem.

1. Se `ASPNETCORE_Kestrel__Certificates__Default__Password` tiver um valor, o exemplo o usará.
   Uma senha diferente no arquivo não terá efeito.
2. Se a variável não tiver valor, o exemplo lerá `~/.aspnet/https/aspnetapp.pfx.password` ao lado do PFX.
   O arquivo de senha contém uma linha de texto simples.
   O exemplo ignora os caracteres CR e LF no fim do arquivo.
   Se o arquivo ficar vazio, o exemplo o ignorará.

Se as 2 fontes não tiverem valor, o exemplo abrirá o PFX sem senha.
Isso só é possível para um PFX sem senha.

Nos convidados Ubuntu e Windows, os scripts de `k8s` exportam `aspnetapp.pfx` com uma senha aleatória.
O sistema operacional fornece 32 bytes aleatórios. O script salva os 64 caracteres hexadecimais em `aspnetapp.pfx.password`.
Somente o proprietário pode ler o arquivo. O Ubuntu usa o modo `600`. O Windows restringe a ACL ao usuário atual.

A senha não aparece na linha de comando nem na saída.
Os scripts não têm senha fixa.
Se o PFX do convidado não tiver um arquivo de senha, execute a carga de trabalho `k8s` novamente para substituir o PFX.

Na sua máquina, crie o certificado uma vez com uma senha de sua escolha:

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

Se aparecer "A valid HTTPS certificate is already present" -> execute `dotnet dev-certs https --clean` e tente novamente.

Mantenha a senha na variável em cada shell usado para compilar, implantar ou executar o exemplo.
Ou salve a senha no arquivo uma vez. Depois, deixe a variável sem definir.

```powershell
Set-Content -LiteralPath $HOME/.aspnet/https/aspnetapp.pfx.password -Value $env:ASPNETCORE_Kestrel__Certificates__Default__Password
```

O comando `dotnet dev-certs` só grava a chave privada com `-p`.
Um certificado público sem essa chave não pode fornecer HTTPS.
Você também pode usar um PFX de outra ferramenta.
Para um PFX sem senha, a variável e o arquivo de senha podem estar vazios ou ausentes.

<a id="where-the-certificate-goes"></a>

<a id="42f64340-0004"></a>

### Destino do certificado

| Execução | Certificado | Senha |
| --- | --- | --- |
| `Start-WebsiteFrontendContainer.ps1`, `docker-run-dev.cmd` | Montagem somente leitura de `~/.aspnet/https` em `/https` | O Docker recebe o nome da variável. Se a variável não tiver valor, o script lerá `aspnetapp.pfx.password`. |
| Cluster, `Deploy-Workload.ps1` | Secret do Kubernetes `website-pod-cert`, montado em `/https` | aleatória a cada implantação, lida por `secretKeyRef` |
| Automação sem certificado de desenvolvimento (`YURUNA_EXAMPLE_SELF_SIGNED_CERT=1`) | o mesmo Secret, contendo um certificado autoassinado descartável | a mesma |

Cada `config/<cloud>/workloads.yml` executa
[Set-TlsCertificateSecret.ps1](../../../../../../../example/website/components/frontend/website/Set-TlsCertificateSecret.ps1) imediatamente antes de instalar o chart.
O comando `helm upgrade --install --atomic` espera pelo pod.
O pod não pode iniciar sem seu Secret.

O script abre o PFX com a senha do ambiente ou do arquivo adjacente.
Na implantação automática, também pode emitir um certificado temporário.
O script cria na memória uma senha com 256 bits aleatórios.
Exporta o certificado com essa senha e envia o Secret para `kubectl create` pela entrada padrão.

- O script mantém a nova senha fora das variáveis de carga de trabalho, arquivos e argumentos de comandos.
  O mecanismo de implantação copia variáveis para `values.yaml`, o ambiente e os logs de depuração.
  Também exibe comandos que falharam. Uma lista de processos pode mostrar os argumentos.
- A operação `create` impede que os dados do Secret apareçam na anotação `last-applied-configuration`.
- Cada implantação exclui o namespace e o cria novamente. O Secret e a senha duram uma implantação.
  Apenas o script usa a senha original para abrir seu arquivo. O cluster nunca recebe essa senha.
- O pod monta apenas `aspnetapp.pfx` com modo `0440`. Recebe a senha de uma variável de ambiente.
  O aplicativo é executado como root e pode ler o arquivo.
  A configuração `fsGroup: 1654` também permite a leitura pelo usuário sem privilégios de root da imagem base .NET.
- O arquivo `.dockerignore` exclui `*.pfx`, `*.p12`, `*.pem` e `*.key` de todas as etapas de compilação.

O script `Assert-DevelopmentTlsCertificate.ps1` abre o certificado e procura a chave privada.
Se o certificado não existir ou a senha for desconhecida, a automação poderá definir `YURUNA_EXAMPLE_SELF_SIGNED_CERT=1`.
As cargas de trabalho do Ubuntu usam essa configuração. O certificado temporário é válido por 30 dias.

<a id="checking-an-image-and-a-deployment"></a>

<a id="42f64340-0005"></a>

### Verificação de uma imagem e de uma implantação

A imagem não deve conter chave nem senha. Após `Publish-Component.ps1 website localhost`
(ou o script de carga de trabalho), com `IMAGE=localhost:5000/website/website:latest`:

```bash
# No layer instruction names key material: expect no output.
docker history --no-trunc --format '{{.CreatedBy}}' "$IMAGE" | grep -i -E 'pfx|p12|\.pem|\.key'
# The application folder: expect no .pfx, .p12, .pem, or .key file.
docker run --rm --entrypoint ls "$IMAGE" -la /app
# Nothing key-shaped anywhere outside the CA bundle: expect no output.
docker run --rm --entrypoint sh "$IMAGE" -c "find / -xdev -type f \( -name '*.pfx' -o -name '*.p12' -o -name '*.key' -o -name '*.pem' \) -not -path '/etc/ssl/*' -not -path '/usr/share/ca-certificates/*' 2>/dev/null"
# No password variable is baked in: expect no ASPNETCORE_Kestrel entry.
docker image inspect --format '{{json .Config.Env}}' "$IMAGE"
```

O HTTPS deve continuar sendo servido a partir do Secret (use `-n text-to-sql` para o outro exemplo):

```bash
kubectl wait --for=condition=available deployment/website -n website --timeout=240s
kubectl get secret website-pod-cert -n website -o jsonpath='{.data}'     # keys: aspnetapp.pfx, password
kubectl get deployment website -n website -o jsonpath='{.spec.template.spec.containers[0].env}'   # secretKeyRef, no literal value
kubectl exec -n website deploy/website -- ls -lL /https                  # only aspnetapp.pfx, mode -r--r-----
kubectl port-forward -n website svc/website 8443:443 &
curl -ksS -o /dev/null -w '%{http_code}\n' https://localhost:8443/       # 200
echo | openssl s_client -connect localhost:8443 2>/dev/null | openssl x509 -noout -subject -dates
curl -ksS -o /dev/null -w '%{http_code}\n' http://localhost/             # 200 through the ingress, as test-localhost.sh checks
```

A sonda de prontidão envia uma solicitação HTTPS à porta 443.
O resultado só é satisfatório se o Kestrel abrir o PFX com a senha do Secret.
As implantações do Helm do site e do Text-to-SQL e o pod independente do site usam a mesma sonda.
Ela começa após 5 segundos e é executada a cada 5 segundos. O limite é de 12 falhas.

A sonda TCP de atividade começa após 60 segundos.
Se o processo não aceitar conexões, 6 falhas com intervalos de 10 segundos causarão uma reinicialização.
Essa sonda não envia solicitações ao banco de dados nem a um serviço externo de modelos.

O pod independente usa os mesmos limites de CPU, memória e armazenamento temporário da implantação do site.
O Text-to-SQL tem outro limite de memória.
Os 2 ingresses desativam o redirecionamento de HTTP para HTTPS.
O teste HTTP recebe o status 200 diretamente. O tráfego para a aplicação usa HTTPS.

<a id="regenerating-and-modifying-the-website-project"></a>

<a id="42f64340-0006"></a>

## Regeneração e modificação do projeto do site

- Projeto criado com [Tutorial: introdução ao ASP.NET Core](https://learn.microsoft.com/en-us/aspnet/core/getting-started/?view=aspnetcore-10.0):
  - Em `components/frontend`: `dotnet new webapp -o website`
  - Adicione `**/wwwroot/lib/*` a `.gitignore`.
- Coloque em um contêiner conforme [Execução de imagens de contêiner pré-compiladas com HTTPS](https://learn.microsoft.com/en-us/aspnet/core/security/docker-https?view=aspnetcore-10.0):
  - Se `Microsoft.VisualStudio.Azure.Containers.Tools.Targets` estiver ausente: `dotnet add package Microsoft.VisualStudio.Azure.Containers.Tools.Targets --version 1.23.0`.
  - Clique com o botão direito no projeto -> `Add -> Docker Support...` (requer o [Visual Studio](https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/docker/visual-studio-tools-for-docker?view=aspnetcore-10.0)).
- Teste com `IIS Express` e depois com a versão `Docker`:
  - "Volume sharing is not enabled" -> Docker Desktop -> Settings -> Resources -> File Sharing -> adicione `C:\` -> Apply & Restart.
  - Tanto a compilação Linux quanto o depurador do Visual Studio usam `Dockerfile`.

<a id="running-the-docker-image-locally"></a>

<a id="42f64340-0007"></a>

## Execução local da imagem Docker

<a id="42f64340-0008"></a>

### Docker

- Para executar `website:dev` com o nome `website`, inicie a compilação Docker no depurador do Visual Studio.
  Se o contêiner continuar em execução após a parada do depurador, pare o contêiner.
- Ou execute [Start-WebsiteFrontendContainer.ps1](../../../../../../../example/website/components/frontend/website/Start-WebsiteFrontendContainer.ps1).
  Ele compila `yrn42website-prefix/website:latest` e executa o contêiner como `yrn42website-prefix-example-website`.
  O script monta `~/.aspnet/https` somente para leitura.
  Se não conseguir abrir o certificado, para antes da compilação.
  O script [docker-run-dev.cmd](../../../../../../../example/website/components/frontend/website/docker-run-dev.cmd) faz as mesmas operações sem essa verificação inicial.
  Abra `http://localhost:8000/` ou `https://localhost:8001/`.

  Se `ASPNETCORE_Kestrel__Certificates__Default__Password` não tiver valor, cada script lerá `~/.aspnet/https/aspnetapp.pfx.password` para essa execução.
  O Docker recebe o nome da variável. O script não exibe a senha.
  Cada script compila no próprio diretório e para se a compilação falhar.
  Se o contêiner falhar, o script retornará um erro ao shell.

- Ou compile a imagem com `Publish-Component.ps1 website localhost`.
  Depois, execute o contêiner de forma interativa.
  O comando passa ao Docker apenas o nome da variável de senha.

  ```
  docker run --rm -it -p 8000:80 -p 8001:443 --name "test-website" \
    -e ASPNETCORE_URLS="https://+;http://+" -e ASPNETCORE_HTTPS_PORT=8001 \
    -e ASPNETCORE_Kestrel__Certificates__Default__Password \
    -e ASPNETCORE_Kestrel__Certificates__Default__Path=/https/aspnetapp.pfx \
    -v "$HOME/.aspnet/https:/https:ro" \
    localhost:5000/website/website:latest
  ```

<a id="kubernetes-docker-desktop-cluster"></a>

<a id="42f64340-0009"></a>

### Kubernetes (cluster docker-desktop)

```bash
# After Publish-Component.ps1 website localhost
pwsh ./Set-TlsCertificateSecret.ps1 -Namespace default -SecretName website-pod-cert
kubectl apply -f website-pod.yaml
kubectl apply -f website-service.yaml
kubectl port-forward services/website-service 8000:80 8001:443 -n default
# Open http://localhost:8000/
kubectl delete svc website-service
kubectl delete pod website-pod
kubectl delete secret website-pod-cert
```

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [Website example](../../../../../../../example/website/README.md) - [yuruna-project](../../../../../../../README.md) - [Yuruna](https://yuruna.com)
