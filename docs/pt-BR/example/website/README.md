<a id="42916cfc-0001"></a>

<a id="exemplo-de-site-yuruna"></a>

# Exemplo de site do Yuruna

Um contêiner de software executa o site .NET no Kubernetes.
A imagem do contêiner contém o aplicativo em C# e suas dependências.

<a id="42916cfc-0002"></a>

## Implantação

1. Procure `TO-SET` em `config/<cloud>/*.yml`.
2. Use a seção [Nuvem](#nuvem) para definir os valores necessários.
3. Leia a seção Connectivity em [Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).
4. No `pwsh`, defina `$website` com o caminho completo do diretório `example/website/`.
5. Acesse o diretório `framework/automation/` no checkout do Yuruna.
6. Execute os comandos na ordem indicada.

```shell
./Deploy-Resource.ps1  $website localhost
./Publish-Component.ps1 $website localhost
./Deploy-Workload.ps1  $website localhost
```

Veja [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
para o modelo de três fases e os pontos de entrada da CLI.

<a id="42916cfc-0003"></a>

## O que este projeto contém

- **Recursos** -- um cluster Kubernetes, um registro de contêineres, um
  IP público. O OpenTofu gera `${env:registryName}.registryLocation`,
  `${env:contextName}.frontendIP`, `${env:contextName}.hostname`.
- **Componentes** -- uma imagem Docker do site .NET C# e o NGINX Ingress
  Controller ([chart do Helm](https://kubernetes.github.io/ingress-nginx/deploy/#using-helm)).
- **Cargas de trabalho** -- a interface do site e o ingress NGINX. O Secret TLS
  do ingress do site (`website-tls-secret`) protege o tráfego até o ingress.
  O Secret TLS do pod do site (`website-pod-cert`) fornece o certificado para
  a aplicação dentro do pod.

<a id="42916cfc-0004"></a>

## Validação

- Abra o endpoint exibido após a publicação das cargas de trabalho.
- `kubectl get services --all-namespaces`
- `kubectl get events --all-namespaces`

Os scripts de certificado e de preparação das imagens usam `Example.Build.psm1`,
incluído ao lado do Dockerfile para manter este contexto de compilação independente.
Edite a fonte canônica em [`tools/Example.Build.psm1`](../../../../tools/Example.Build.psm1)
e execute `pwsh tools/Sync-ExampleBuildModule.ps1` na raiz do repositório.
Use `-Check` para detectar divergências e `pwsh tools/Invoke-ExampleBuildTest.ps1` para
executar testes isolados dos auxiliares, sem acessar o Docker nem um registro.

<a id="42916cfc-0005"></a>

## Nuvem

Antes do `Deploy-Workload.ps1`, confirme se a entrada DNS `yrn42website-domain`
(por exemplo, `www.yrn42.com`) aponta para o `frontendIP` gerado pelo
`Deploy-Resource.ps1`. Alternativas:

- `curl -v http://{frontendIP} -H 'Host: {yrn42website-domain}'`
- Uma entrada temporária em `/etc/hosts`.

<a id="42916cfc-0006"></a>

### Azure

- Escolha um nome de registro globalmente único -- faça ping em
  `yourname.azurecr.io` para confirmar que está livre -- e então substitua
  `localhost` por `azure`.
- Se o `EXTERNAL-IP` em `nginx-ingress` nunca aparecer e os eventos
  mencionarem `Error syncing load balancer: failed to ensure load balancer:
  ensurePublicIPExists ...`, verifique se `azure-dns-label-name` na
  implantação do Helm corresponde ao rótulo `frontendIP` (nome do cluster).
- Se você executar `workloads` novamente, o Azure poderá remover o endereço IP. Bloqueie o recurso
  conforme descrito [nesta questão](https://stackoverflow.com/questions/66435282/how-to-make-azure-not-delete-public-ip-when-deleting-service-ingress-controlle).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.18

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
