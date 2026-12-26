<a id="4286c679-0001"></a>

<a id="yuruna-text-to-sql-example"></a>

# Yuruna Text-to-SQL

This early release uses PostgreSQL and .NET 10 for read-only queries.
To run the example on a guest, see [Deployment with Yuruna](read.more.md#deployment).

<a id="4286c679-0002"></a>

## Quick start

<a id="4286c679-0003"></a>

<a id="1--prepare-postgresql"></a>

### 1 - Prepare PostgreSQL

Use PostgreSQL 14 or later. Open PowerShell in `example/text-to-sql`.

> **CAUTION**
>
> Use a disposable database. The script deletes the example tables and makes them again.

Run these commands as a PostgreSQL superuser.
At the prompt, set a password for `yuruna_agent_ro`.

```powershell
psql -h localhost -U postgres -c "CREATE DATABASE yuruna_demo;"
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f db/schema.sql
psql -h localhost -U postgres -d yuruna_demo -c "\password yuruna_agent_ro"
```

<a id="4286c679-0004"></a>

<a id="2--run-the-net-app"></a>

### 2 - Run the .NET app

Connect the application as `yuruna_agent_ro`. Do not use the account of the database owner.
In `pg_hba.conf`, do not use `trust` authentication for this role.

Before you start the application, set the connection. The application uses the first nonblank value in this sequence.

1. The full connection string in `TEXT2SQL_PG_CONN`.
2. The `ConnectionStrings:Postgres` setting or the `ConnectionStrings__Postgres` environment variable.
3. The password in `TEXT2SQL_PG_PASSWORD` for `yuruna_demo` on `localhost`.

For option 3, enter the password at the prompt.

```powershell
$password_label = switch -Wildcard ($PSUICulture) {
    'pt*' { 'Senha' }
    'zh*' { '密码' }
    'he*' { 'סיסמה' }
    default { 'Password' }
}
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "PostgreSQL (yuruna_agent_ro)`n$password_label"
```

Start the application.

```powershell
Set-Location components/frontend/text-to-sql-ui
dotnet run
```

<a id="4286c679-0005"></a>

## What the app demonstrates

Open <http://localhost:5080>. On **Ask**, select **Active subscriptions by region**.
See the [other queries](read.more.md#queries).

<a id="4286c679-0006"></a>

## Architecture map

[Query steps](read.more.md#architecture)

<a id="4286c679-0007"></a>

### Service notes

[Services and agent settings](read.more.md#services)

<a id="4286c679-0008"></a>

## Yuruna integration

[Database setup and deployment](read.more.md#deployment)

<a id="4286c679-0009"></a>

### Development certificate

[Certificates and local tests](read.more.md#certificate)

<a id="4286c679-000a"></a>

## Files

[Example directory](read.more.md#files)

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
