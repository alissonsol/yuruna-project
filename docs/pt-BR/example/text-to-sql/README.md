<a id="4286c679-0001"></a>

<a id="exemplo-text-to-sql-do-yuruna"></a>

# Yuruna Text-to-SQL

Esta versão inicial usa o PostgreSQL e o .NET 10 para consultas somente leitura.
Veja [como implantar com o Yuruna](read.more.md#deployment) para executar o exemplo em um convidado.

<a id="4286c679-0002"></a>

## Início rápido

<a id="4286c679-0003"></a>

<a id="1--preparar-o-postgresql"></a>

### 1 - Preparar o PostgreSQL

Use o PostgreSQL 14 ou superior. Abra o PowerShell em `example/text-to-sql`.

> **ATENÇÃO**
>
> Use um banco descartável. O script exclui e recria as tabelas do exemplo.

Execute os comandos como superusuário do PostgreSQL.
Quando o sistema solicitar, defina uma senha para `yuruna_agent_ro`.

```powershell
psql -h localhost -U postgres -c "CREATE DATABASE yuruna_demo;"
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f db/schema.sql
psql -h localhost -U postgres -d yuruna_demo -c "\password yuruna_agent_ro"
```

<a id="4286c679-0004"></a>

<a id="2--executar-a-aplicação-net"></a>

### 2 - Executar a aplicação .NET

Conecte a aplicação como `yuruna_agent_ro`. Não use a conta do proprietário do banco.
Não use a autenticação `trust` para esse papel em `pg_hba.conf`.

Antes de iniciar, configure a conexão. A aplicação usa o primeiro valor não vazio nesta ordem.

1. A string de conexão completa em `TEXT2SQL_PG_CONN`.
2. A configuração `ConnectionStrings:Postgres` ou a variável `ConnectionStrings__Postgres`.
3. A senha em `TEXT2SQL_PG_PASSWORD` para `yuruna_demo` em `localhost`.

Para a opção 3, digite a senha no prompt.

```powershell
$password_label = switch -Wildcard ($PSUICulture) {
    'pt*' { 'Senha' }
    'zh*' { '密码' }
    'he*' { 'סיסמה' }
    default { 'Password' }
}
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "PostgreSQL (yuruna_agent_ro)`n$password_label"
```

Inicie a aplicação.

```powershell
Set-Location components/frontend/text-to-sql-ui
dotnet run
```

<a id="4286c679-0005"></a>

## O que a aplicação demonstra

Abra <http://localhost:5080>. Em **Ask**, selecione **Active subscriptions by region**.
Veja as [outras consultas](read.more.md#queries).

<a id="4286c679-0006"></a>

## Mapa da arquitetura

[Etapas da consulta](read.more.md#architecture)

<a id="4286c679-0007"></a>

### Notas dos serviços

[Serviços e configurações do agente](read.more.md#services)

<a id="4286c679-0008"></a>

## Integração com o Yuruna

[Configuração do banco e implantação](read.more.md#deployment)

<a id="4286c679-0009"></a>

### Certificado de desenvolvimento

[Certificados e testes locais](read.more.md#certificate)

<a id="4286c679-000a"></a>

## Arquivos

[Estrutura do exemplo](read.more.md#files)

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.26

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
