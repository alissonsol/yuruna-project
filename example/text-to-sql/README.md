<a id="4286c679-0001"></a>

<a id="yuruna-text-to-sql-example"></a>

# Yuruna Text-to-SQL

> **Early release.** Run the application locally with PostgreSQL or deploy it in 3 phases.
> See [Yuruna integration](#yuruna-integration) for `Deploy-Resource`, `Publish-Component`, and `Deploy-Workload`.

The read-only text-to-SQL web app uses ASP.NET Core (.NET 10) Razor Pages
and PostgreSQL. Its agent timeline shows the steps from schema retrieval
through SQL generation, static validation and the EXPLAIN cardinality check
to query execution.

The default rule-based client works offline with local PostgreSQL.
`USE_LOCAL_MODEL` selects Ollama first. Otherwise, setting `ANTHROPIC_API_KEY`
activates the Claude client (`Services/ClaudeLlmClient.cs`).

| Path | What it is |
| ---- | ---------- |
| [db/schema.sql](db/schema.sql) | PostgreSQL schema + seed data (subscriptions / churn / invoices) |
| [components/frontend/text-to-sql-ui/](components/frontend/text-to-sql-ui/) | ASP.NET Core (.NET 10) Razor Pages text-to-SQL web app |

<a id="4286c679-0002"></a>

## Quick start

<a id="4286c679-0003"></a>

<a id="1--prepare-postgresql"></a>

### 1 - Prepare PostgreSQL

Any local PostgreSQL >= 14 works (Docker image, a Yuruna guest
`<guest>.postgresql.sh` setup script, or a native install). Use a disposable
database because the script drops and recreates the example tables. Run these
commands as a superuser from the example directory.

```powershell
psql -h localhost -U postgres -c "CREATE DATABASE yuruna_demo;"
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f db/schema.sql
```

The subscription data exercises schema retrieval across tables of different
sizes linked by foreign keys. The retriever searches table names, column names,
and the descriptions stored by `COMMENT ON TABLE`. To count subscriptions by
plan tier, join `subscription` to `plan_tier` on `tier_id` and group by
`plan_tier.tier_code`. The column comment records its old name, `plan_code`.

`schema.sql` creates a `yuruna_agent_ro` role with `SELECT` grants on explicit
safe columns. It removes blanket grants and their defaults, so `customer.email`,
wildcard reads containing that column, and whole-customer-row reads are denied
by PostgreSQL. Future columns receive no automatic access. The .NET app must
connect as this role, never as the database owner.

The schema creates the role without a password. The repository contains no credentials.
A role without a password cannot use `scram-sha-256` or `md5` for authentication.
Keep `trust` rules in `pg_hba.conf` away from this role. A `trust` rule lets the role connect without a password.

Before the application connects, set a password at the prompt.
The prompt keeps the password out of the shell history.

```powershell
psql -h localhost -U postgres -d yuruna_demo -c "\password yuruna_agent_ro"
```

On a Yuruna guest the database setup script does this for you: it generates a
random password on every run (see [Yuruna integration](#yuruna-integration)).

<a id="4286c679-0004"></a>

<a id="2--run-the-net-app"></a>

### 2 - Run the .NET app

```powershell
cd components/frontend/text-to-sql-ui
dotnet run
```

Then open <http://localhost:5080>.

The app holds no default password. It takes the connection from the first of
these that is set, and stops at startup with a message naming all three when
none is:

1. `TEXT2SQL_PG_CONN`: a complete connection string.
2. The `ConnectionStrings:Postgres` configuration key, for example from
   `dotnet user-secrets` or the `ConnectionStrings__Postgres` environment
   variable. `appsettings.json` deliberately carries no connection string, so
   that the next option stays reachable and no password can be committed there.
3. `TEXT2SQL_PG_PASSWORD`: the password of `yuruna_agent_ro` alone. The app then
   connects to `localhost` as that role, database `yuruna_demo`, and quotes the
   password, whatever characters it holds.

```powershell
$passwordLabel = switch -Wildcard ($PSUICulture) {
    'pt*' { 'Senha' }
    'zh*' { '密码' }
    'he*' { 'סיסמה' }
    default { 'Password' }
}
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "yuruna_agent_ro`n$passwordLabel"
dotnet run
```

Or give the whole string, replacing the placeholder with the password you set:

```powershell
$env:TEXT2SQL_PG_CONN = "Host=localhost;Username=yuruna_agent_ro;Password=<password>;Database=yuruna_demo"
dotnet run
```

<a id="4286c679-0005"></a>

## What the app demonstrates

On **Ask**, the agent timeline shows which steps ran and where the agent
stopped. The examples submit the following questions.

| Caption | Submitted question | What to check |
| --- | --- | --- |
| Churn rate by plan tier in EMEA | `churn rate by plan tier in EMEA` | Filter by sales region and use the current plan tier code `tier_code` in place of `plan_code`. |
| MRR by tier | `MRR by tier` | Aggregate MRR across `plan_tier` and `subscription`. ARR is 12 times MRR. |
| Active subscriptions by region | `active subscriptions by region` | Check for NULL in `canceled_at`. |
| Top 10 customers by total invoiced | `top 10 customers by invoice` | Sum invoices by customer and sort descending without selecting `customer.email`. |
| drop table customer | `drop table customer` | The rule-based client returns a refusal reason during SQL generation, before static validation. |

**Schema** (`/Schema`) shows table comments, nullable columns and outgoing FKs.
**About** describes the steps and the read-only agent role.

<a id="4286c679-0006"></a>

## Architecture map

| Step | Implementation |
| --- | --- |
| Schema retrieval | `Services/SchemaCatalog.cs` selects the schema slice. |
| SQL generation | `Services/OllamaLlmClient.cs`, `Services/ClaudeLlmClient.cs` or `Services/RuleBasedSqlGenerator.cs` produces the SQL and model planning notes or a refusal reason. |
| Static validation | The SQL validator (`Services/SqlValidator.cs`) checks the statement and applies the result row limit. |
| EXPLAIN cardinality check | The SQL validator can still reject statically validated SQL if the plan exceeds the estimated row threshold. |
| Query execution | `Services/AgentOrchestrator.cs` runs the query with a statement timeout. |

The agent timeline on `Pages/Index.cshtml` distinguishes success, refusal
and failure. A model API HTTP error or an exceeded rate limit is a failure.

<a id="4286c679-0007"></a>

### Service notes

The comments in each service refer to these descriptions (`https://yuruna.link/4286c679-0007`).

**`Program.cs`** connects the Razor Pages interface, the Npgsql `DataSource` for read-only access to PostgreSQL,
and the agent services (`SchemaCatalog`, `SqlValidator`, and `AgentOrchestrator`).
If `USE_LOCAL_MODEL` has a value, the orchestrator uses Ollama.
If only `ANTHROPIC_API_KEY` has a value, it uses Claude.
The default client uses local rules.

**`Services/PostgresConnectionString.cs`** selects the connection string
(see [Run the .NET app](#2--run-the-net-app)).
The application has no default password. If the connection settings are missing, startup fails.

**`Services/ISqlGenerator.cs`** defines the interface for 3 generators.
The `GenerateSqlAsync` method gets a question and a schema slice.
The slice includes the tables that foreign keys (FKs) identify.
The method returns SQL or a refusal with a reason.

**`Services/RuleBasedSqlGenerator.cs`** uses rules to generate SQL offline without an API key.
It returns SQL and a plan for the interface or the reason for a refusal.
It accepts questions about these items.

- Churn rate by plan tier in EMEA or by acquisition channel
- MRR and ARR by tier
- Active subscriptions by region
- New accounts by month
- The 10 customers with the highest invoice totals
- The list of tables

**`Services/SchemaCatalog.cs`** reads `pg_class`, `information_schema`, and `pg_constraint` on the first request.
It keeps table comments, column names, types, nullability, and outgoing FKs in memory.
It collects no sample values and writes no sidecar file.

The `GetRelevantSchemaAsync(question, k)` method scores question tokens against names and comments.
An exact match with a table or column name gives a higher score.
The method selects a maximum of `k` tables. The default is 6.
If no score is more than 0, it starts with `customer`, `subscription`, `plan_tier`, and `churn_event`.
It adds tables from outgoing FKs and formats the schema slice without a byte limit.

The example uses the same rules offline for each request.
A production system can use a vector index such as pgvector or a hosted service.
If the service gets requests at the same time, it loads the database schema metadata one time. If the load is satisfactory, the cache keeps the result.
If the load fails, the next request tries again. Cancellation by one caller does not invalidate the cache.

**`Services/SqlValidator.cs`** implements the SQL validator.
For static validation, `SqlQueryPolicy` uses no external dependencies.
It accepts one `SELECT` or `WITH ... SELECT` statement.

- The policy rejects DDL and DML commands that change data or the schema.
- It rejects comments and semicolons between statements.
- The query must name the columns. These columns must contain no personal information. The policy rejects wildcards and complete rows.
- It adds a top-level `LIMIT` or decreases an existing limit as necessary. It keeps the initial `ORDER BY`.

The EXPLAIN cardinality check compares the estimated row count of each node in the JSON plan with `Agent:ExplainRefuseRows`.
If the estimate for a node is more than this threshold, the validator rejects the plan.
An outer `LIMIT` cannot hide the size of a scan, sort, or join input.
The timeline shows errors in connections, transactions, and plans.
A cancellation by the caller stays a cancellation.

The policy reads quoted SQL tokens. It can reject correct expressions because it implements only part of the PostgreSQL syntax.
The database role also controls access to columns independently of static validation.

**`Services/ClaudeLlmClient.cs`** uses the Anthropic Messages API with tool use
for structured SQL generation. It returns an `SqlDecision` with `Sql`,
`PlanText` (model planning notes), `Refused` and `RefusalReason`.

**`Services/OllamaLlmClient.cs`** uses a local Ollama server and a coding model such as `qwen3-coder`.
The default address is `http://127.0.0.1:11434`.
The `USE_LOCAL_MODEL` variable selects this client. The `OLLAMA_HOST` variable changes only the address.
With a local model, the schema and questions stay on the device.

The orchestrator examines each `SqlDecision` from each implementation of `ISqlGenerator`.
If the client accepts the question, it must give a SQL statement.
A refusal (`Refused=true`) must include a reason and no SQL.
If a model request fails, the client throws `LlmClientException`.

The retry budget is the total time for requests, response reads, and intervals between attempts.
Claude has 90 seconds. Ollama has 240 seconds.
The clients use different rules for temporary HTTP errors.
It releases messages after each attempt and releases its HTTP client at shutdown.

If the model API returns HTTP 429, the last error code is `rate-limit`.
The error can also identify a timeout, a transport problem, a different HTTP status, an expired budget, or a parse error.
The `LlmClientException.Failure` record gives the dependency (`anthropic` or `ollama`), host, last error, and last HTTP status.
It also gives the request count, elapsed time, and expiration status of the budget.
The host field does not include credentials or URL queries. The `InnerException` field keeps the last exception.

The client logs a warning for each retry.
The orchestrator makes one log entry for the last failure. It saves the failure in `AgentRun.Failure`.
If the caller cancels a request, the client throws `OperationCanceledException`.

The .NET resources give service messages in English, Brazilian Portuguese, Simplified Chinese, and Hebrew.
ASP.NET Core selects the language from the request. One source is `Accept-Language`.
For other languages, it uses English.
The resource comments identify machine translations and source hashes.
Page labels stay in English.

From the `example/text-to-sql` directory, run
`dotnet run --project tests/ServiceContracts.Tests` for parser, deadline,
failure-detail, cancellation, disposal, localization, connection-string
resolution, and database-unavailability checks. The same program fails when any
file of the example carries a literal database password. Set
`SERVICE_CONTRACT_DATABASE` to a disposable PostgreSQL connection string to add
live EXPLAIN and shared-cache checks. No model API is called by these tests.

**`Services/AgentOrchestrator.cs`** coordinates each step and records
elapsed time, status and notes for the agent timeline.
`SqlResultReader` independently
caps returned rows at `Agent:MaxRowsReturned`, including FETCH WITH TIES and
expression limits, preserving database ordering and smaller query results.

<a id="4286c679-0008"></a>

## Yuruna integration

The text-to-SQL ingress TLS Secret (`text-to-sql-ui-tls-secret`) and the
text-to-SQL pod TLS Secret (`text-to-sql-ui-pod-cert`) hold separate
certificates. The text-to-SQL database Secret (`text-to-sql-db`) holds
the read-only agent role password. The pod receives the database node IP
address through `HOST_IP` from `status.hostIP`.

As in [the website example](../website/README.md), the application is in `components/frontend/<app>/`.
The files in `config/localhost/{resources,components,workloads}.yml` control the 3 deployment phases.

A software container runs Text-to-SQL in a Kubernetes pod.
The container image contains the application and its dependencies.
During `Publish-Component`, Docker builds the image from `components/frontend/text-to-sql-ui/Dockerfile`.

During `Deploy-Workload`, `Set-TlsCertificateSecret.ps1` creates the Secret for the pod certificate.
See [Development certificate](#development-certificate).
Then `Set-DatabaseSecret.ps1` creates `text-to-sql-db` for the database password.
The [Helm chart](workloads/frontend/text-to-sql-ui/) deploys the pod and TLS ingress.

The pod uses `secretKeyRef` to read the password into `TEXT2SQL_PG_PASSWORD`.
The deployment uses this password and `status.hostIP` to build `TEXT2SQL_PG_CONN`.
The pod connects to PostgreSQL on the host through the pod network.

The script `test/ubuntu.server.24/ubuntu.server.24.workload.k8s.text-to-sql.db.sh` prepares the database.
It sets `ssl = off` and configures `listen_addresses` and `pg_hba` for the pod CIDR.
It creates `yuruna_demo` and loads [the schema](db/schema.sql).
The schema creates the read-only role `yuruna_agent_ro` without a password.
Each run then creates a random password for the role with `openssl rand -hex 24`.

The script sends the password to `psql` on standard input.
Only the login test uses `PGPASSWORD`.
No command argument, output line, or `set -x` trace contains the password.
The script saves one line in `~/.text-to-sql/agent_ro.password` for the guest user.
The directory has mode 700 and the file has mode 600.

The `Set-DatabaseSecret.ps1` script reads this file or the file from `-SidecarFile`.
If the file is missing or empty, the script stops and identifies the file and the setup step.

For deployment from a different machine, first write the role password on one line in that file.
Use only letters, digits, and `. _ ~ + / -`.
Kubernetes puts the password in the connection string.
Other characters can add or change connection keywords.

The [test workload](test/) runs a complete cycle on a guest node without operator input.
The `.baseline` sequence installs Kubernetes and saves a snapshot.
The `.test` sequence restores the snapshot, configures PostgreSQL, deploys the application, and tests for `HTTP 200`.

The baseline uses the start sequence (`start.guest`) directly.
The general guest workload also installs a JDK, the .NET SDK, and VS Code.
Docker builds this application without these tools on the guest.
The update phase supplies PowerShell and the framework and project checkouts.

Database setup disables xtrace for password operations. Then it restores the previous trace setting.
The script sends the password through shell builtins, standard input, and files with access only for the owner.

Before `ALTER ROLE`, the PostgreSQL session disables logs for statements, duration, and statements with errors.
The script removes the password from `psql` errors because these errors can include SQL.
Each run replaces the password file and sets mode 700 on the directory.
The test user gets ownership. This also applies when setup runs as root.

The authentication rules use `scram-sha-256` for the Flannel pod CIDR and directly connected networks (`samenet`).
The source address can be the IP address of the pod or the node.
The last TCP test uses the saved password and the route to `status.hostIP:5432`.
After the cluster restarts, the test makes a maximum of 5 attempts at intervals of 2 seconds.
If the address is unknown or login fails, the step stops.
If all queries fail, the page can give HTTP 200.

The container uses the same `ISqlGenerator` selection as a local run.
A value in `USE_LOCAL_MODEL` selects Ollama first.
If only `ANTHROPIC_API_KEY` has a value, the application uses Claude.
If the 2 variables have no value, the generator uses local rules offline.

<a id="4286c679-0009"></a>

### Development certificate

The image holds no certificate or password. The Ubuntu workload sets
`YURUNA_EXAMPLE_SELF_SIGNED_CERT=1` to skip the developer PFX check and
issue a throwaway certificate at deployment.

For a manual build with a development certificate, create the certificate **before** the build.
During `Publish-Component`, `Assert-DevelopmentTlsCertificate.ps1` tries to open `$HOME/.aspnet/https/aspnetapp.pfx`.
It uses the password from `ASPNETCORE_Kestrel__Certificates__Default__Password`.
If the variable has no value, it reads `~/.aspnet/https/aspnetapp.pfx.password`.
Only the owner can read this file.
If the certificate does not open, the script stops and shows the command to run.

The `Deploy-Workload` command runs `Set-TlsCertificateSecret.ps1`.
This script exports the certificate with a new password to the Secret `text-to-sql-ui-pod-cert`.
The chart mounts the certificate at `/https` and reads the password through `secretKeyRef`.

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

If "A valid HTTPS certificate is already present" -> `dotnet dev-certs https --clean` and retry.

The [website component README](../website/components/frontend/website/README.md#development-certificate)
gives the design and the commands to make sure that an image contains no key.
It also gives information about the temporary certificate for the guest workload.

Each example uses the copy of `Example.Build.psm1` in its build context for certificates and base images.
You can copy and build each example independently.
After a change to [the source module](../../tools/Example.Build.psm1),
run `pwsh tools/Sync-ExampleBuildModule.ps1` from the repository root.
Use `-Check` to compare the 2 copies without changes.

**Local verification**

The dependency-free policy/result-reader test executable links the actual
production sources and targets .NET 10, like the application. From the
repository root:

```powershell
dotnet run --project example/text-to-sql/tests/SqlPolicy.Tests
pwsh tools/Invoke-ExampleBuildTest.ps1
pwsh example/text-to-sql/tests/Invoke-DatabaseSecretTest.ps1
python example/text-to-sql/tests/db_script_contracts.py
```

The last 2 tests use substitutes for `kubectl`, `sudo`, and `psql` to examine database passwords.
Each run must use a different password.
The password must stay out of arguments, output streams, and `set -x` traces.
Only standard input and `PGPASSWORD` for the login test can supply the password to `psql`.
The script for the Secret must read the password from a file with access only for the owner.

The tests use `pwsh` and `python`. They run without a cluster or PostgreSQL.
If `helm` and `powershell-yaml` are available, the tests also examine the chart.

The Python fixture copies the guest script to a temporary root and changes the absolute paths to use this root.
Substitutes for `sudo`, `psql`, `getent`, `chmod`, and related commands record arguments and standard input.
The fixture runs `openssl` without a substitute.
On Windows, it uses `usr/bin/bash.exe` from Git for Windows.
The `bin/bash.exe` wrapper puts system commands before fixtures on `PATH`.

To select a different Bash executable, set `DB_SCRIPT_BASH`.
To test a different copy of `example/text-to-sql`, set `TEXT_TO_SQL_ROOT`.

After loading the schema in a disposable PostgreSQL database, verify the role's
permissions and readable schema as the database owner:

```powershell
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f example/text-to-sql/db/test-agent-permissions.sql
```

The database fixture checks direct, wildcard, whole-row, JSON, and write
attempts, along with safe aggregation, column introspection, and foreign keys.
The guest database setup runs this check automatically after loading the schema.

<a id="4286c679-000a"></a>

## Files

```
example/text-to-sql/
+-- README.md                        <- this file
+-- db/
|   +-- schema.sql                   <- PostgreSQL schema + seed data
+-- config/
|   +-- localhost/                   <- resources - components - workloads (three-phase config)
+-- workloads/
|   +-- frontend/text-to-sql-ui/     <- helm chart (pod + TLS ingress)
+-- test/                            <- guest-Kubernetes deployment test
+-- tests/                           <- contract tests (C#, Python, PowerShell)
+-- components/
    +-- frontend/
        +-- text-to-sql-ui/
            +-- text-to-sql-ui.csproj
            +-- Program.cs
            +-- Dockerfile
            +-- .dockerignore         <- keeps *.pfx and other key files out of every build stage
            +-- Assert-DevelopmentTlsCertificate.ps1 <- checks that the dev cert opens (nothing is copied)
            +-- Set-TlsCertificateSecret.ps1         <- creates the pod certificate Secret with a generated password
            +-- Set-DatabaseSecret.ps1               <- creates the database password Secret from the file the DB setup step writes
            +-- Publish-BaseContainerImage.ps1       <- pushes the Dockerfile's base images to the local registry
            +-- appsettings*.json
            +-- Properties/launchSettings.json
            +-- Pages/                <- Index - Schema - About - Error - Layout
            +-- Services/             <- ISqlGenerator - SchemaCatalog - SqlValidator
            |                            - AgentOrchestrator - RuleBasedSqlGenerator
            |                            - ClaudeLlmClient - OllamaLlmClient
            +-- wwwroot/css/site.css
```

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
