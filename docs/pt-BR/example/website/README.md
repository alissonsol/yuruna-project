<a id="42916cfc-0001"></a>

<a id="exemplo-de-site-yuruna"></a>

# Exemplo de site do Yuruna

Um contêiner de software executa o site .NET no Kubernetes.
A imagem do contêiner contém o aplicativo em C# e suas dependências.

<a id="42916cfc-0002"></a>

## Implantação

[Bibliotecas e certificados](components/frontend/website/README.md)

1. Procure `TO-SET` em `config/<cloud>/*.yml`.
2. Use a seção [Nuvem](read.more.md#cloud) para definir os valores necessários.
3. Leia a seção Connectivity em [Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).
4. No `pwsh`, defina `$website` com o caminho completo do diretório `example/website/`.
5. Acesse o diretório `framework/automation/` no checkout do Yuruna.
6. Execute os comandos na ordem indicada.

```powershell
./Deploy-Resource.ps1  $website localhost
./Publish-Component.ps1 $website localhost
./Deploy-Workload.ps1  $website localhost
```

<a id="42916cfc-0003"></a>

## O que este projeto contém

[Recursos, componentes e cargas de trabalho](read.more.md#project)

<a id="42916cfc-0004"></a>

## Validação

- Abra o endpoint exibido após a publicação das cargas de trabalho.
- `kubectl get services --all-namespaces`
- `kubectl get events --all-namespaces`

<a id="42916cfc-0005"></a>

## Nuvem

[Configuração da AWS e do Azure](read.more.md#cloud)

<a id="42916cfc-0006"></a>

### Azure

[Requisitos do AKS e certificados](read.more.md#azure)

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
