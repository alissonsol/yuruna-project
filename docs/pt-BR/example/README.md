<a id="42b9e3dc-0001"></a>

# Exemplos do Yuruna

Alguns exemplos usam o mesmo componente de ingress e o mesmo namespace.
Uma implantação pode substituir um exemplo anterior.
Para restaurar o exemplo anterior, implante as regras de ingress dele novamente.
Consulte a seção Connectivity em
[Soluções alternativas e FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).

<a id="42b9e3dc-0002"></a>

## Teste básico de ponta a ponta

No [exemplo de site](../../../example/website/README.md), um contêiner de software executa
o site .NET no Kubernetes. A imagem do contêiner contém o aplicativo em C# e suas dependências.

<a id="42b9e3dc-0003"></a>

## Exemplos em estágio inicial

O [Yuruna Text-to-SQL](../../../example/text-to-sql/README.md) é uma **versão inicial**.
Este aplicativo web usa o ASP.NET Core para enviar consultas somente leitura ao PostgreSQL.
Você pode executá-lo localmente ou usar os 3 comandos do Yuruna para a implantação
(`Deploy-Resource`, `Publish-Component` e `Deploy-Workload`).
Se você definir `ANTHROPIC_API_KEY`, o aplicativo usará o Claude, a menos
que `USE_LOCAL_MODEL` selecione o Ollama.

<a id="42b9e3dc-0004"></a>

## Modelo

1. Copie o [modelo de projeto](../../../template/) para um novo diretório.
2. Substitua cada espaço reservado `TO-SET` pelo valor necessário.
3. Adicione o código dos componentes.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.18

Voltar para [yuruna-project](../../../README.md) - [Yuruna](https://yuruna.com)
