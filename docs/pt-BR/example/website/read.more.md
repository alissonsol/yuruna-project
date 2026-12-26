# Configuração do site

[Implantação](README.md)

Veja [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
para o modelo de três fases e os pontos de entrada da CLI.

<a id="project"></a>

## O que este projeto contém

- **Recursos** -- um cluster Kubernetes, um registro de contêineres, um
  IP público. O OpenTofu gera `${env:registry_name}.registry_location`,
  `${env:context_name}.frontend_ip`, `${env:context_name}.hostname`.
- **Componentes** -- uma imagem Docker do site .NET C# e o F5 NGINX Ingress
  Controller ([chart do Helm](https://docs.f5.com/nginx-ingress-controller/install/helm/)).
- **Cargas de trabalho** -- a interface do site e o ingress NGINX. O Secret TLS
  do ingress do site (`website-tls-secret`) protege o tráfego até o ingress.
  O Secret TLS do pod do site (`website-pod-cert`) fornece o certificado para
  a aplicação dentro do pod.

Os scripts de certificado e de preparação das imagens usam `Example.Build.psm1`,
incluído ao lado do Dockerfile para manter este contexto de compilação independente.
Edite a fonte canônica em [`tools/Example.Build.psm1`](../../../../tools/Example.Build.psm1)
e execute `pwsh tools/Sync-ExampleBuildModule.ps1` na raiz do repositório.
Use `-check` para detectar divergências e `pwsh tools/Invoke-ExampleBuildTest.ps1` para
executar testes isolados dos auxiliares, sem acessar o Docker nem um registro.

<a id="cloud"></a>

## Nuvem

Os exemplos da [AWS](../../../../example/website/config/aws/resources.yml) e do [Azure](../../../../example/website/config/azure/resources.yml) definem `cluster_version` como `"1.37"`.
Antes da implantação, verifique se a [região da AWS](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html) ou a [região do Azure](https://releases.aks.azure.com/) oferece suporte a essa versão.
Se você já tem um cluster, examine o plano do OpenTofu antes de alterar a versão.

Na AWS, `component_repositories` em `resources.yml` cria um repositório do Amazon ECR para cada imagem de componente.
Use o mesmo `container_prefix` em `config/aws/components.yml` e `config/aws/workloads.yml`.
Se você adicionar um componente ou alterar o prefixo, atualize `component_repositories` em `config/aws/resources.yml`.
Use o caminho `<container_prefix>/<project>` para cada componente.

Use a saída de `Deploy-Resource.ps1` para configurar o DNS de `website_host`.

- Na AWS, use `hostname` para o registro CNAME.
- No Azure, use `frontend_ip` para o registro A.

Para testar o site sem um registro DNS, use um destes métodos.

- `curl -v http://{frontend_ip} -H 'Host: {website_host}'`
- Uma entrada temporária em `/etc/hosts`.

### Azure

O mínimo para cada nó no [pool de sistema do AKS](https://learn.microsoft.com/en-us/azure/aks/use-system-pools) é de 4 vCPUs.
O exemplo usa 3 nós `Standard_D4s_v5` com 4 vCPUs cada.
Antes da implantação, examine a cota e o custo da região.

O exemplo atualiza o cert-manager no namespace `ingress-ns` sem excluir as definições de recursos personalizados.
Se você usa a versão 1.21, atualize primeiro para
[1.21.4](https://github.com/cert-manager/cert-manager/releases/tag/v1.21.4) para permitir a reversão da versão 1.22.
A configuração do emissor deve usar a classe `yuruna-nginx` para os desafios HTTP-01.

O chart adiciona um Issuer e um Certificate. Com esses recursos, o cert-manager cria o Secret TLS do ingresso.
O certificado é autoassinado. Por isso, o navegador não confia nele.
Para usar uma autoridade certificadora pública, altere o Issuer em
[02-certificate-for-ingress.yml](../../../../example/website/workloads/frontend/website/templates/02-certificate-for-ingress.yml).

- Escolha um nome de registro globalmente único. Nos comandos de implantação, substitua `localhost` por `azure`.
- Se o `EXTERNAL-IP` em `nginx-ingress-controller` nunca aparecer e os eventos
  mencionarem `Error syncing load balancer: failed to ensure load balancer:
  ensurePublicIPExists ...`, verifique se `azure-dns-label-name` na
  implantação do Helm corresponde ao rótulo `frontend_ip` (nome do cluster).
- Se você executar `workloads` novamente, o Azure poderá remover o endereço IP. Bloqueie o recurso
  conforme descrito [nesta questão](https://stackoverflow.com/questions/66435282/how-to-make-azure-not-delete-public-ip-when-deleting-service-ingress-controlle).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
