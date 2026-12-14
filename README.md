<a id="4255e584-0001"></a>

<a id="yuruna-project"></a>

# Yuruna project repository

Project repository for [Yuruna](https://github.com/alissonsol/yuruna):
holds the user's resources, components, workloads, and test sequences,
kept separate from the framework so projects can be versioned and
shared independently.

<a id="4255e584-0002"></a>

## Layout

- [template/](template/) -- project template
  (resources / components / workloads / config).
- [example/](example/) -- end-to-end examples that exercise the
  framework against real clouds. See [Yuruna Examples ...](example/README.md).
  - [Yuruna website example](example/website/) -- .NET C# website container
    deployed to Kubernetes on localhost, Azure, or AWS.
  - [Yuruna Text-to-SQL](example/text-to-sql/) -- **Early release.**
    Read-only text-to-SQL web app on ASP.NET Core + PostgreSQL. Runs
    locally and deploys through the full Yuruna three-phase model;
    Claude activates when `ANTHROPIC_API_KEY` is set unless `USE_LOCAL_MODEL` selects Ollama.

<a id="4255e584-0003"></a>

## Read more

PowerShell analyzer settings use the framework's default rule set and report all
severities. Keep each repository's script metadata when synchronizing the rules.
PowerShell sources are ASCII without a byte-order mark: the analyzer's Unicode
BOM rule and the framework's BOM prohibition cannot both be satisfied by adding
a BOM. Write edited files with `[System.Text.UTF8Encoding]::new($false)`.

- Software declarations, inventory formats, and automatic maintenance: [Software bill of materials](docs/sbom/README.md).
- Languages and translated project fields: [Display text](docs/globalization.md). Portuguese (Brazil): [translated documents](docs/pt-BR/index.md).
- Framework terminology: [Baseline, Configuration, Implementation, and Telemetry](https://yuruna.link/42fa6f45-0041). Project declarations describe Configuration; running behavior describes Implementation; collected results are Telemetry. Snapshot baselines keep their existing meaning.
- Framework [architecture](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
- Connectivity & setup: [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md)
- Contributing: [CONTRIBUTING.md](https://github.com/alissonsol/yuruna/blob/main/CONTRIBUTING.md)
- Commit hook: the tracked `tools/githooks/pre-commit` holds staged files to the framework's source-metadata contract, drafts translations for new display text and refreshes the SBOMs. It runs only in a clone that enabled it once with `git config core.hooksPath tools/githooks`; the framework's install scripts enable only the framework checkout's hook.
- Security: [SECURITY.md](https://github.com/alissonsol/yuruna/blob/main/SECURITY.md)

The commit hook finds the source-metadata gate and translation drafter in the
framework checkout beside this repository, or through `YURUNA_FRAMEWORK_ROOT`.
Without that checkout it skips both, warns that metadata was not checked, and
allows the commit. Metadata findings block the commit; translation drafting is
warn-only. New or changed display text receives machine translations in the locales
the framework manifest marks supported. The drafter's `-Fill` option also fills
planned locales.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.13

Back to [Yuruna](https://yuruna.com)
