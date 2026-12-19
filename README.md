<a id="4255e584-0001"></a>

<a id="yuruna-project"></a>

# Yuruna project repository

This repository contains the resources, components, workloads, and test
sequences for your [Yuruna](https://github.com/alissonsol/yuruna) project.
You can change the project version without a change to the framework version.
You can also share the project without the framework.

<a id="4255e584-0002"></a>

## Layout

- Use [template/](template/) to configure a project.
- The [examples](example/README.md) test the framework on cloud services.
  - In the [website example](example/website/), a software container runs
    the .NET website in Kubernetes on localhost, Azure, or AWS.
    The container image contains the C# application and its dependencies.
  - [Yuruna Text-to-SQL](example/text-to-sql/) is an **early release**.
    This web application uses ASP.NET Core to send read-only queries to PostgreSQL.
    You can run it locally or deploy it in the 3 phases of Yuruna.
    If you set `ANTHROPIC_API_KEY`, the application uses Claude unless
    `USE_LOCAL_MODEL` selects Ollama.

<a id="4255e584-0003"></a>

## Read more

The PowerShell analyzer uses the default rules of the framework.
It reports all severity levels. When you synchronize the rules, keep the
script metadata for each repository.

Use ASCII for PowerShell files. The framework does not let you add a byte-order mark
(BOM). For Unicode files, a BOM is necessary for the analyzer.
To save your changes without a BOM, use `[System.Text.UTF8Encoding]::new($false)`.

- See [SBOM](docs/sbom/README.md) for software declarations, inventory formats, and automatic maintenance.
- See [Display text](docs/globalization.md) for languages and project fields.
  Some [documents](docs/pt-BR/index.md) are also available in Brazilian Portuguese.
- See [Baseline, Configuration, Implementation, and Telemetry](https://yuruna.link/42fa6f45-0041) for the terms in the framework.
  Project declarations give the Configuration. The Implementation is the behavior of the software.
  The results that the software collects are Telemetry. A snapshot baseline keeps its usual meaning.
- [Framework architecture](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
- [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md) for connections and setup
- [CONTRIBUTING.md](https://github.com/alissonsol/yuruna/blob/main/.github/CONTRIBUTING.md)
- [SECURITY.md](https://github.com/alissonsol/yuruna/blob/main/.github/SECURITY.md)

The Git hook `tools/githooks/pre-commit` examines the source metadata of staged files.
It makes draft translations for new display text and updates the SBOMs.
To enable this hook in your clone, run `git config core.hooksPath tools/githooks` one time.
The framework installer enables only the hook in the framework checkout.

The hook looks for the framework checkout next to this repository or at
`YURUNA_FRAMEWORK_ROOT`. If the checkout is missing, the hook gives a warning
and lets the commit continue without the metadata check or translations.
If the metadata check finds errors, it prevents the commit. Translation errors
only cause warnings.

For new or changed display text, the translation tool makes a machine
translation for each supported locale in the framework manifest.
With `-Fill`, the tool also includes planned locales.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [Yuruna](https://yuruna.com)
