# Manutenção do projeto

[Guia do projeto](README.md)

## PowerShell

O analisador do PowerShell usa as regras padrão do framework.
Ele também usa a regra do framework que informa os blocos `catch` que descartam o erro.
Execute o analisador na raiz do repositório.
Ele informa todos os níveis de severidade. Ao sincronizar as regras,
preserve os metadados dos scripts de cada repositório.

Use ASCII para arquivos do PowerShell. O framework proíbe a marca de ordem de
bytes (BOM). O analisador exige um BOM em arquivos Unicode.
Para salvar as alterações sem BOM, use `[System.Text.UTF8Encoding]::new($false)`.

## Referências

- Consulte [Linha de base, Configuração, Implementação e Telemetria](https://yuruna.link/42fa6f45-0041) para ver os termos do framework.
  As declarações do projeto especificam a Configuração. A Implementação é o que o software faz.
  Os resultados que o software coleta constituem a Telemetria. Uma linha de base de snapshot mantém o significado habitual.
- [Arquitetura do framework](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
- [Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md) sobre conexões e configuração
- [CONTRIBUTING.md](https://github.com/alissonsol/yuruna/blob/main/.github/CONTRIBUTING.md)
- [SECURITY.md](https://github.com/alissonsol/yuruna/blob/main/.github/SECURITY.md)

## Hooks do Git e tradução

O hook do Git `tools/githooks/pre-commit` examina os metadados de origem dos arquivos
preparados para commit. Ele gera rascunhos de tradução para novos textos exibidos e
atualiza as SBOMs. Para habilitá-lo no seu clone, execute `git config core.hooksPath tools/githooks`
uma vez. O instalador do framework habilita apenas o hook do checkout do framework.

O hook do Git `tools/githooks/commit-msg` recusa uma mensagem de commit que contém
um crédito para uma ferramenta. O mesmo comando habilita esse hook.

O hook procura o checkout do framework ao lado deste repositório ou no caminho de
`YURUNA_FRAMEWORK_ROOT`. Se o checkout não existir, o hook emite um aviso e permite
o commit. Ele ignora a verificação dos metadados e as traduções.
Se a verificação dos metadados encontrar erros, ela impedirá o commit.
Erros de tradução geram apenas avisos.

Para textos exibidos novos ou alterados, a ferramenta gera uma tradução automática
para cada localidade compatível no manifesto do framework.
Com `-fill`, `dev-only/New-Translation.ps1` também inclui as localidades planejadas.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [Yuruna](https://yuruna.com)
