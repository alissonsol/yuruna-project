<a id="4286c679-0001"></a>

<a id="yuruna-text-to-sql-example"></a>

# Yuruna Text-to-SQL

> **Status: Early release.** Runs locally against PostgreSQL and
> deploys through the full Yuruna three-phase model (`Deploy-Resource` /
> `Publish-Component` / `Deploy-Workload`); see
> [Yuruna integration](#yuruna-integration) below. Claude
> activates when `ANTHROPIC_API_KEY` is nonempty and `USE_LOCAL_MODEL` is empty or unset.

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

The role is created without a password, so no file in the repository holds a
credential. A login role with no password cannot authenticate over `scram-sha-256`
or `md5` (a `trust` rule in `pg_hba.conf` would still admit it, so keep one out of
reach of this role). Set a password before the app connects; the prompt keeps it
out of the shell history:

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
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "yuruna_agent_ro password"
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

Per-service design notes referenced from the file-top comments
(`https://yuruna.link/4286c679-0007`).

**`Program.cs`** -- minimal Razor Pages host. Three things are wired up:
Razor Pages for the chat UI, an Npgsql `DataSource` for the read-only
PostgreSQL connection, and the agent services
(SchemaCatalog -> SqlValidator -> AgentOrchestrator). The orchestrator
uses the rule-based client by default. A nonempty `USE_LOCAL_MODEL`
selects Ollama; otherwise a nonempty `ANTHROPIC_API_KEY` selects Claude
through the same `ISqlGenerator` seam. `Services/PostgresConnectionString.cs`
chooses the PostgreSQL connection string (see [Run the .NET app](#2--run-the-net-app)) and
fails startup rather than fall back to a built-in password.

**`Services/ISqlGenerator.cs`** -- the seam shape: `GenerateSqlAsync` takes
the question plus the FK-expanded schema slice and returns either a SQL
string or a refusal with a reason. Three implementations exist so the
example runs reproducibly with or without an LLM dependency:
`RuleBasedSqlGenerator` (deterministic, offline, no API key),
`ClaudeLlmClient` (Anthropic Messages API with tool-use), and
`OllamaLlmClient` (local Ollama server, activated by `USE_LOCAL_MODEL`).

**`Services/RuleBasedSqlGenerator.cs`** is the offline rule-based SQL generator for
SQL generation. It handles churn rate by plan tier in EMEA
or by acquisition channel, MRR and ARR by tier, active subscriptions by
region, monthly signups, top 10 customers by total invoiced, and table
listings. A match returns SQL and a plan for the UI. A refusal returns
the reason.

**`Services/SchemaCatalog.cs`** performs schema retrieval.
On the first runtime request, introspects `pg_class`, `information_schema`
and `pg_constraint` to build in-memory table comments, column metadata
(name, type, nullable), and outgoing foreign-key edges. It collects no sample
values and writes no sidecar. `GetRelevantSchemaAsync(question, k)` scores
question tokens against table names, column names, and comments, weighting exact
table and column name matches more heavily. It selects up to `k` matching tables
(default 6); when none score positively, it starts with `customer`, `subscription`,
`plan_tier`, and `churn_event` instead. It adds the tables referenced by outgoing FKs and
formats the schema slice without a byte-size cap. A production system would use
a real vector index (pgvector or a hosted store); keeping it
deterministic keeps the example offline and reproducible. Successful catalog loads
are shared and cached; a failed load is retried on the next request. Concurrent
callers share one load, and canceling one caller does not poison the shared cache.

**`Services/SqlValidator.cs`** implements the SQL validator.
Its dependency-free `SqlQueryPolicy` enforces: (1) exactly one statement,
and that statement a SELECT
(or `WITH ... SELECT`) -- DDL/DML verbs are rejected; (2) no mid-query
semicolons (stacked statements); (3) no comments that could hide a
payload; (4) explicit non-PII projections, rejecting wildcard/whole-row reads;
(5) a top-level LIMIT, appended when missing or capped when present, without
moving the authored ORDER BY. The EXPLAIN cardinality check rejects a plan
when any node exceeds the estimated row threshold (`Agent:ExplainRefuseRows`).
It parses the JSON plan recursively, so an outer LIMIT cannot hide a large scan,
sort, or join input. The estimate measures rows. Connection, transaction and
malformed-plan failures appear in the agent timeline. Caller cancellation
remains cancellation.
The policy tokenizes quoted SQL text but conservatively rejects some valid
expressions; it is not a complete PostgreSQL parser. The database role's
column permissions enforce data access independently of static validation.

**`Services/ClaudeLlmClient.cs`** uses the Anthropic Messages API with tool use
for structured SQL generation. It returns an `SqlDecision` with `Sql`,
`PlanText` (model planning notes), `Refused` and `RefusalReason`.

**`Services/OllamaLlmClient.cs`** -- local-first `ISqlGenerator` backed by
an Ollama server (default `http://127.0.0.1:11434`) running a local
coding model (e.g. `qwen3-coder`); activated by `USE_LOCAL_MODEL`.
`OLLAMA_HOST` overrides the endpoint; it does not select the client. Local
generation keeps the schema and questions on-device instead of calling a
third-party API. Mirrors `ClaudeLlmClient`'s structured-output
contract: a parsed `Refused=true` is a normal `SqlDecision`, and every
other failure mode throws `LlmClientException`. An accepted decision must contain
nonblank SQL; a refusal requires a reason and no SQL. The orchestrator validates
this contract even for alternate client implementations. Both HTTP clients share
a total retry deadline (Claude 90 seconds, Ollama 240 seconds), including body
reads and backoff, while retaining their respective transient-status policies.
Per-attempt messages are disposed, and singleton shutdown disposes the owned client.
A failed call is never reduced to a deadline: `LlmClientException.Failure` records
the dependency (`anthropic` or `ollama`) and its host, the last error kind (timeout,
transport, HTTP status, rate limit, canceled by the budget, or parse) with the last
HTTP status, the attempt count, the elapsed time, and whether the budget ran out,
and the last exception stays as `InnerException`. Each retried attempt is logged as
a warning; the orchestrator logs the final failure once and keeps it on the run as
`AgentRun.Failure`. A caller's own cancellation is never converted: it propagates as
`OperationCanceledException`. Host names exclude any credentials or query in a
configured URL.

New service diagnostics use standard .NET resources for English, Brazilian
Portuguese, Simplified Chinese, and Hebrew. Request localization selects culture
from the normal ASP.NET Core providers, including `Accept-Language`; unsupported
languages fall back to English. Translated resource comments record machine origin
and source hashes. Page labels are in English.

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

This example follows the same folder pattern as
[`example/website`](../website/README.md) -- `components/frontend/<app>/` --
and deploys through the Yuruna three-phase model. The pieces are in place:

- `config/localhost/{resources,components,workloads}.yml` drive the
  three phases.
- `components/frontend/text-to-sql-ui/Dockerfile` builds the container
  image during `Publish-Component`.
- The Helm chart under
  [`workloads/frontend/text-to-sql-ui/`](workloads/frontend/text-to-sql-ui/)
  deploys it to Kubernetes (pod + TLS ingress) during `Deploy-Workload`, after
  `Set-TlsCertificateSecret.ps1` creates the pod's certificate Secret (see
  [Development certificate](#development-certificate)) and
  `Set-DatabaseSecret.ps1` creates the Secret `text-to-sql-db` that holds the
  database password. The pod reads that password through `secretKeyRef` into
  `TEXT2SQL_PG_PASSWORD`, and the deployment builds `TEXT2SQL_PG_CONN` from it,
  pointing at `status.hostIP` (the node), so the pod reaches the host's
  PostgreSQL over the pod network.
- `test/ubuntu.server.24/ubuntu.server.24.workload.k8s.text-to-sql.db.sh`
  brings up the host database: it forces `ssl = off`, opens
  `listen_addresses`/`pg_hba` for the pod CIDR, creates `yuruna_demo`, and
  loads [`db/schema.sql`](db/schema.sql) (which also creates the read-only
  `yuruna_agent_ro` role the app connects as, without a password). Each run
  then generates a new random password (`openssl rand -hex 24`) for that role.
  The password reaches `psql` on standard input when it is set, and through
  `PGPASSWORD` for the one login probe, so it appears in no argument list,
  output line, or `set -x` trace. A copy is kept in
  `~/.text-to-sql/agent_ro.password` of the guest user (directory mode 700, file
  mode 600, one line). `Set-DatabaseSecret.ps1` reads that file, or the file named
  by its `-SidecarFile` parameter, and stops with a message naming the file and
  this setup step when it is missing or empty. To deploy from another machine,
  write the role's password on one line in that file first, using only letters,
  digits, and `. _ ~ + / -`: Kubernetes substitutes it into the connection
  string, where other characters would add or change connection keywords.
- The [`test/`](test/) workload exercises the whole cycle on a guest
  Kubernetes node -- the `.baseline` sequence installs Kubernetes and
  checkpoints it; the `.test` sequence restores that checkpoint, sets up
  PostgreSQL, deploys, and asserts `HTTP 200`. Both run unattended.

The baseline chains `start.guest` directly. The general guest workload also
installs a JDK, .NET SDK, and VS Code. This deployment builds its application
inside Docker and does not need those tools on the guest. The update phase
already leaves PowerShell and the framework/project checkouts available.

Database setup disables xtrace while handling passwords and restores the caller's
trace state afterward. Passwords travel through shell builtins, standard input,
and owner-only files. Before `ALTER ROLE`, the PostgreSQL session disables
statement, duration, and error-statement logging; errors from `psql` are captured
and redacted because they may echo the submitted SQL. Every run replaces the
password file and tightens an existing directory to mode 700, with ownership
returned to the harness user even when setup runs as root.

The authentication rules admit the Flannel pod CIDR and directly connected
networks (`samenet`) using `scram-sha-256`, covering both pod-IP and node-IP source
addresses. The final TCP probe follows the pod's `status.hostIP:5432` route
with the stored password. A failed probe stops the step, because the UI would
still serve HTTP 200 while every query in the pod failed; five attempts two
seconds apart let the restarted cluster's listener come up first, and a node
address that cannot be determined fails the step too.

The same `ISqlGenerator` selection applies in the deployed container:
a nonempty `USE_LOCAL_MODEL` selects Ollama first; otherwise set
`ANTHROPIC_API_KEY` to run against Claude, or leave both unset to run
the offline rule-based SQL generator.

<a id="4286c679-0009"></a>

### Development certificate

The image holds no certificate or password. The Ubuntu workload sets
`YURUNA_EXAMPLE_SELF_SIGNED_CERT=1` to skip the developer PFX check and
issue a throwaway certificate at deployment.

For a manual build using a development certificate, generate it **before**
the build. During `Publish-Component`, `Assert-DevelopmentTlsCertificate.ps1` checks that
`$HOME/.aspnet/https/aspnetapp.pfx` opens
with the password in `ASPNETCORE_Kestrel__Certificates__Default__Password` or,
when that is unset or empty, in the password file beside the PFX. It fails loudly,
with the exact command to run, when the certificate cannot be opened. `Deploy-Workload`
then runs `Set-TlsCertificateSecret.ps1`, which re-exports that certificate under a
newly generated password into the Secret `text-to-sql-ui-pod-cert`; the chart
mounts the certificate at `/https` and reads the password through `secretKeyRef`.
For this manual path, you can store the password in
`~/.aspnet/https/aspnetapp.pfx.password` (readable only by its owner), and the
example reads that file when `ASPNETCORE_Kestrel__Certificates__Default__Password`
is unset or empty.

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

If "A valid HTTPS certificate is already present" -> `dotnet dev-certs https --clean` and retry.

The design, the throwaway certificate selected by the guest workload
and the commands that prove an image carries no key are in the
[website component README](../website/components/frontend/website/README.md#development-certificate).

The certificate and image-seeding wrappers load the bundled `Example.Build.psm1`
from their own build context. Its canonical source is
[`tools/Example.Build.psm1`](../../tools/Example.Build.psm1); run
`pwsh tools/Sync-ExampleBuildModule.ps1` from the repository root after editing it.
`-Check` verifies both bundles without writing. Each example can still be copied
and built independently.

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

The last two check the database password flow with stand-ins for `kubectl`,
`sudo`, and `psql`: the password must differ on every run and stay out of every
argument list, output stream, and `set -x` trace, reach `psql` only on standard
input (or in `PGPASSWORD` for the login probe), and be stored in an owner-only
file that the Secret script reads back.
They need `pwsh` and `python` (on Windows, Git for Windows' `usr\bin\bash.exe`),
and add the chart checks when `helm` and the `powershell-yaml` module are
installed. No cluster or PostgreSQL is needed.

The Python database fixture copies the real guest script into a disposable root
and rewrites its absolute paths there. Stand-ins for `sudo`, `psql`, `getent`,
`chmod`, and related commands record arguments and standard input; `openssl`
runs normally. On Windows it uses Git for Windows' `usr/bin/bash.exe`; the
`bin/bash.exe` wrapper would put real commands before the fixtures on `PATH`.
Set `DB_SCRIPT_BASH` to select another Bash executable or `TEXT_TO_SQL_ROOT`
to select an altered copy of `example/text-to-sql` when checking the contracts.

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

Last review: 2026.12.14

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
