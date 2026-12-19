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

O analisador do PowerShell usa as regras padrão do framework.
Ele informa todos os níveis de severidade. Ao sincronizar as regras,
preserve os metadados dos scripts de cada repositório.

Use ASCII para arquivos do PowerShell. O framework proíbe a marca de ordem de
bytes (BOM). O analisador exige um BOM em arquivos Unicode.
Para salvar as alterações sem BOM, use `[System.Text.UTF8Encoding]::new($false)`.

- Veja [SBOM](../sbom/README.md) para declarações de software, formatos de inventário e manutenção automática.
- Consulte [Texto exibido](../globalization.md) para saber mais sobre os idiomas e os campos do projeto.
  Alguns [documentos](index.md) também estão disponíveis em português do Brasil.
- Consulte [Linha de base, Configuração, Implementação e Telemetria](https://yuruna.link/42fa6f45-0041) para ver os termos do framework.
  As declarações do projeto especificam a Configuração. A Implementação é o que o software faz.
  Os resultados que o software coleta constituem a Telemetria. Uma linha de base de snapshot mantém o significado habitual.
- [Arquitetura do framework](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
- [Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md) sobre conexões e configuração
- [CONTRIBUTING.md](https://github.com/alissonsol/yuruna/blob/main/.github/CONTRIBUTING.md)
- [SECURITY.md](https://github.com/alissonsol/yuruna/blob/main/.github/SECURITY.md)

O hook do Git `tools/githooks/pre-commit` examina os metadados de origem dos arquivos
preparados para commit. Ele gera rascunhos de tradução para novos textos exibidos e
atualiza as SBOMs. Para habilitá-lo no seu clone, execute `git config core.hooksPath tools/githooks`
uma vez. O instalador do framework habilita apenas o hook do checkout do framework.

O hook procura o checkout do framework ao lado deste repositório ou no caminho de
`YURUNA_FRAMEWORK_ROOT`. Se o checkout não existir, o hook emite um aviso e permite
o commit. Ele ignora a verificação dos metadados e as traduções.
Se a verificação dos metadados encontrar erros, ela impedirá o commit.
Erros de tradução geram apenas avisos.

Para textos exibidos novos ou alterados, a ferramenta gera uma tradução automática
para cada localidade compatível no manifesto do framework.
Com `-Fill`, a ferramenta também inclui as localidades planejadas.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.18

Voltar para [Yuruna](https://yuruna.com)
