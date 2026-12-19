<a id="42b9e3dc-0001"></a>

# Yuruna Examples

Some examples use the same ingress component and namespace.
A deployment can replace a previous example.
To restore the previous example, deploy its ingress rules again.
See the Connectivity section in
[Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).

<a id="42b9e3dc-0002"></a>

## Basic end-to-end test

In the [website example](website/README.md), a software container runs the
.NET website in Kubernetes. The container image contains the C# application and its dependencies.

<a id="42b9e3dc-0003"></a>

## Early-stage examples

[Yuruna Text-to-SQL](text-to-sql/README.md) is an **early release**.
This web application uses ASP.NET Core to send read-only queries to PostgreSQL.
You can run it locally or use the 3 Yuruna commands for deployment
(`Deploy-Resource`, `Publish-Component`, and `Deploy-Workload`).
If you set `ANTHROPIC_API_KEY`, the application uses Claude unless
`USE_LOCAL_MODEL` selects Ollama.

<a id="42b9e3dc-0004"></a>

## Template

1. Copy the [project template](../template/) to a new directory.
2. Replace each `TO-SET` placeholder with the necessary value.
3. Add the code for your components.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
