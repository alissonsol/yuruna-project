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

- See [SBOM](docs/sbom/README.md) for software declarations, inventory formats, and automatic maintenance.
- See [Display text](docs/globalization.md) for languages and project fields.
  Some [documents](docs/pt-BR/index.md) are also available in Brazilian Portuguese.
- See [Project maintenance](read.more.md) for PowerShell analysis, Git hooks, and translation.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [Yuruna](https://yuruna.com)
