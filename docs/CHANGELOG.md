# Changelog

`yuruna-project` uses [Calendar Versioning](https://calver.org/) (`YYYY.MM.DD`).
This repository contains project templates and examples.
The [framework](https://github.com/alissonsol/yuruna) is in a different repository.

## 2026.12.26

- **Dependency upgrades.** The examples use F5 NGINX Ingress Controller, cert-manager 1.22,
  and Distribution 3. The AWS and Azure website examples use Kubernetes 1.37.
- **Also in this release.** A registry upgrade keeps the previous container until the
  new container responds. The AWS configuration makes the website image repository.
  The Azure configuration makes a self-signed certificate. The script versions, chart
  metadata, and inventories use framework release `2026.12.26`.

## 2026.11.08

- The time limit is 1 hour for website steps and 50 minutes for the Text-to-SQL step.
  These limits let the steps wait 30 minutes for GitHub releases to become available again.

## 2026.11.05

- **Behavior change.** On localhost, the website and Text-to-SQL configurations do not install or delete cert-manager.
  Deployment keeps cert-manager available for other projects in the same cluster.
  In the examples and template, a namespace deletion stops after 300 seconds if a finalizer does not finish.
- **Image builds.** The 2 localhost examples set `build_retry: 3`.
  If a temporary problem stops the build, the system tries again.
  For example, the registry connection can stop during the build.
  A build error stops the operation immediately.
- **Verified nested-host install.** The nested-host sequence runs
  `install/ubuntu.kvm.sh` only after the release key matches its pinned
  fingerprint, the manifest signature verifies and the installer matches its
  manifest row.

## 2026.10.14

- **Helm chart metadata.** For CalVer releases on the same day, the chart version uses SemVer build metadata.
  The `appVersion` field keeps the exact release.
  Helm can lint and install the 2 example workloads.

## 2026.10.11

- **Behavior change.** The website and text-to-SQL images do not
  contain the development certificate or its password. Each deployment
  generates a Kubernetes Secret with a new password. Set
  `ASPNETCORE_Kestrel__Certificates__Default__Password` or keep it in
  `aspnetapp.pfx.password`, and remove earlier images.
- **Behavior change.** The text-to-SQL example does not contain a
  database password. Setup generates a random one per run and publishes
  it as a Secret. Startup fails without a connection setting. Replace
  the old demo password.
- **Also in this release.** `testSets` is removed from
  `test/test.runner.yml`. The text-to-SQL example gains column-level
  grants, bounded query handling, richer LLM failure details, and
  recovery checks. Both examples share `Example.Build.psm1`. Warm
  snapshots and SSH checks are hardened. Simplified Chinese and Hebrew
  machine-translation drafts are added.

## 2026.07.31

- **Schema change**: Non-breaking addition of `testSets`, with `name`,
  `displayName`, and `description`.

## 2026.07.24

- **Schema change**: Breaking change to test sequences, plus project adjustments.

## 2026.07.14

- Minor fixes to enable the automated release.

## 2026.06.05

- [example/text-to-sql/](../example/text-to-sql/) -- the full three-phase
  Yuruna deployment is now wired up. `config/localhost/{resources,
  components,workloads}.yml`, the Helm chart under
  [`workloads/frontend/text-to-sql-ui/`](../example/text-to-sql/workloads/frontend/text-to-sql-ui/),
  a `Dockerfile`, and the
  [`test/`](../example/text-to-sql/test/) workload deploy the app to
  Kubernetes the same way the website example does.
- `Services/ClaudeLlmClient.cs` ships as the production `ILlmClient`:
  `Program.cs` activates it at runtime when `ANTHROPIC_API_KEY` is set
  and falls back to the deterministic rule-based client otherwise.

## 2026.05.15

First publicly tracked release.

- [template/](../template/) -- empty project scaffold (resources,
  components, workloads, config, test).
- [example/website/](../example/website/) -- .NET C# website container
  deployed to Kubernetes on localhost, Azure, and AWS, demonstrating
  resource + component + workload wiring and TLS via cert-manager.
- [example/text-to-sql/](../example/text-to-sql/) -- **Early release.**
  Agentic read-only text-to-SQL on ASP.NET Core + PostgreSQL, running
  locally against PostgreSQL.
- **License**: [LICENSE.md](../LICENSE.md) is now titled "Yuruna License"
  (based on the MIT License) and adds a plain-language "No Warranty /
  'As Is'" restatement plus an explicit "Administrator Risk Warning"
  section covering scripts that require elevated/root privileges.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
