<a id="42ae9029-0001"></a>

<a id="projeto-modelo-yuruna"></a>

# Modelo de projeto

Use este modelo para iniciar um projeto.
Consulte [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
para ver as 3 fases e os comandos de cada uma.
Antes da implantação, leia a seção Connectivity em
[Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).

<a id="42ae9029-0002"></a>

## Implantação

1. Procure `TO-SET` em `config/<cloud>/*.yml`.
2. Substitua cada espaço reservado pelo valor necessário.
3. Acesse o diretório `framework/automation/` no seu clone do [framework Yuruna](https://github.com/alissonsol/yuruna).
4. Em cada comando, substitua `TO-SET` pelo caminho até a raiz do projeto.
5. Execute os comandos na ordem indicada.

```shell
./Deploy-Resource.ps1  TO-SET localhost
./Publish-Component.ps1 TO-SET localhost
./Deploy-Workload.ps1  TO-SET localhost
```

<a id="42ae9029-0003"></a>

## Preencher

- **Recursos**. Especifique os recursos e as saídas do OpenTofu.
- **Componentes**. Descreva cada componente do projeto.
- **Cargas de trabalho**. Especifique as cargas de trabalho em `config/localhost/workloads.yml`.
  O modelo inclui um namespace, um Secret para acesso ao registro e um espaço reservado `TO-SET`.
  Para usar TLS com mkcert e o F5 NGINX Ingress Controller em localhost, copie o
  [exemplo de site](../../../example/website/config/localhost/workloads.yml).
  Adapte a cópia ao seu projeto.
  A [configuração do Azure](../../../example/website/config/azure/workloads.yml) mostra como usar o cert-manager.
- **Validação**. Descreva os testes que demonstram que o sistema funciona corretamente.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [yuruna-project](../../../README.md) - [Yuruna](https://yuruna.com)
