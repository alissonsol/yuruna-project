<a id="4255e584-0001"></a>

<a id="yuruna-project"></a>

# Repositório do projeto Yuruna

Este repositório contém os recursos, componentes, cargas de trabalho e sequências
de teste do seu projeto [Yuruna](https://github.com/alissonsol/yuruna).
Você pode alterar a versão do projeto independentemente da versão do framework.
Também pode compartilhar o projeto separadamente.

<a id="4255e584-0002"></a>

## Estrutura

- Use [template/](../../template/) para configurar um projeto.
- Os [exemplos](../../example/README.md) testam o framework em serviços de nuvem.
  - No [exemplo de site](../../example/website/), um contêiner de software executa
    o site .NET no Kubernetes em localhost, no Azure ou na AWS.
    A imagem do contêiner contém o aplicativo em C# e suas dependências.
  - O [Yuruna Text-to-SQL](../../example/text-to-sql/) é uma **versão inicial**.
    Este aplicativo web usa o ASP.NET Core para enviar consultas somente leitura ao PostgreSQL.
    Você pode executá-lo localmente ou implantá-lo nas 3 fases do Yuruna.
    Se você definir `ANTHROPIC_API_KEY`, o aplicativo usará o Claude, a menos
    que `USE_LOCAL_MODEL` selecione o Ollama.

<a id="4255e584-0003"></a>

## Saiba mais

- Veja [SBOM](../sbom/README.md) para declarações de software, formatos de inventário e manutenção automática.
- Consulte [Texto exibido](../globalization.md) para saber mais sobre os idiomas e os campos do projeto.
  Alguns [documentos](index.md) também estão disponíveis em português do Brasil.
- [Analisador do PowerShell, hooks do Git e traduções](read.more.md)

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [Yuruna](https://yuruna.com)
